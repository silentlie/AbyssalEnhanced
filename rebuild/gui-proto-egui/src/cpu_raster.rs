//! Pure-CPU software rasterizer for `egui` 0.38 clipped meshes.
//!
//! Eliminates the `wgpu` -> D3D12 -> WARP software rasterizer round trip on GPU-less
//! systems (no `gpuWaitUs` staging wait, no extra WARP device/driver memory).
//! Uses zero additional dependencies and shares the exact same `configure_fonts_report`
//! (including single-copy CJK/Vietnamese fallback) as `OffscreenRenderer`.

use std::collections::HashMap;
use std::time::Instant;

use egui::epaint::{ClippedPrimitive, ImageData, Mesh, Primitive, TextureId, Vertex};

use crate::{FontLoadReport, configure_fonts_report};

/// Timing breakdown (µs) for one pure-CPU `egui` render pass.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct CpuFrameTimings {
    pub layout_tessellate_us: u64,
    pub texture_update_us: u64,
    pub raster_us: u64,
    pub total_us: u64,
}

#[derive(Clone)]
struct CpuTexture {
    width: usize,
    height: usize,
    /// Premultiplied sRGBA8 pixels.
    pixels: Vec<[u8; 4]>,
}

impl CpuTexture {
    fn sample_bilinear(&self, u: f32, v: f32) -> [f32; 4] {
        if self.width == 0 || self.height == 0 {
            return [1.0, 1.0, 1.0, 1.0];
        }
        let fx = (u * self.width as f32 - 0.5).clamp(0.0, (self.width - 1) as f32);
        let fy = (v * self.height as f32 - 0.5).clamp(0.0, (self.height - 1) as f32);
        let x0 = fx.floor() as usize;
        let y0 = fy.floor() as usize;
        let x1 = (x0 + 1).min(self.width - 1);
        let y1 = (y0 + 1).min(self.height - 1);
        let tx = fx - x0 as f32;
        let ty = fy - y0 as f32;

        let p00 = self.pixels[y0 * self.width + x0];
        let p10 = self.pixels[y0 * self.width + x1];
        let p01 = self.pixels[y1 * self.width + x0];
        let p11 = self.pixels[y1 * self.width + x1];

        let mut out = [0.0f32; 4];
        for c in 0..4 {
            let top = p00[c] as f32 + (p10[c] as f32 - p00[c] as f32) * tx;
            let bot = p01[c] as f32 + (p11[c] as f32 - p01[c] as f32) * tx;
            out[c] = (top + (bot - top) * ty) * (1.0 / 255.0);
        }
        out
    }

    fn apply_patch(&mut self, pos: [usize; 2], size: [usize; 2], pixels: &[[u8; 4]]) {
        let [px, py] = pos;
        let [pw, ph] = size;
        for row in 0..ph {
            let dy = py + row;
            if dy >= self.height {
                break;
            }
            for col in 0..pw {
                let dx = px + col;
                if dx >= self.width {
                    break;
                }
                self.pixels[dy * self.width + dx] = pixels[row * pw + col];
            }
        }
    }
}

/// Reusable pure-CPU `egui` renderer (zero GPU, zero WARP, zero extra crates).
pub struct CpuRenderer {
    ctx: egui::Context,
    textures: HashMap<TextureId, CpuTexture>,
    pixels_per_point: f32,
    font_report: FontLoadReport,
    clear_color: [u8; 4],
}

impl Default for CpuRenderer {
    fn default() -> Self {
        Self::new()
    }
}

impl CpuRenderer {
    pub fn new() -> Self {
        let ctx = egui::Context::default();
        ctx.set_pixels_per_point(1.0);
        let font_report = configure_fonts_report(&ctx);
        Self {
            ctx,
            textures: HashMap::new(),
            pixels_per_point: 1.0,
            font_report,
            clear_color: [20, 18, 15, 255],
        }
    }

    pub fn font_report(&self) -> &FontLoadReport {
        &self.font_report
    }

    pub fn set_pixels_per_point(&mut self, ppp: f32) {
        let clamped = ppp.clamp(0.5, 4.0);
        self.pixels_per_point = clamped;
        self.ctx.set_pixels_per_point(clamped);
    }

    pub fn pixels_per_point(&self) -> f32 {
        self.pixels_per_point
    }

    pub fn render_rgba_profiled(
        &mut self,
        width: u32,
        height: u32,
        mut raw: egui::RawInput,
        mut ui: impl FnMut(&mut egui::Ui),
    ) -> (Vec<u8>, CpuFrameTimings) {
        let mut out = vec![0u8; (width as usize) * (height as usize) * 4];
        let t = self.render_rgba_into_profiled(
            width,
            height,
            {
                if raw.screen_rect.is_none() {
                    raw.screen_rect = Some(egui::Rect::from_min_size(
                        egui::Pos2::ZERO,
                        egui::vec2(
                            width as f32 / self.pixels_per_point,
                            height as f32 / self.pixels_per_point,
                        ),
                    ));
                }
                raw
            },
            &mut out,
            &mut ui,
        );
        (out, t)
    }

    pub fn render_rgba_into_profiled(
        &mut self,
        width: u32,
        height: u32,
        mut raw: egui::RawInput,
        out_rgba: &mut [u8],
        mut ui: impl FnMut(&mut egui::Ui),
    ) -> CpuFrameTimings {
        let t_total = Instant::now();
        if raw.screen_rect.is_none() {
            raw.screen_rect = Some(egui::Rect::from_min_size(
                egui::Pos2::ZERO,
                egui::vec2(
                    width as f32 / self.pixels_per_point,
                    height as f32 / self.pixels_per_point,
                ),
            ));
        }

        let t_layout = Instant::now();
        let mut output = self.ctx.run_ui(raw, |root| ui(root));
        let clipped = self.ctx.tessellate(output.shapes, output.pixels_per_point);
        let layout_tessellate_us = t_layout.elapsed().as_micros() as u64;

        let t_tex = Instant::now();
        for (id, deltas) in &output.textures_delta.set {
            for delta in deltas {
                let ImageData::Color(img) = &delta.image;
                let size = img.resolution();
                let pixels: Vec<[u8; 4]> = img.pixels().iter().map(|c| c.to_array()).collect();
                if let Some(pos) = delta.pos {
                    if let Some(tex) = self.textures.get_mut(id) {
                        tex.apply_patch(pos, size, &pixels);
                    }
                } else {
                    self.textures.insert(
                        *id,
                        CpuTexture {
                            width: size[0],
                            height: size[1],
                            pixels,
                        },
                    );
                }
            }
        }
        let free_ids = output.textures_delta.free.clone();
        output.textures_delta.clear();
        let texture_update_us = t_tex.elapsed().as_micros() as u64;

        let t_raster = Instant::now();
        let w = width as usize;
        let h = height as usize;
        // Clear framebuffer in one tight loop.
        for px in out_rgba[..w * h * 4].as_chunks_mut::<4>().0 {
            *px = self.clear_color;
        }
        let ppp = self.pixels_per_point;
        for ClippedPrimitive {
            clip_rect,
            primitive,
        } in &clipped
        {
            if let Primitive::Mesh(mesh) = primitive {
                let min_x = (clip_rect.min.x * ppp).floor().max(0.0) as i32;
                let min_y = (clip_rect.min.y * ppp).floor().max(0.0) as i32;
                let max_x = (clip_rect.max.x * ppp).ceil().min(w as f32) as i32;
                let max_y = (clip_rect.max.y * ppp).ceil().min(h as f32) as i32;
                if min_x >= max_x || min_y >= max_y {
                    continue;
                }
                let tex = self.textures.get(&mesh.texture_id);
                raster_mesh(out_rgba, w, h, mesh, tex, ppp, [min_x, min_y, max_x, max_y]);
            }
        }
        let raster_us = t_raster.elapsed().as_micros() as u64;

        for id in free_ids {
            self.textures.remove(&id);
        }

        CpuFrameTimings {
            layout_tessellate_us,
            texture_update_us,
            raster_us,
            total_us: t_total.elapsed().as_micros() as u64,
        }
    }
}

#[inline]
fn blend_premul(dst: &mut [u8], sr: f32, sg: f32, sb: f32, sa: f32) {
    let inv = 1.0 - sa;
    dst[0] = (sr * 255.0 + dst[0] as f32 * inv).clamp(0.0, 255.0) as u8;
    dst[1] = (sg * 255.0 + dst[1] as f32 * inv).clamp(0.0, 255.0) as u8;
    dst[2] = (sb * 255.0 + dst[2] as f32 * inv).clamp(0.0, 255.0) as u8;
    dst[3] = (sa * 255.0 + dst[3] as f32 * inv).clamp(0.0, 255.0) as u8;
}

#[inline]
fn is_solid_white_uv(v: &Vertex) -> bool {
    v.uv.x == 0.0 && v.uv.y == 0.0
}

fn raster_mesh(
    fb: &mut [u8],
    fb_w: usize,
    fb_h: usize,
    mesh: &Mesh,
    tex: Option<&CpuTexture>,
    ppp: f32,
    clip: [i32; 4],
) {
    let [cmin_x, cmin_y, cmax_x, cmax_y] = clip;
    let verts = &mesh.vertices;
    let indices = &mesh.indices;

    // Fast path: axis-aligned solid rectangle (2 triangles, 4 verts, white UV, uniform color).
    if indices.len() == 6 && verts.len() == 4 {
        let c0 = verts[0].color;
        if verts.iter().all(|v| v.color == c0 && is_solid_white_uv(v)) {
            let mut min_px = f32::INFINITY;
            let mut min_py = f32::INFINITY;
            let mut max_px = f32::NEG_INFINITY;
            let mut max_py = f32::NEG_INFINITY;
            for v in verts {
                min_px = min_px.min(v.pos.x * ppp);
                min_py = min_py.min(v.pos.y * ppp);
                max_px = max_px.max(v.pos.x * ppp);
                max_py = max_py.max(v.pos.y * ppp);
            }
            let x0 = (min_px.floor() as i32).max(cmin_x).max(0);
            let y0 = (min_py.floor() as i32).max(cmin_y).max(0);
            let x1 = (max_px.ceil() as i32).min(cmax_x).min(fb_w as i32);
            let y1 = (max_py.ceil() as i32).min(cmax_y).min(fb_h as i32);
            if x0 < x1 && y0 < y1 {
                let sa = c0.a() as f32 / 255.0;
                let sr = c0.r() as f32 / 255.0;
                let sg = c0.g() as f32 / 255.0;
                let sb = c0.b() as f32 / 255.0;
                if c0.a() == 255 {
                    let solid = [c0.r(), c0.g(), c0.b(), 255];
                    for y in y0..y1 {
                        let row_start = (y as usize * fb_w + x0 as usize) * 4;
                        let row_end = (y as usize * fb_w + x1 as usize) * 4;
                        for px in fb[row_start..row_end].as_chunks_mut::<4>().0 {
                            *px = solid;
                        }
                    }
                } else if c0.a() > 0 {
                    for y in y0..y1 {
                        let row_start = (y as usize * fb_w + x0 as usize) * 4;
                        let row_end = (y as usize * fb_w + x1 as usize) * 4;
                        for px in fb[row_start..row_end].as_chunks_mut::<4>().0 {
                            blend_premul(px, sr, sg, sb, sa);
                        }
                    }
                }
                return;
            }
        }
    }

    for tri in indices.as_chunks::<3>().0 {
        let v0 = &verts[tri[0] as usize];
        let v1 = &verts[tri[1] as usize];
        let v2 = &verts[tri[2] as usize];

        let x0 = v0.pos.x * ppp;
        let y0 = v0.pos.y * ppp;
        let x1 = v1.pos.x * ppp;
        let y1 = v1.pos.y * ppp;
        let x2 = v2.pos.x * ppp;
        let y2 = v2.pos.y * ppp;

        let area = (x1 - x0) * (y2 - y0) - (y1 - y0) * (x2 - x0);
        if area.abs() < 1e-4 {
            continue;
        }
        let inv_area = 1.0 / area;

        let min_x = (x0.min(x1).min(x2).floor() as i32).max(cmin_x).max(0);
        let min_y = (y0.min(y1).min(y2).floor() as i32).max(cmin_y).max(0);
        let max_x = (x0.max(x1).max(x2).ceil() as i32)
            .min(cmax_x)
            .min(fb_w as i32);
        let max_y = (y0.max(y1).max(y2).ceil() as i32)
            .min(cmax_y)
            .min(fb_h as i32);
        if min_x >= max_x || min_y >= max_y {
            continue;
        }

        let untextured = is_solid_white_uv(v0) && is_solid_white_uv(v1) && is_solid_white_uv(v2);
        let c0 = [
            v0.color.r() as f32 / 255.0,
            v0.color.g() as f32 / 255.0,
            v0.color.b() as f32 / 255.0,
            v0.color.a() as f32 / 255.0,
        ];
        let c1 = [
            v1.color.r() as f32 / 255.0,
            v1.color.g() as f32 / 255.0,
            v1.color.b() as f32 / 255.0,
            v1.color.a() as f32 / 255.0,
        ];
        let c2 = [
            v2.color.r() as f32 / 255.0,
            v2.color.g() as f32 / 255.0,
            v2.color.b() as f32 / 255.0,
            v2.color.a() as f32 / 255.0,
        ];

        for y in min_y..max_y {
            let py = y as f32 + 0.5;
            for x in min_x..max_x {
                let px = x as f32 + 0.5;
                let w0 = ((x1 - px) * (y2 - py) - (y1 - py) * (x2 - px)) * inv_area;
                let w1 = ((x2 - px) * (y0 - py) - (y2 - py) * (x0 - px)) * inv_area;
                let w2 = 1.0 - w0 - w1;
                if w0 < -1e-4 || w1 < -1e-4 || w2 < -1e-4 {
                    continue;
                }
                let mut r = w0 * c0[0] + w1 * c1[0] + w2 * c2[0];
                let mut g = w0 * c0[1] + w1 * c1[1] + w2 * c2[1];
                let mut b = w0 * c0[2] + w1 * c1[2] + w2 * c2[2];
                let mut a = w0 * c0[3] + w1 * c1[3] + w2 * c2[3];
                if !untextured && let Some(t) = tex {
                    let u = w0 * v0.uv.x + w1 * v1.uv.x + w2 * v2.uv.x;
                    let v = w0 * v0.uv.y + w1 * v1.uv.y + w2 * v2.uv.y;
                    let tc = t.sample_bilinear(u, v);
                    r *= tc[0];
                    g *= tc[1];
                    b *= tc[2];
                    a *= tc[3];
                }
                if a <= 0.002 {
                    continue;
                }
                let off = (y as usize * fb_w + x as usize) * 4;
                if a >= 0.998 {
                    fb[off] = (r * 255.0).clamp(0.0, 255.0) as u8;
                    fb[off + 1] = (g * 255.0).clamp(0.0, 255.0) as u8;
                    fb[off + 2] = (b * 255.0).clamp(0.0, 255.0) as u8;
                    fb[off + 3] = 255;
                } else {
                    blend_premul(&mut fb[off..off + 4], r, g, b, a);
                }
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::app::{App, Direction, Page};

    #[test]
    fn cpu_rasterizer_renders_direction_a_and_cjk_fast() {
        let mut r = CpuRenderer::new();
        let mut app = App::new(Direction::A);
        app.open();
        app.page = Page::Sources;

        // Warm-up (populates font atlas once).
        let (_w, tw) = r.render_rgba_profiled(1280, 720, egui::RawInput::default(), |ui| {
            app.ui(ui);
        });
        let (px, t) = r.render_rgba_profiled(1280, 720, egui::RawInput::default(), |ui| {
            app.ui(ui);
        });
        assert_eq!(px.len(), 1280 * 720 * 4);
        assert!(
            px.as_chunks::<4>()
                .0
                .iter()
                .any(|p| p[0] != 20 || p[1] != 18 || p[2] != 15),
            "CPU rasterizer output must not be blank"
        );
        eprintln!(
            "CPU-RASTER 1280x720 cold={}us warm=(lay={} tex={} ras={} tot={})us",
            tw.total_us, t.layout_tessellate_us, t.texture_update_us, t.raster_us, t.total_us
        );
        if let Ok(out_path) = std::env::var("ALE_SAVE_CPU_TEST_PNG") {
            let img = image::ImageBuffer::<image::Rgba<u8>, _>::from_raw(1280, 720, px).unwrap();
            img.save(out_path).unwrap();
        }
    }
}
