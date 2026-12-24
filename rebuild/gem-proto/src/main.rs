//! P-G1 measurement binary (doc 08 §8): render A/B specimens, report the four
//! measurements, write PNGs. Falsifiable gate: delta ≥ 2% and closure green.

use gem_proto::geometry::round_brilliant;
use gem_proto::raster;

fn main() {
    let mut gem = round_brilliant();
    gem.orient_outward();
    if let Err(e) = gem.check_closure() {
        eprintln!("P-G1 FAIL closure: {e}");
        std::process::exit(1);
    }
    println!("closure: OK (57 facets, watertight, non-degenerate)");

    // Specimens from catalogue tint data (doc 02 registry seeds).
    let amethyst = [154u8, 86, 188];
    let ruby = [200u8, 30, 60];

    let cam = raster::Camera {
        azimuth_rad: 0.6,
        elevation_rad: 0.9,
        scale: 110.0,
    };

    for (w, h, label) in [(256u32, 256u32, "256x256"), (640, 480, "panel-640x480")] {
        let t0 = std::time::Instant::now();
        let a = raster::render(&gem, cam, w, h, amethyst);
        let ta = t0.elapsed();
        let t1 = std::time::Instant::now();
        let b = raster::render(&gem, cam, w, h, ruby);
        let tb = t1.elapsed();
        let delta = raster::delta_fraction(&a, &b, 8);
        println!(
            "{label}: render A {:.2} ms, B {:.2} ms, A/B delta {:.2}% (floor 2%)",
            ta.as_secs_f64() * 1000.0,
            tb.as_secs_f64() * 1000.0,
            delta * 100.0
        );
        if delta < 0.02 {
            eprintln!("P-G1 FAIL: A/B delta below 2% silhouette floor");
            std::process::exit(2);
        }
        save(format!("gem-{label}-amethyst.png"), w, h, &a);
        save(format!("gem-{label}-ruby.png"), w, h, &b);
    }
    println!("P-G1 GREEN");
}

fn save(path: String, w: u32, h: u32, pixels: &[u8]) {
    let img = image::ImageBuffer::<image::Rgba<u8>, Vec<u8>>::from_raw(w, h, pixels.to_vec())
        .expect("pixel count");
    img.save(&path).expect("png write");
    println!("wrote {path}");
}
