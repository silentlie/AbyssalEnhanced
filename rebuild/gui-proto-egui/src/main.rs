//! GUI prototype track 1 (doc 04): styled offline catalogue render → PNG.
//! Usage: gui-proto-egui [output.png] [width] [height]

fn main() {
    let args: Vec<String> = std::env::args().collect();
    let out = args
        .get(1)
        .cloned()
        .unwrap_or_else(|| "screenshot.png".into());
    let width: u32 = args.get(2).and_then(|s| s.parse().ok()).unwrap_or(1280);
    let height: u32 = args.get(3).and_then(|s| s.parse().ok()).unwrap_or(720);

    let pixels = gui_proto_egui::render_frame(width, height, catalogue_ui);
    assert!(
        gui_proto_egui::non_blank(&pixels),
        "rendered frame is blank — regression #9 violation"
    );
    gui_proto_egui::save_png(&out, width, height, &pixels);
    println!("wrote {out} ({width}x{height}), non-blank check passed");
}

/// Representative mineral data (sim_fixtures convention — no proprietary assets).
const MINERALS: &[(&str, &str, u8, u8, u8)] = &[
    ("Amethyst", "Purple quartz", 154, 86, 188),
    ("Diamond", "Carbon, hardest", 226, 240, 255),
    ("Emerald", "Green beryl", 22, 163, 74),
    ("Ruby", "Red corundum", 220, 38, 38),
    ("Sapphire", "Blue corundum", 37, 99, 235),
    ("Garnet", "Red silicate", 185, 28, 28),
    ("Aquamarine", "Blue beryl", 103, 232, 249),
    ("Citrine", "Yellow quartz", 250, 204, 21),
];

fn catalogue_ui(root: &mut egui::Ui) {
    // Dark workshop theme — direction seed for doc 05.
    root.ctx().set_visuals(egui::Visuals::dark());

    egui::Panel::top("header").show(root, |ui| {
        ui.horizontal(|ui| {
            ui.heading("Abyssal Lapidary — Workshop Catalogue");
            ui.with_layout(egui::Layout::right_to_left(egui::Align::Center), |ui| {
                ui.label("Licence: Master · Reputation 87");
            });
        });
    });

    egui::Panel::left("mineral_list")
        .default_size(260.0)
        .show(root, |ui| {
            ui.heading("Minerals");
            // v1: fixed selection; interactive selection lands with the input track.
            let sel = 0usize;
            for (i, (name, ..)) in MINERALS.iter().enumerate() {
                let _ = ui.selectable_label(sel == i, *name);
            }
        });

    egui::CentralPanel::default().show(root, |ui| {
        let (name, desc, r, g, b) = MINERALS[0];
        ui.horizontal(|ui| {
            // Procedural gem swatch — circle tinted by mineral colour (approximation
            // pending doc 08's rendering decision).
            let (rect, _) = ui.allocate_exact_size(egui::vec2(160.0, 160.0), egui::Sense::hover());
            let painter = ui.painter();
            painter.circle_filled(rect.center(), 70.0, egui::Color32::from_rgb(r, g, b));
            ui.vertical(|ui| {
                ui.heading(name);
                ui.label(desc);
                ui.separator();
                ui.label("Facet: Round Brilliant · Cut: Excellent");
                ui.label("Value: 1,250 · Stock: 14");
            });
        });
    });
}
