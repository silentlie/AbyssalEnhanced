//! P-G1 facet-shaded CPU raster (owned math, no GPU dependency — doc 08 §3.3/§8).
//!
//! Convex solid + backface culling ⇒ no z-buffer needed (facets cannot overlap on
//! screen). Flat per-facet shading with one directional light + ambient + specular.

use crate::geometry::Gem;

#[derive(Clone, Copy)]
pub struct Camera {
    pub azimuth_rad: f32,
    pub elevation_rad: f32,
    pub scale: f32, // pixels per world unit
}

/// Render the gem tinted `tint` (linear-ish RGB 0..255) at width×height; returns RGBA.
pub fn render(gem: &Gem, cam: Camera, width: u32, height: u32, tint: [u8; 3]) -> Vec<u8> {
    let (ca, sa) = (cam.azimuth_rad.cos(), cam.azimuth_rad.sin());
    let (ce, se) = (cam.elevation_rad.cos(), cam.elevation_rad.sin());
    // View transform: rotate around Z by azimuth, then around X by elevation.
    let to_view = |v: [f32; 3]| -> [f32; 3] {
        let x1 = v[0] * ca - v[1] * sa;
        let y1 = v[0] * sa + v[1] * ca;
        let z1 = v[2];
        // elevation tilts the gem toward the camera (camera looks along +Z view).
        let y2 = y1 * ce - z1 * se;
        let z2 = y1 * se + z1 * ce;
        [x1, y2, z2]
    };

    let cx = width as f32 / 2.0;
    let cy = height as f32 / 2.0;
    let mut buf = vec![0u8; (width * height) as usize * 4];
    // Background: dark workshop grey.
    for px in buf.as_chunks_mut::<4>().0 {
        px[0] = 24;
        px[1] = 22;
        px[2] = 27;
        px[3] = 255;
    }

    let light = normalize([0.45, 0.35, 0.82]);

    for facet in &gem.facets {
        let n = gem.facet_normal(facet);
        // View-space normal (rotate only, no translation).
        let vn = rotate(n, ca, sa, ce, se);
        // Backface cull: camera looks along +Z; keep facets facing -Z… our view puts
        // the camera at +Z looking toward -Z, so visible facets have vn[2] < 0? We
        // chose elevation so the gem top faces camera: keep vn[2] > 0 means facing
        // away; keep vn[2] <= 0… decide empirically via centroid depth: visible if
        // the facet normal points toward the camera at +Z: vn[2] > 0.
        if vn[2] <= 0.0 {
            continue;
        }
        // Flat shade: ambient + lambert + specular (view dir = +Z).
        let lambert = dot(&vn, &light).max(0.0);
        let refl = reflect(light, vn);
        let spec = dot(&refl, &[0.0, 0.0, 1.0]).max(0.0).powi(24);
        let shade = (0.22 + 0.68 * lambert + 0.45 * spec).min(1.35);

        let pts: Vec<(f32, f32)> = facet
            .verts
            .iter()
            .map(|v| {
                let vv = to_view(*v);
                (cx + vv[0] * cam.scale, cy - vv[1] * cam.scale)
            })
            .collect();

        // Fan-triangulate and fill.
        for t in 1..pts.len() - 1 {
            fill_triangle(
                &mut buf,
                width,
                height,
                pts[0],
                pts[t],
                pts[t + 1],
                tint,
                shade,
            );
        }
    }
    buf
}

fn rotate(v: [f32; 3], ca: f32, sa: f32, ce: f32, se: f32) -> [f32; 3] {
    let x1 = v[0] * ca - v[1] * sa;
    let y1 = v[0] * sa + v[1] * ca;
    let z1 = v[2];
    [x1, y1 * ce - z1 * se, y1 * se + z1 * ce]
}

fn dot(a: &[f32; 3], b: &[f32; 3]) -> f32 {
    a[0] * b[0] + a[1] * b[1] + a[2] * b[2]
}

fn normalize(v: [f32; 3]) -> [f32; 3] {
    let l = (v[0] * v[0] + v[1] * v[1] + v[2] * v[2]).sqrt();
    [v[0] / l, v[1] / l, v[2] / l]
}

fn reflect(l: [f32; 3], n: [f32; 3]) -> [f32; 3] {
    let d = dot(&l, &n);
    [
        2.0 * d * n[0] - l[0],
        2.0 * d * n[1] - l[1],
        2.0 * d * n[2] - l[2],
    ]
}

#[allow(clippy::too_many_arguments)]
fn fill_triangle(
    buf: &mut [u8],
    width: u32,
    height: u32,
    a: (f32, f32),
    b: (f32, f32),
    c: (f32, f32),
    tint: [u8; 3],
    shade: f32,
) {
    let area = (b.0 - a.0) * (c.1 - a.1) - (c.0 - a.0) * (b.1 - a.1);
    if area.abs() < 1e-6 {
        return;
    }
    let min_x = a.0.min(b.0).min(c.0).max(0.0) as u32;
    let max_x = a.0.max(b.0).max(c.0).min(width as f32 - 1.0) as u32;
    let min_y = a.1.min(b.1).min(c.1).max(0.0) as u32;
    let max_y = a.1.max(b.1).max(c.1).min(height as f32 - 1.0) as u32;
    for y in min_y..=max_y {
        for x in min_x..=max_x {
            let p = (x as f32 + 0.5, y as f32 + 0.5);
            let w0 = ((b.0 - p.0) * (c.1 - p.1) - (c.0 - p.0) * (b.1 - p.1)) / area;
            let w1 = ((c.0 - p.0) * (a.1 - p.1) - (a.0 - p.0) * (c.1 - p.1)) / area;
            let w2 = 1.0 - w0 - w1;
            if w0 < 0.0 || w1 < 0.0 || w2 < 0.0 {
                continue;
            }
            let off = ((y * width + x) as usize) * 4;
            buf[off] = (tint[0] as f32 * shade).clamp(0.0, 255.0) as u8;
            buf[off + 1] = (tint[1] as f32 * shade).clamp(0.0, 255.0) as u8;
            buf[off + 2] = (tint[2] as f32 * shade).clamp(0.0, 255.0) as u8;
            buf[off + 3] = 255;
        }
    }
}

/// Fraction of pixels whose RGBA differs by more than `threshold` per channel
/// between two renders (P-G1 measurement 1: A/B differentiation).
pub fn delta_fraction(a: &[u8], b: &[u8], threshold: u8) -> f32 {
    let mut diff = 0usize;
    let mut total = 0usize;
    for (pa, pb) in a.as_chunks::<4>().0.iter().zip(b.as_chunks::<4>().0.iter()) {
        total += 1;
        if (pa[0].abs_diff(pb[0]) > threshold)
            || (pa[1].abs_diff(pb[1]) > threshold)
            || (pa[2].abs_diff(pb[2]) > threshold)
        {
            diff += 1;
        }
    }
    if total == 0 {
        0.0
    } else {
        diff as f32 / total as f32
    }
}
