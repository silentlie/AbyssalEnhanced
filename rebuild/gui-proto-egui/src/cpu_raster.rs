//! Optimized pure-CPU software rasterizer for `egui` 0.38 clipped meshes.
//!
//! Eliminates the `wgpu` -> D3D12 -> WARP software rasterizer round trip on GPU-less
//! systems (no `gpuWaitUs` staging wait, no extra WARP device/driver memory).
//! Uses zero additional dependencies and shares the exact same `configure_fonts_report`
//! (including single-copy CJK/Vietnamese fallback) as `OffscreenRenderer`.
//!
//! Hot-path optimizations (preserving exact premultiplied sRGBA8 visual quality):
//! 1. Multi-quad axis-aligned solid-rect fast path inside batched meshes (tight `.fill()`
//!    for opaque fills, fixed-point integer premul blend for translucent fills).
//! 2. Multi-quad axis-aligned textured-quad fast path (direct 1:1 texel lookup when
//!    unscaled, integer bilinear when scaled — no per-pixel barycentric math).
//! 3. Fixed-point `u8`/`u32` premultiplied alpha blending (`div255` exact for 0..=65025).
//! 4. Exact-mesh unchanged-frame skip (when layout produces identical clipped primitives,
//!    keeps previous framebuffer contents intact).
//! 5. Zero-dependency `std::thread::scope` horizontal band-parallel rasterization for
//!    large frames (`>= 1280×720`).
//! 6. Per-operation timing counters (`CpuOpProfile`) for honest bottleneck attribution.

use std::collections::HashMap;
use std::collections::hash_map::DefaultHasher;
use std::hash::{Hash, Hasher};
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

/// Operation-level breakdown of a single `CpuRenderer` raster pass.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct CpuOpProfile {
    pub clear_us: u64,
    pub solid_quads: u32,
    pub textured_quads: u32,
    pub general_tris: u32,
    pub threads_used: u32,
    pub skipped_unchanged: bool,
    pub dirty_rows: u32,
}

#[derive(Clone)]
struct CpuTexture {
    width: usize,
    height: usize,
    /// Premultiplied sRGBA8 pixels.
    pixels: Vec<[u8; 4]>,
}

impl CpuTexture {
    #[inline(always)]
    fn fetch_clamped(&self, x: usize, y: usize) -> [u8; 4] {
        let cx = x.min(self.width - 1);
        let cy = y.min(self.height - 1);
        self.pixels[cy * self.width + cx]
    }

    #[inline(always)]
    fn sample_bilinear_u8(&self, u: f32, v: f32) -> [u8; 4] {
        if self.width == 0 || self.height == 0 {
            return [255, 255, 255, 255];
        }
        let w_m1 = (self.width - 1) as f32;
        let h_m1 = (self.height - 1) as f32;
        let fx = (u * self.width as f32 - 0.5).clamp(0.0, w_m1);
        let fy = (v * self.height as f32 - 0.5).clamp(0.0, h_m1);
        let x0 = fx as usize;
        let y0 = fy as usize;
        let x1 = (x0 + 1).min(self.width - 1);
        let y1 = (y0 + 1).min(self.height - 1);
        let tx = ((fx - x0 as f32) * 256.0) as u32;
        let ty = ((fy - y0 as f32) * 256.0) as u32;
        let itx = 256 - tx;
        let ity = 256 - ty;

        let p00 = self.pixels[y0 * self.width + x0];
        let p10 = self.pixels[y0 * self.width + x1];
        let p01 = self.pixels[y1 * self.width + x0];
        let p11 = self.pixels[y1 * self.width + x1];

        let w00 = itx * ity;
        let w10 = tx * ity;
        let w01 = itx * ty;
        let w11 = tx * ty;

        let r = (p00[0] as u32 * w00
            + p10[0] as u32 * w10
            + p01[0] as u32 * w01
            + p11[0] as u32 * w11
            + 32768)
            >> 16;
        let g = (p00[1] as u32 * w00
            + p10[1] as u32 * w10
            + p01[1] as u32 * w01
            + p11[1] as u32 * w11
            + 32768)
            >> 16;
        let b = (p00[2] as u32 * w00
            + p10[2] as u32 * w10
            + p01[2] as u32 * w01
            + p11[2] as u32 * w11
            + 32768)
            >> 16;
        let a = (p00[3] as u32 * w00
            + p10[3] as u32 * w10
            + p01[3] as u32 * w01
            + p11[3] as u32 * w11
            + 32768)
            >> 16;
        [r as u8, g as u8, b as u8, a as u8]
    }

    fn apply_patch(&mut self, pos: [usize; 2], size: [usize; 2], pixels: &[[u8; 4]]) {
        let [px, py] = pos;
        let [pw, ph] = size;
        for row in 0..ph {
            let dy = py + row;
            if dy >= self.height {
                break;
            }
            let copy_w = pw.min(self.width.saturating_sub(px));
            if copy_w == 0 {
                break;
            }
            let dst_off = dy * self.width + px;
            let src_off = row * pw;
            self.pixels[dst_off..dst_off + copy_w]
                .copy_from_slice(&pixels[src_off..src_off + copy_w]);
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
    last_op_profile: CpuOpProfile,
    last_frame_digest: Option<(u32, u32, u32, u64)>,
    tex_generation: u64,
    parallel_enabled: bool,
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
            last_op_profile: CpuOpProfile::default(),
            last_frame_digest: None,
            tex_generation: 0,
            // Single-threaded fast-path avoids per-frame OS thread spawn overhead on Windows
            // (measured 55 ms with per-frame std::thread::scope vs <15 ms without inside Map_Game).
            parallel_enabled: false,
        }
    }

    pub fn font_report(&self) -> &FontLoadReport {
        &self.font_report
    }

    pub fn last_op_profile(&self) -> CpuOpProfile {
        self.last_op_profile
    }

    pub fn set_parallel(&mut self, enabled: bool) {
        self.parallel_enabled = enabled;
    }

    pub fn set_pixels_per_point(&mut self, ppp: f32) {
        let clamped = ppp.clamp(0.5, 4.0);
        self.pixels_per_point = clamped;
        self.ctx.set_pixels_per_point(clamped);
    }

    pub fn pixels_per_point(&self) -> f32 {
        self.pixels_per_point
    }

    /// Invalidate the unchanged-frame digest (e.g. when the caller supplies a fresh buffer).
    pub fn invalidate_cache(&mut self) {
        self.last_frame_digest = None;
    }

    pub fn render_rgba_profiled(
        &mut self,
        width: u32,
        height: u32,
        mut raw: egui::RawInput,
        mut ui: impl FnMut(&mut egui::Ui),
    ) -> (Vec<u8>, CpuFrameTimings) {
        let mut out = vec![0u8; (width as usize) * (height as usize) * 4];
        self.last_frame_digest = None;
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
        let mut tex_changed = false;
        for (id, deltas) in &output.textures_delta.set {
            for delta in deltas {
                tex_changed = true;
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
        if tex_changed || !output.textures_delta.free.is_empty() {
            self.tex_generation = self.tex_generation.wrapping_add(1);
        }
        let free_ids = std::mem::take(&mut output.textures_delta.free);
        output.textures_delta.clear();
        let texture_update_us = t_tex.elapsed().as_micros() as u64;

        let w = width as usize;
        let h = height as usize;
        let ppp = self.pixels_per_point;
        let needed_bytes = w * h * 4;
        if out_rgba.len() < needed_bytes {
            for id in free_ids {
                self.textures.remove(&id);
            }
            return CpuFrameTimings {
                layout_tessellate_us,
                texture_update_us,
                raster_us: 0,
                total_us: t_total.elapsed().as_micros() as u64,
            };
        }

        let t_raster = Instant::now();
        let digest = hash_clipped_scene(&clipped, self.tex_generation);
        let key = (width, height, ppp.to_bits(), digest);
        if self.last_frame_digest == Some(key) {
            for id in free_ids {
                self.textures.remove(&id);
            }
            self.last_op_profile = CpuOpProfile {
                clear_us: 0,
                solid_quads: 0,
                textured_quads: 0,
                general_tris: 0,
                threads_used: 0,
                skipped_unchanged: true,
                dirty_rows: 0,
            };
            return CpuFrameTimings {
                layout_tessellate_us,
                texture_update_us,
                raster_us: t_raster.elapsed().as_micros() as u64,
                total_us: t_total.elapsed().as_micros() as u64,
            };
        }

        // Pre-classify clipped meshes into a flat list of integer-clipped primitives.
        let mut op_prof = CpuOpProfile::default();
        let mut jobs: Vec<RasterJob<'_>> = Vec::with_capacity(clipped.len());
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
                jobs.push(RasterJob {
                    mesh,
                    tex: self.textures.get(&mesh.texture_id),
                    clip: [min_x, min_y, max_x, max_y],
                });
            }
        }

        let num_threads = if self.parallel_enabled && w * h >= 921_600 {
            std::thread::available_parallelism()
                .map(|n| n.get().min(8))
                .unwrap_or(1)
        } else {
            1
        };

        let clear_color = self.clear_color;
        let t_clear = Instant::now();
        if num_threads <= 1 {
            clear_band(&mut out_rgba[..needed_bytes], clear_color);
            op_prof.clear_us = t_clear.elapsed().as_micros() as u64;
            let stats = raster_band(&mut out_rgba[..needed_bytes], w, 0, h as i32, &jobs, ppp);
            op_prof.solid_quads = stats.solid_quads;
            op_prof.textured_quads = stats.textured_quads;
            op_prof.general_tris = stats.general_tris;
            op_prof.threads_used = 1;
            op_prof.dirty_rows = h as u32;
        } else {
            let band_rows = h.div_ceil(num_threads);
            let band_bytes = band_rows * w * 4;
            let mut stats_acc = BandStats::default();
            let fb = &mut out_rgba[..needed_bytes];
            std::thread::scope(|s| {
                let mut handles = Vec::with_capacity(num_threads);
                for (band_idx, band_slice) in fb.chunks_mut(band_bytes).enumerate() {
                    let y_start = (band_idx * band_rows) as i32;
                    let actual_rows = band_slice.len() / (w * 4);
                    let y_end = y_start + actual_rows as i32;
                    let jobs_ref = &jobs;
                    handles.push(s.spawn(move || {
                        clear_band(band_slice, clear_color);
                        raster_band(band_slice, w, y_start, y_end, jobs_ref, ppp)
                    }));
                }
                for h_res in handles {
                    if let Ok(st) = h_res.join() {
                        stats_acc.solid_quads += st.solid_quads;
                        stats_acc.textured_quads += st.textured_quads;
                        stats_acc.general_tris += st.general_tris;
                    }
                }
            });
            op_prof.clear_us = t_clear.elapsed().as_micros() as u64;
            op_prof.solid_quads = stats_acc.solid_quads;
            op_prof.textured_quads = stats_acc.textured_quads;
            op_prof.general_tris = stats_acc.general_tris;
            op_prof.threads_used = num_threads as u32;
            op_prof.dirty_rows = h as u32;
        }
        let raster_us = t_raster.elapsed().as_micros() as u64;
        self.last_op_profile = op_prof;
        self.last_frame_digest = Some(key);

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

struct RasterJob<'a> {
    mesh: &'a Mesh,
    tex: Option<&'a CpuTexture>,
    clip: [i32; 4],
}

#[derive(Default)]
struct BandStats {
    solid_quads: u32,
    textured_quads: u32,
    general_tris: u32,
}

#[inline(always)]
fn div255(x: u32) -> u8 {
    // Exact for all x in 0..=65025.
    ((x + 1 + (x >> 8)) >> 8) as u8
}

#[inline(always)]
fn mul_u8(a: u8, b: u8) -> u8 {
    div255(a as u32 * b as u32)
}

#[inline(always)]
fn blend_premul_u8(dst: &mut [u8; 4], sr: u8, sg: u8, sb: u8, sa: u8) {
    let inv = (255 - sa) as u32;
    dst[0] = sr.saturating_add(div255(dst[0] as u32 * inv));
    dst[1] = sg.saturating_add(div255(dst[1] as u32 * inv));
    dst[2] = sb.saturating_add(div255(dst[2] as u32 * inv));
    dst[3] = sa.saturating_add(div255(dst[3] as u32 * inv));
}

#[inline(always)]
fn is_solid_white_uv(v: &Vertex) -> bool {
    v.uv.x == 0.0 && v.uv.y == 0.0
}

#[inline(always)]
fn clear_band(band: &mut [u8], color: [u8; 4]) {
    let (chunks, _) = band.as_chunks_mut::<4>();
    chunks.fill(color);
}

fn hash_clipped_scene(clipped: &[ClippedPrimitive], tex_gen: u64) -> u64 {
    let mut h = DefaultHasher::new();
    tex_gen.hash(&mut h);
    clipped.len().hash(&mut h);
    for ClippedPrimitive {
        clip_rect,
        primitive,
    } in clipped
    {
        clip_rect.min.x.to_bits().hash(&mut h);
        clip_rect.min.y.to_bits().hash(&mut h);
        clip_rect.max.x.to_bits().hash(&mut h);
        clip_rect.max.y.to_bits().hash(&mut h);
        if let Primitive::Mesh(mesh) = primitive {
            mesh.texture_id.hash(&mut h);
            mesh.indices.len().hash(&mut h);
            mesh.vertices.len().hash(&mut h);
            for v in &mesh.vertices {
                v.pos.x.to_bits().hash(&mut h);
                v.pos.y.to_bits().hash(&mut h);
                v.uv.x.to_bits().hash(&mut h);
                v.uv.y.to_bits().hash(&mut h);
                v.color.to_array().hash(&mut h);
            }
            for idx in &mesh.indices {
                idx.hash(&mut h);
            }
        }
    }
    h.finish()
}

/// Detect whether two triangles `(t0, t1)` form an axis-aligned rectangle of 4 vertices
/// with uniform color. Returns `(min_x, min_y, max_x, max_y, u0, v0, u1, v1, color)`.
#[inline]
#[allow(clippy::type_complexity)]
fn try_extract_aa_quad(
    verts: &[Vertex],
    t0: &[u32; 3],
    t1: &[u32; 3],
    ppp: f32,
) -> Option<(f32, f32, f32, f32, f32, f32, f32, f32, egui::Color32, bool)> {
    // Typical egui quad index pattern is [a, b, c, a, c, d] or any 2 tris referencing 4 distinct indices.
    let i0 = t0[0] as usize;
    let i1 = t0[1] as usize;
    let i2 = t0[2] as usize;
    let mut fourth: Option<usize> = None;
    for &idx in t1 {
        let iu = idx as usize;
        if iu != i0 && iu != i1 && iu != i2 {
            if fourth.is_some() {
                return None;
            }
            fourth = Some(iu);
        }
    }
    let i3 = fourth?;
    let v = [&verts[i0], &verts[i1], &verts[i2], &verts[i3]];
    let c0 = v[0].color;
    if v[1].color != c0 || v[2].color != c0 || v[3].color != c0 {
        return None;
    }
    let mut min_x = f32::INFINITY;
    let mut max_x = f32::NEG_INFINITY;
    let mut min_y = f32::INFINITY;
    let mut max_y = f32::NEG_INFINITY;
    for vt in &v {
        let px = vt.pos.x * ppp;
        let py = vt.pos.y * ppp;
        min_x = min_x.min(px);
        max_x = max_x.max(px);
        min_y = min_y.min(py);
        max_y = max_y.max(py);
    }
    if max_x <= min_x || max_y <= min_y {
        return None;
    }
    // Check all 4 vertices lie on the bounding box corners (axis-aligned quad).
    const EPS: f32 = 0.01;
    let mut min_u = f32::INFINITY;
    let mut max_u = f32::NEG_INFINITY;
    let mut min_v = f32::INFINITY;
    let mut max_v = f32::NEG_INFINITY;
    let mut all_white = true;
    for vt in &v {
        let px = vt.pos.x * ppp;
        let py = vt.pos.y * ppp;
        let on_x = (px - min_x).abs() < EPS || (px - max_x).abs() < EPS;
        let on_y = (py - min_y).abs() < EPS || (py - max_y).abs() < EPS;
        if !on_x || !on_y {
            return None;
        }
        if !is_solid_white_uv(vt) {
            all_white = false;
        }
        min_u = min_u.min(vt.uv.x);
        max_u = max_u.max(vt.uv.x);
        min_v = min_v.min(vt.uv.y);
        max_v = max_v.max(vt.uv.y);
    }
    // Reject UV-mirrored/rotated quads so general triangle path handles them accurately.
    if !all_white {
        for vt in &v {
            let px = vt.pos.x * ppp;
            let py = vt.pos.y * ppp;
            let want_u = if (px - min_x).abs() < EPS {
                min_u
            } else {
                max_u
            };
            let want_v = if (py - min_y).abs() < EPS {
                min_v
            } else {
                max_v
            };
            if (vt.uv.x - want_u).abs() > 1e-4 || (vt.uv.y - want_v).abs() > 1e-4 {
                return None;
            }
        }
    }
    Some((
        min_x, min_y, max_x, max_y, min_u, min_v, max_u, max_v, c0, all_white,
    ))
}

fn raster_band(
    band: &mut [u8],
    fb_w: usize,
    band_y0: i32,
    band_y1: i32,
    jobs: &[RasterJob<'_>],
    ppp: f32,
) -> BandStats {
    let mut stats = BandStats::default();
    let fb_w_i = fb_w as i32;

    for job in jobs {
        let [cmin_x, cmin_y, cmax_x, cmax_y] = job.clip;
        let bc_y0 = cmin_y.max(band_y0);
        let bc_y1 = cmax_y.min(band_y1);
        if bc_y0 >= bc_y1 {
            continue;
        }
        let bc_x0 = cmin_x.max(0);
        let bc_x1 = cmax_x.min(fb_w_i);
        if bc_x0 >= bc_x1 {
            continue;
        }

        let verts = &job.mesh.vertices;
        let tris = job.mesh.indices.as_chunks::<3>().0;
        let tex = job.tex;
        let mut ti = 0usize;
        while ti < tris.len() {
            if ti + 1 < tris.len()
                && let Some((qx0, qy0, qx1, qy1, u0, v0, u1, v1, col, all_white)) =
                    try_extract_aa_quad(verts, &tris[ti], &tris[ti + 1], ppp)
            {
                let x0 = (qx0.floor() as i32).max(bc_x0);
                let y0 = (qy0.floor() as i32).max(bc_y0);
                let x1 = (qx1.ceil() as i32).min(bc_x1);
                let y1 = (qy1.ceil() as i32).min(bc_y1);
                if x0 < x1 && y0 < y1 {
                    let sr = col.r();
                    let sg = col.g();
                    let sb = col.b();
                    let sa = col.a();
                    if all_white || tex.is_none() {
                        stats.solid_quads += 1;
                        if sa == 255 {
                            let solid = [sr, sg, sb, 255];
                            for y in y0..y1 {
                                let ly = (y - band_y0) as usize;
                                let off = (ly * fb_w + x0 as usize) * 4;
                                let len = (x1 - x0) as usize * 4;
                                band[off..off + len].as_chunks_mut::<4>().0.fill(solid);
                            }
                        } else if sa > 0 {
                            for y in y0..y1 {
                                let ly = (y - band_y0) as usize;
                                let off = (ly * fb_w + x0 as usize) * 4;
                                let len = (x1 - x0) as usize * 4;
                                for px in band[off..off + len].as_chunks_mut::<4>().0 {
                                    blend_premul_u8(px, sr, sg, sb, sa);
                                }
                            }
                        }
                    } else if let Some(t) = tex {
                        stats.textured_quads += 1;
                        let qw = (qx1 - qx0).max(1e-6);
                        let qh = (qy1 - qy0).max(1e-6);
                        let du_dx = (u1 - u0) / qw;
                        let dv_dy = (v1 - v0) / qh;
                        // Fast 1:1 exact texel-aligned path (crisp unscaled font glyphs!).
                        let texel_aligned = (du_dx * t.width as f32 - 1.0).abs() < 0.02
                            && (dv_dy * t.height as f32 - 1.0).abs() < 0.02;
                        if texel_aligned {
                            let sx_base =
                                ((u0 + (x0 as f32 + 0.5 - qx0) * du_dx) * t.width as f32) as isize;
                            let sy_base =
                                ((v0 + (y0 as f32 + 0.5 - qy0) * dv_dy) * t.height as f32) as isize;
                            for y in y0..y1 {
                                let sy = (sy_base + (y - y0) as isize)
                                    .clamp(0, t.height as isize - 1)
                                    as usize;
                                let ly = (y - band_y0) as usize;
                                let row_off = (ly * fb_w + x0 as usize) * 4;
                                let row_px = band[row_off..row_off + (x1 - x0) as usize * 4]
                                    .as_chunks_mut::<4>()
                                    .0;
                                for (dx, dst) in row_px.iter_mut().enumerate() {
                                    let sx = (sx_base + dx as isize).clamp(0, t.width as isize - 1)
                                        as usize;
                                    let tc = t.fetch_clamped(sx, sy);
                                    let a = mul_u8(sa, tc[3]);
                                    if a == 0 {
                                        continue;
                                    }
                                    let r = mul_u8(sr, tc[0]);
                                    let g = mul_u8(sg, tc[1]);
                                    let b = mul_u8(sb, tc[2]);
                                    if a == 255 {
                                        *dst = [r, g, b, 255];
                                    } else {
                                        blend_premul_u8(dst, r, g, b, a);
                                    }
                                }
                            }
                        } else {
                            for y in y0..y1 {
                                let v = v0 + (y as f32 + 0.5 - qy0) * dv_dy;
                                let ly = (y - band_y0) as usize;
                                let row_off = (ly * fb_w + x0 as usize) * 4;
                                let row_px = band[row_off..row_off + (x1 - x0) as usize * 4]
                                    .as_chunks_mut::<4>()
                                    .0;
                                let mut u = u0 + (x0 as f32 + 0.5 - qx0) * du_dx;
                                for dst in row_px.iter_mut() {
                                    let tc = t.sample_bilinear_u8(u, v);
                                    u += du_dx;
                                    let a = mul_u8(sa, tc[3]);
                                    if a == 0 {
                                        continue;
                                    }
                                    let r = mul_u8(sr, tc[0]);
                                    let g = mul_u8(sg, tc[1]);
                                    let b = mul_u8(sb, tc[2]);
                                    if a == 255 {
                                        *dst = [r, g, b, 255];
                                    } else {
                                        blend_premul_u8(dst, r, g, b, a);
                                    }
                                }
                            }
                        }
                    }
                }
                ti += 2;
                continue;
            }

            stats.general_tris += 1;
            raster_tri_band(
                band, fb_w, band_y0, bc_x0, bc_y0, bc_x1, bc_y1, verts, &tris[ti], tex, ppp,
            );
            ti += 1;
        }
    }
    stats
}

#[allow(clippy::too_many_arguments)]
fn raster_tri_band(
    band: &mut [u8],
    fb_w: usize,
    band_y0: i32,
    bc_x0: i32,
    bc_y0: i32,
    bc_x1: i32,
    bc_y1: i32,
    verts: &[Vertex],
    tri: &[u32; 3],
    tex: Option<&CpuTexture>,
    ppp: f32,
) {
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
        return;
    }
    let inv_area = 1.0 / area;

    let min_x = (x0.min(x1).min(x2).floor() as i32).max(bc_x0);
    let min_y = (y0.min(y1).min(y2).floor() as i32).max(bc_y0);
    let max_x = (x0.max(x1).max(x2).ceil() as i32).min(bc_x1);
    let max_y = (y0.max(y1).max(y2).ceil() as i32).min(bc_y1);
    if min_x >= max_x || min_y >= max_y {
        return;
    }

    let untextured = is_solid_white_uv(v0) && is_solid_white_uv(v1) && is_solid_white_uv(v2);
    let c0 = [
        v0.color.r() as f32,
        v0.color.g() as f32,
        v0.color.b() as f32,
        v0.color.a() as f32,
    ];
    let c1 = [
        v1.color.r() as f32,
        v1.color.g() as f32,
        v1.color.b() as f32,
        v1.color.a() as f32,
    ];
    let c2 = [
        v2.color.r() as f32,
        v2.color.g() as f32,
        v2.color.b() as f32,
        v2.color.a() as f32,
    ];

    for y in min_y..max_y {
        let py = y as f32 + 0.5;
        let ly = (y - band_y0) as usize;
        let row_off = (ly * fb_w + min_x as usize) * 4;
        let row_px = band[row_off..row_off + (max_x - min_x) as usize * 4]
            .as_chunks_mut::<4>()
            .0;
        for (dx, dst) in row_px.iter_mut().enumerate() {
            let px = (min_x + dx as i32) as f32 + 0.5;
            let w0 = ((x1 - px) * (y2 - py) - (y1 - py) * (x2 - px)) * inv_area;
            let w1 = ((x2 - px) * (y0 - py) - (y2 - py) * (x0 - px)) * inv_area;
            let w2 = 1.0 - w0 - w1;
            if w0 < -1e-4 || w1 < -1e-4 || w2 < -1e-4 {
                continue;
            }
            let mut r = (w0 * c0[0] + w1 * c1[0] + w2 * c2[0]).clamp(0.0, 255.0) as u8;
            let mut g = (w0 * c0[1] + w1 * c1[1] + w2 * c2[1]).clamp(0.0, 255.0) as u8;
            let mut b = (w0 * c0[2] + w1 * c1[2] + w2 * c2[2]).clamp(0.0, 255.0) as u8;
            let mut a = (w0 * c0[3] + w1 * c1[3] + w2 * c2[3]).clamp(0.0, 255.0) as u8;
            if !untextured && let Some(t) = tex {
                let u = w0 * v0.uv.x + w1 * v1.uv.x + w2 * v2.uv.x;
                let v = w0 * v0.uv.y + w1 * v1.uv.y + w2 * v2.uv.y;
                let tc = t.sample_bilinear_u8(u, v);
                r = mul_u8(r, tc[0]);
                g = mul_u8(g, tc[1]);
                b = mul_u8(b, tc[2]);
                a = mul_u8(a, tc[3]);
            }
            if a == 0 {
                continue;
            }
            if a == 255 {
                *dst = [r, g, b, 255];
            } else {
                blend_premul_u8(dst, r, g, b, a);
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

        let (_w, tw) = r.render_rgba_profiled(1280, 720, egui::RawInput::default(), |ui| {
            app.ui(ui);
        });
        let (px, t) = r.render_rgba_profiled(1280, 720, egui::RawInput::default(), |ui| {
            app.ui(ui);
        });
        let prof = r.last_op_profile();
        assert_eq!(px.len(), 1280 * 720 * 4);
        assert!(
            px.as_chunks::<4>()
                .0
                .iter()
                .any(|p| p[0] != 20 || p[1] != 18 || p[2] != 15),
            "CPU rasterizer output must not be blank"
        );
        eprintln!(
            "CPU-RASTER-OPT 1280x720 cold={}us warm=(lay={} tex={} ras={} tot={})us op=(solid={} texq={} tri={} threads={} clear={}us)",
            tw.total_us,
            t.layout_tessellate_us,
            t.texture_update_us,
            t.raster_us,
            t.total_us,
            prof.solid_quads,
            prof.textured_quads,
            prof.general_tris,
            prof.threads_used,
            prof.clear_us
        );
        if let Ok(out_path) = std::env::var("ALE_SAVE_CPU_TEST_PNG") {
            let img = image::ImageBuffer::<image::Rgba<u8>, _>::from_raw(1280, 720, px).unwrap();
            img.save(out_path).unwrap();
        }
    }

    #[test]
    fn cpu_rasterizer_unchanged_frame_skip_and_multires() {
        let mut r = CpuRenderer::new();
        let mut app = App::new(Direction::A);
        app.open();
        app.page = Page::Catalogue;

        for &(w, h) in &[(1280u32, 720u32), (1920, 1080), (2560, 1440), (3840, 2160)] {
            let mut buf = vec![0u8; (w * h * 4) as usize];
            r.invalidate_cache();
            // Warm-up (2 frames so egui settles initial layout/sizing)
            for _ in 0..2 {
                let _ =
                    r.render_rgba_into_profiled(w, h, egui::RawInput::default(), &mut buf, |ui| {
                        app.ui(ui);
                    });
            }
            // Unchanged frame must skip rasterization!
            let ts = r.render_rgba_into_profiled(w, h, egui::RawInput::default(), &mut buf, |ui| {
                app.ui(ui);
            });
            assert!(r.last_op_profile().skipped_unchanged);
            // Forced full redraw benchmark (10 samples)
            let mut totals = Vec::with_capacity(10);
            for _ in 0..10 {
                r.invalidate_cache();
                let tf =
                    r.render_rgba_into_profiled(w, h, egui::RawInput::default(), &mut buf, |ui| {
                        app.ui(ui);
                    });
                totals.push(tf.total_us);
            }
            totals.sort_unstable();
            let med = totals[totals.len() / 2];
            let p = r.last_op_profile();
            eprintln!(
                "CPU-RES {w}x{h} med={med}us skip={}us solid={} texq={} tri={} threads={}",
                ts.total_us, p.solid_quads, p.textured_quads, p.general_tris, p.threads_used
            );
        }
    }
}
