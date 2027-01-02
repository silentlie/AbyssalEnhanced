//! Offscreen egui rendering harness — Phase 1H GUI prototype track 1 (doc 04).
//!
//! Renders a styled catalogue UI without a window/swapchain (headless-capable:
//! works under WARP on the CI runner), writes a PNG, and proves non-blank content
//! (regression #9, doc 06 §7). APIs settled against egui 0.38 / egui-wgpu 0.38 /
//! wgpu 30 registry sources.

use image::{ImageBuffer, Rgba};

pub mod app;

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
    // Deterministic typography for the prototype: system fonts (prototype-only;
    // production will bundle an open-license font — doc 02 resource discipline).
    // Named families let each visual direction (doc 05) choose serif/sans per widget.
    let mut fonts = egui::FontDefinitions::default();
    let mut loaded: Vec<String> = Vec::new();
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
                loaded.push(name.to_owned());
                break;
            }
        }
    }
    if let Some(default_font) = loaded.first() {
        for family in [egui::FontFamily::Proportional, egui::FontFamily::Monospace] {
            if let Some(list) = fonts.families.get_mut(&family) {
                list.insert(0, default_font.clone());
            }
        }
        // Named families must exist in the families fallback map, else glyphs miss.
        for name in ["arial", "georgia", "calibri"] {
            let entry = if loaded.iter().any(|l| l == name) {
                name.to_owned()
            } else {
                default_font.clone()
            };
            fonts
                .families
                .insert(egui::FontFamily::Name(name.into()), vec![entry]);
        }
        ctx.set_fonts(fonts);
    }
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
