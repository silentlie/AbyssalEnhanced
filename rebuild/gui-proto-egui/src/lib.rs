//! Offscreen egui rendering harness — Phase 1H GUI prototype track 1 (doc 04).
//!
//! Renders a styled catalogue UI without a window/swapchain (headless-capable:
//! works under WARP on the CI runner), writes a PNG, and proves non-blank content
//! (regression #9, doc 06 §7). APIs settled against egui 0.38 / egui-wgpu 0.38 /
//! wgpu 30 registry sources.

pub use egui;
use image::{ImageBuffer, Rgba};

pub mod app;
pub mod cpu_raster;

/// Independent per-stage timings (µs) for one offscreen `egui-wgpu` render pass.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct FrameTimings {
    pub layout_tessellate_us: u64,
    pub upload_submit_us: u64,
    pub gpu_wait_us: u64,
    pub map_copy_us: u64,
    pub total_us: u64,
}

/// Summary of the selected `wgpu` adapter so WARP and physical GPU results stay separate.
#[derive(Clone, Debug, Default)]
pub struct AdapterReport {
    pub name: String,
    pub backend: String,
    pub device_type: String,
    pub is_software: bool,
}

/// Summary of loaded fonts (CJK fallback is stored once in an `Arc`, zero duplication).
#[derive(Clone, Debug, Default)]
pub struct FontLoadReport {
    pub loaded: Vec<String>,
    pub cjk_fallback_path: Option<String>,
}

/// Render one frame of `ui` at the given size; returns RGBA pixels.
pub fn render_frame(width: u32, height: u32, ui: impl FnMut(&mut egui::Ui)) -> Vec<u8> {
    render_frame_with_input(width, height, egui::RawInput::default(), ui)
}

/// Like `render_frame` but with injected input events (offline keyboard/mouse proofs).
pub fn render_frame_events(
    width: u32,
    height: u32,
    events: Vec<egui::Event>,
    ui: impl FnMut(&mut egui::Ui),
) -> Vec<u8> {
    render_frame_with_input(
        width,
        height,
        egui::RawInput {
            events,
            ..Default::default()
        },
        ui,
    )
}

/// Reusable headless offscreen `egui-wgpu` renderer (zero per-frame device creation,
/// zero panics on adapter failure). Used both by offline tests and by `native-bridge`.
pub struct OffscreenRenderer {
    device: wgpu::Device,
    queue: wgpu::Queue,
    ctx: egui::Context,
    renderer: egui_wgpu::Renderer,
    rt_format: wgpu::TextureFormat,
    rt_size: (u32, u32),
    pixels_per_point: f32,
    rt_texture: Option<wgpu::Texture>,
    rt_view: Option<wgpu::TextureView>,
    readback: Option<wgpu::Buffer>,
    row_len: u64,
    font_report: FontLoadReport,
    adapter_report: AdapterReport,
}

impl OffscreenRenderer {
    /// Initialise the offscreen renderer, returning `Err` instead of panicking if no
    /// suitable `wgpu` adapter/device is available (honest fallback gate).
    pub fn new() -> Result<Self, String> {
        let instance = wgpu::Instance::new(wgpu::InstanceDescriptor::new_without_display_handle());
        let adapter = block_on(instance.request_adapter(&wgpu::RequestAdapterOptions {
            power_preference: wgpu::PowerPreference::default(),
            compatible_surface: None,
            force_fallback_adapter: false,
            apply_limit_buckets: false,
        }))
        .map_err(|e| format!("no wgpu adapter: {e}"))?;
        let info = adapter.get_info();
        let adapter_report = AdapterReport {
            name: info.name.clone(),
            backend: format!("{:?}", info.backend),
            device_type: format!("{:?}", info.device_type),
            is_software: matches!(info.device_type, wgpu::DeviceType::Cpu)
                || info.name.to_ascii_lowercase().contains("basic render")
                || info.name.to_ascii_lowercase().contains("warp")
                || info.name.to_ascii_lowercase().contains("llvmpipe"),
        };
        let (device, queue) = block_on(adapter.request_device(&wgpu::DeviceDescriptor {
            label: Some("ale-egui-device"),
            required_features: wgpu::Features::empty(),
            required_limits: wgpu::Limits::default(),
            ..Default::default()
        }))
        .map_err(|e| format!("wgpu device request failed: {e}"))?;
        let rt_format = wgpu::TextureFormat::Bgra8UnormSrgb;
        let ctx = egui::Context::default();
        ctx.set_pixels_per_point(1.0);
        let font_report = configure_fonts_report(&ctx);
        let renderer =
            egui_wgpu::Renderer::new(&device, rt_format, egui_wgpu::RendererOptions::default());
        Ok(Self {
            device,
            queue,
            ctx,
            renderer,
            rt_format,
            rt_size: (0, 0),
            pixels_per_point: 1.0,
            rt_texture: None,
            rt_view: None,
            readback: None,
            row_len: 0,
            font_report,
            adapter_report,
        })
    }

    pub fn font_report(&self) -> &FontLoadReport {
        &self.font_report
    }

    pub fn adapter_report(&self) -> &AdapterReport {
        &self.adapter_report
    }

    pub fn set_pixels_per_point(&mut self, ppp: f32) {
        let clamped = ppp.clamp(0.5, 4.0);
        self.pixels_per_point = clamped;
        self.ctx.set_pixels_per_point(clamped);
    }

    pub fn pixels_per_point(&self) -> f32 {
        self.pixels_per_point
    }

    pub fn egui_context(&self) -> &egui::Context {
        &self.ctx
    }

    fn ensure_targets(&mut self, width: u32, height: u32) {
        if self.rt_size == (width, height) && self.rt_texture.is_some() {
            return;
        }
        let rt_texture = self.device.create_texture(&wgpu::TextureDescriptor {
            label: Some("ale-offscreen-rt"),
            size: wgpu::Extent3d {
                width,
                height,
                depth_or_array_layers: 1,
            },
            mip_level_count: 1,
            sample_count: 1,
            dimension: wgpu::TextureDimension::D2,
            format: self.rt_format,
            usage: wgpu::TextureUsages::RENDER_ATTACHMENT | wgpu::TextureUsages::COPY_SRC,
            view_formats: &[],
        });
        let rt_view = rt_texture.create_view(&wgpu::TextureViewDescriptor::default());
        let unpadded = width as u64 * 4;
        let row_len = unpadded.div_ceil(256) * 256;
        let readback = self.device.create_buffer(&wgpu::BufferDescriptor {
            label: Some("ale-readback"),
            size: row_len * height as u64,
            usage: wgpu::BufferUsages::COPY_DST | wgpu::BufferUsages::MAP_READ,
            mapped_at_creation: false,
        });
        self.rt_size = (width, height);
        self.rt_texture = Some(rt_texture);
        self.rt_view = Some(rt_view);
        self.readback = Some(readback);
        self.row_len = row_len;
    }

    /// Render one frame of `ui` with default input (so callers do not need `egui`).
    pub fn render_ui_rgba(
        &mut self,
        width: u32,
        height: u32,
        ui: impl FnMut(&mut egui::Ui),
    ) -> Result<Vec<u8>, String> {
        self.render_rgba(width, height, egui::RawInput::default(), ui)
    }

    /// Render one frame of `ui` into RGBA8 bytes, reusing the cached GPU device/target.
    pub fn render_rgba(
        &mut self,
        width: u32,
        height: u32,
        raw: egui::RawInput,
        ui: impl FnMut(&mut egui::Ui),
    ) -> Result<Vec<u8>, String> {
        self.render_rgba_profiled(width, height, raw, ui)
            .map(|(px, _)| px)
    }

    /// Render one frame and return both RGBA8 bytes and per-stage timings.
    pub fn render_rgba_profiled(
        &mut self,
        width: u32,
        height: u32,
        mut raw: egui::RawInput,
        mut ui: impl FnMut(&mut egui::Ui),
    ) -> Result<(Vec<u8>, FrameTimings), String> {
        if width == 0 || height == 0 {
            return Err("invalid zero dimension".into());
        }
        let t_total = std::time::Instant::now();
        self.ensure_targets(width, height);
        if raw.screen_rect.is_none() {
            raw.screen_rect = Some(egui::Rect::from_min_size(
                egui::Pos2::ZERO,
                egui::vec2(
                    width as f32 / self.pixels_per_point,
                    height as f32 / self.pixels_per_point,
                ),
            ));
        }

        let t_layout = std::time::Instant::now();
        let mut output = self.ctx.run_ui(raw, |root| ui(root));
        for (id, deltas) in &output.textures_delta.set {
            for delta in deltas {
                self.renderer
                    .update_texture(&self.device, &self.queue, *id, delta);
            }
        }
        let free_ids = output.textures_delta.free.clone();
        output.textures_delta.clear();
        let clipped = self.ctx.tessellate(output.shapes, output.pixels_per_point);
        let layout_tessellate_us = t_layout.elapsed().as_micros() as u64;

        let t_gpu = std::time::Instant::now();
        let screen = egui_wgpu::ScreenDescriptor {
            size_in_pixels: [width, height],
            pixels_per_point: self.pixels_per_point,
        };
        let mut enc_cb = self
            .device
            .create_command_encoder(&wgpu::CommandEncoderDescriptor { label: None });
        let cbs =
            self.renderer
                .update_buffers(&self.device, &self.queue, &mut enc_cb, &clipped, &screen);
        self.queue.submit([enc_cb.finish()]);
        self.queue.submit(cbs);

        let rt_texture = self.rt_texture.as_ref().unwrap();
        let rt_view = self.rt_view.as_ref().unwrap();
        let readback = self.readback.as_ref().unwrap();
        let mut encoder = self
            .device
            .create_command_encoder(&wgpu::CommandEncoderDescriptor {
                label: Some("ale-egui-frame"),
            });
        {
            let rp = encoder.begin_render_pass(&wgpu::RenderPassDescriptor {
                label: Some("ale-egui-rp"),
                color_attachments: &[Some(wgpu::RenderPassColorAttachment {
                    view: rt_view,
                    resolve_target: None,
                    depth_slice: None,
                    ops: wgpu::Operations {
                        load: wgpu::LoadOp::Clear(wgpu::Color {
                            r: 0.08,
                            g: 0.07,
                            b: 0.06,
                            a: 1.0,
                        }),
                        store: wgpu::StoreOp::Store,
                    },
                })],
                depth_stencil_attachment: None,
                timestamp_writes: None,
                occlusion_query_set: None,
                multiview_mask: None,
            });
            self.renderer
                .render(&mut rp.forget_lifetime(), &clipped, &screen);
        }
        encoder.copy_texture_to_buffer(
            wgpu::TexelCopyTextureInfo {
                texture: rt_texture,
                mip_level: 0,
                origin: wgpu::Origin3d::ZERO,
                aspect: wgpu::TextureAspect::All,
            },
            wgpu::TexelCopyBufferInfo {
                buffer: readback,
                layout: wgpu::TexelCopyBufferLayout {
                    offset: 0,
                    bytes_per_row: Some(self.row_len as u32),
                    rows_per_image: None,
                },
            },
            wgpu::Extent3d {
                width,
                height,
                depth_or_array_layers: 1,
            },
        );
        self.queue.submit([encoder.finish()]);
        let upload_submit_us = t_gpu.elapsed().as_micros() as u64;

        let t_wait = std::time::Instant::now();
        let (tx, rx) = std::sync::mpsc::channel();
        readback
            .slice(..)
            .map_async(wgpu::MapMode::Read, move |res| {
                let _ = tx.send(res);
            });
        self.device
            .poll(wgpu::PollType::Wait {
                submission_index: None,
                timeout: None,
            })
            .map_err(|e| format!("wgpu poll failed: {e}"))?;
        rx.recv()
            .map_err(|e| format!("readback map channel failed: {e}"))?
            .map_err(|e| format!("readback map failed: {e}"))?;
        let gpu_wait_us = t_wait.elapsed().as_micros() as u64;

        let t_copy = std::time::Instant::now();
        let unpadded = width as usize * 4;
        let pixels = {
            let mapped = readback
                .slice(..)
                .get_mapped_range()
                .map_err(|e| format!("get_mapped_range failed: {e}"))?;
            let mut out = Vec::with_capacity((width * height) as usize * 4);
            for row in mapped.chunks(self.row_len as usize) {
                for px in row[..unpadded].as_chunks::<4>().0 {
                    out.extend_from_slice(&[px[2], px[1], px[0], px[3]]);
                }
            }
            out
        };
        readback.unmap();
        let map_copy_us = t_copy.elapsed().as_micros() as u64;
        for id in free_ids {
            self.renderer.free_texture(&id);
        }
        Ok((
            pixels,
            FrameTimings {
                layout_tessellate_us,
                upload_submit_us,
                gpu_wait_us,
                map_copy_us,
                total_us: t_total.elapsed().as_micros() as u64,
            },
        ))
    }
}

fn configure_fonts(ctx: &egui::Context) {
    let _ = configure_fonts_report(ctx);
}

/// Configure Latin + single-copy CJK/Vietnamese fallback fonts without duplicating
/// large TTC blobs in memory. Returns which fonts were resolved.
pub fn configure_fonts_report(ctx: &egui::Context) -> FontLoadReport {
    let mut fonts = egui::FontDefinitions::default();
    let mut report = FontLoadReport::default();
    for (name, candidates) in [
        (
            "arial",
            &[
                "C:/Windows/Fonts/arial.ttf",
                "/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf",
                "/usr/share/fonts/truetype/liberation/LiberationSans-Regular.ttf",
            ][..],
        ),
        (
            "georgia",
            &[
                "C:/Windows/Fonts/georgia.ttf",
                "/usr/share/fonts/truetype/dejavu/DejaVuSerif.ttf",
                "/usr/share/fonts/truetype/liberation/LiberationSerif-Regular.ttf",
            ][..],
        ),
        (
            "calibri",
            &[
                "C:/Windows/Fonts/calibri.ttf",
                "/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf",
                "/usr/share/fonts/truetype/liberation/LiberationSans-Regular.ttf",
            ][..],
        ),
    ] {
        for path in candidates {
            if let Ok(bytes) = std::fs::read(path) {
                fonts.font_data.insert(
                    name.to_owned(),
                    std::sync::Arc::new(egui::FontData::from_owned(bytes)),
                );
                report.loaded.push(name.to_owned());
                break;
            }
        }
    }

    // Single-copy CJK fallback (Microsoft YaHei / SimSun / Noto Sans CJK / IPA Gothic).
    for cjk_path in [
        "C:/Windows/Fonts/msyh.ttc",
        "C:/Windows/Fonts/msyh.ttf",
        "C:/Windows/Fonts/simsun.ttc",
        "C:/Windows/Fonts/simhei.ttf",
        "/usr/share/fonts/opentype/noto/NotoSansCJK-Regular.ttc",
        "/usr/share/fonts/opentype/ipafont-gothic/ipag.ttf",
    ] {
        if let Ok(bytes) = std::fs::read(cjk_path) {
            let mut fd = egui::FontData::from_owned(bytes);
            if cjk_path.ends_with("NotoSansCJK-Regular.ttc") {
                fd.index = 2; // Simplified Chinese face in NotoSansCJK collection
            }
            fonts
                .font_data
                .insert("cjk_fallback".to_owned(), std::sync::Arc::new(fd));
            report.cjk_fallback_path = Some(cjk_path.to_owned());
            break;
        }
    }

    if let Some(default_font) = report.loaded.first() {
        for family in [egui::FontFamily::Proportional, egui::FontFamily::Monospace] {
            if let Some(list) = fonts.families.get_mut(&family) {
                list.insert(0, default_font.clone());
                if report.cjk_fallback_path.is_some() {
                    list.push("cjk_fallback".to_owned());
                }
            }
        }
        for name in ["arial", "georgia", "calibri"] {
            let entry = if report.loaded.iter().any(|l| l == name) {
                name.to_owned()
            } else {
                default_font.clone()
            };
            let mut list = vec![entry];
            if report.cjk_fallback_path.is_some() {
                list.push("cjk_fallback".to_owned());
            }
            fonts
                .families
                .insert(egui::FontFamily::Name(name.into()), list);
        }
        ctx.set_fonts(fonts);
    }
    report
}

fn render_frame_with_input(
    width: u32,
    height: u32,
    raw: egui::RawInput,
    mut ui: impl FnMut(&mut egui::Ui),
) -> Vec<u8> {
    let instance = wgpu::Instance::new(wgpu::InstanceDescriptor::new_without_display_handle());
    let adapter = block_on(instance.request_adapter(&wgpu::RequestAdapterOptions {
        power_preference: wgpu::PowerPreference::default(),
        compatible_surface: None,
        force_fallback_adapter: false,
        apply_limit_buckets: false,
    }))
    .expect("no wgpu adapter");
    let (device, queue) = block_on(adapter.request_device(&wgpu::DeviceDescriptor {
        label: Some("proto-device"),
        required_features: wgpu::Features::empty(),
        required_limits: wgpu::Limits::default(),
        ..Default::default()
    }))
    .expect("device request failed");

    let rt_format = wgpu::TextureFormat::Bgra8UnormSrgb;
    let ctx = egui::Context::default();
    ctx.set_pixels_per_point(1.0);
    configure_fonts(&ctx);
    let mut renderer =
        egui_wgpu::Renderer::new(&device, rt_format, egui_wgpu::RendererOptions::default());

    // One egui pass → shapes + texture deltas (fonts).
    let mut output = ctx.run_ui(raw, |root| ui(root));
    if std::env::var("GUI_PROTO_SHAPES").is_ok() {
        for cs in &output.shapes {
            let c = cs.clip_rect;
            eprintln!(
                "SHAPE clip=({},{})-({},{}) kind={:?}",
                c.min.x,
                c.min.y,
                c.max.x,
                c.max.y,
                std::mem::discriminant(&cs.shape)
            );
        }
    }
    if std::env::var("GUI_PROTO_DEBUG").is_ok() {
        eprintln!(
            "delta: {} texture ids, deltas per id: {:?}",
            output.textures_delta.set.len(),
            output
                .textures_delta
                .set
                .values()
                .map(|d| d.len())
                .collect::<Vec<_>>()
        );
        for (id, deltas) in &output.textures_delta.set {
            eprintln!("  tex {:?}: {} deltas", id, deltas.len());
        }
    }
    for (id, deltas) in &output.textures_delta.set {
        for delta in deltas {
            renderer.update_texture(&device, &queue, *id, delta);
        }
    }
    output.textures_delta.clear(); // uploaded; epaint panics on drop otherwise
    let clipped = ctx.tessellate(output.shapes, output.pixels_per_point);
    let screen = egui_wgpu::ScreenDescriptor {
        size_in_pixels: [width, height],
        pixels_per_point: 1.0,
    };

    // update_buffers first (render panics without it; v1 has no paint callbacks so
    // the returned command buffers are empty — submitted anyway for correctness).
    let mut enc_cb = device.create_command_encoder(&wgpu::CommandEncoderDescriptor { label: None });
    let cbs = renderer.update_buffers(&device, &queue, &mut enc_cb, &clipped, &screen);
    queue.submit([enc_cb.finish()]);
    queue.submit(cbs);

    // Offscreen render target.
    let rt_texture = device.create_texture(&wgpu::TextureDescriptor {
        label: Some("offscreen-rt"),
        size: wgpu::Extent3d {
            width,
            height,
            depth_or_array_layers: 1,
        },
        mip_level_count: 1,
        sample_count: 1,
        dimension: wgpu::TextureDimension::D2,
        format: rt_format,
        usage: wgpu::TextureUsages::RENDER_ATTACHMENT | wgpu::TextureUsages::COPY_SRC,
        view_formats: &[],
    });
    let rt_view = rt_texture.create_view(&wgpu::TextureViewDescriptor::default());

    let mut encoder = device.create_command_encoder(&wgpu::CommandEncoderDescriptor {
        label: Some("proto"),
    });
    {
        let rp = encoder.begin_render_pass(&wgpu::RenderPassDescriptor {
            label: Some("proto-rp"),
            color_attachments: &[Some(wgpu::RenderPassColorAttachment {
                view: &rt_view,
                resolve_target: None,
                depth_slice: None,
                ops: wgpu::Operations {
                    load: wgpu::LoadOp::Clear(wgpu::Color {
                        r: 0.08,
                        g: 0.07,
                        b: 0.10,
                        a: 1.0,
                    }),
                    store: wgpu::StoreOp::Store,
                },
            })],
            depth_stencil_attachment: None,
            timestamp_writes: None,
            occlusion_query_set: None,
            multiview_mask: None,
        });
        // forget_lifetime: the documented egui-wgpu pattern (their winit.rs) — the
        // encoder-guard lifetime is dropped so the pass can be handed to render().
        renderer.render(&mut rp.forget_lifetime(), &clipped, &screen);
    }

    // Read back into a CPU buffer.
    let bytes_per_pixel = 4u64;
    let unpadded = width as u64 * bytes_per_pixel;
    // D3D12/WARP requires COPY_BYTES_PER_ROW_ALIGNMENT (256) on texture->buffer copies.
    let row_len = unpadded.div_ceil(256) * 256;
    let buf_size = row_len * height as u64;
    let readback = device.create_buffer(&wgpu::BufferDescriptor {
        label: Some("readback"),
        size: buf_size,
        usage: wgpu::BufferUsages::COPY_DST | wgpu::BufferUsages::MAP_READ,
        mapped_at_creation: false,
    });
    encoder.copy_texture_to_buffer(
        wgpu::TexelCopyTextureInfo {
            texture: &rt_texture,
            mip_level: 0,
            origin: wgpu::Origin3d::ZERO,
            aspect: wgpu::TextureAspect::All,
        },
        wgpu::TexelCopyBufferInfo {
            buffer: &readback,
            layout: wgpu::TexelCopyBufferLayout {
                offset: 0,
                bytes_per_row: Some(row_len as u32),
                rows_per_image: None,
            },
        },
        wgpu::Extent3d {
            width,
            height,
            depth_or_array_layers: 1,
        },
    );
    queue.submit([encoder.finish()]);
    readback
        .slice(..)
        .map_async(wgpu::MapMode::Read, move |res| res.unwrap());
    device
        .poll(wgpu::PollType::Wait {
            submission_index: None,
            timeout: None,
        })
        .unwrap();
    let mapped = readback.slice(..).get_mapped_range().unwrap();
    let mut pixels = Vec::with_capacity((width * height) as usize * 4);
    for row in mapped.chunks(row_len as usize) {
        // Texture is Bgra8UnormSrgb; the image crate expects RGBA — swap per pixel.
        // Only the first `unpadded` bytes of each row are real pixels (rest is alignment).
        for px in row[..unpadded as usize].as_chunks::<4>().0 {
            pixels.extend_from_slice(&[px[2], px[1], px[0], px[3]]);
        }
    }
    drop(mapped);
    readback.unmap();
    pixels
}

/// Non-blank check: a real UI frame must contain more than one distinct colour
/// (regression #9: empty image regions / false-positive visual comparisons).
pub fn non_blank(pixels: &[u8]) -> bool {
    let mut colors: std::collections::HashSet<u32> = std::collections::HashSet::new();
    for chunk in pixels.as_chunks::<4>().0 {
        colors.insert(u32::from_le_bytes([chunk[0], chunk[1], chunk[2], chunk[3]]));
        if colors.len() > 2 {
            return true;
        }
    }
    false
}

/// Save RGBA pixels as PNG.
pub fn save_png(path: &str, width: u32, height: u32, pixels: &[u8]) {
    let img = ImageBuffer::<Rgba<u8>, Vec<u8>>::from_raw(width, height, pixels.to_vec())
        .expect("pixel count matches dimensions");
    img.save(path).expect("png write failed");
}

/// Minimal single-threaded block_on (no async runtime dependency — doc 02 minimal deps).
fn block_on<T>(fut: impl std::future::Future<Output = T>) -> T {
    use std::task::{Context, Poll};
    let waker = std::task::Waker::noop();
    let mut cx = Context::from_waker(waker);
    let mut fut = std::pin::pin!(fut);
    loop {
        match fut.as_mut().poll(&mut cx) {
            Poll::Ready(v) => return v,
            Poll::Pending => std::thread::yield_now(),
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn cjk_and_vietnamese_fonts_render_without_panic() {
        let mut r = match OffscreenRenderer::new() {
            Ok(r) => r,
            Err(_) => return, // GPU-less runner
        };
        let rep = r.font_report().clone();
        assert!(!rep.loaded.is_empty(), "at least one Latin font must load");
        // Verify Chinese, Vietnamese, and mixed-language text rasterises cleanly.
        let (px, timings) = r
            .render_rgba_profiled(640, 180, egui::RawInput::default(), |ui| {
                ui.heading("OSL_玉石商人_R2 · Amethyst");
                ui.label("Thạch anh tím · Đá quý · 翡翠 · 水晶商人");
                ui.label("Mixed: Breath of Vasternity (玉石) — R10");
            })
            .expect("cjk render");
        assert!(non_blank(&px), "rendered CJK/VN frame must be non-blank");
        assert!(timings.total_us > 0, "stage timings must be populated");
        if let Ok(out) = std::env::var("ALE_CJK_TEST_PNG") {
            save_png(&out, 640, 180, &px);
        }
    }
}
