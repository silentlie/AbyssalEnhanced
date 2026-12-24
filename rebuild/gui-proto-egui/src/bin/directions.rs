//! Doc 05 visual-direction exploration renders (Phase 1H §8).
//!
//! Renders three NAMED visual directions (A/B/C) across the nine mandated test
//! scenarios offline through the same headless harness as track 1 (doc 04), so
//! visual quality is judged on ACTUAL pixels, not description. Outputs are
//! untracked artifacts under `doc05-shots/`; nothing here is committed.
//!
//! Usage: directions [outdir]   (default outdir = "doc05-shots")

use egui::{Color32, FontFamily, Pos2, RichText, Stroke, Ui};

/// One visual direction: palette + typography + ornament level.
#[derive(Clone)]
struct Theme {
    id: &'static str,
    bg: Color32,
    panel: Color32,
    panel_hi: Color32,
    ink: Color32,
    dim: Color32,
    accent: Color32,
    accent2: Color32,
    sel: Color32,
    heading: &'static str, // registered font family name
    body: &'static str,
    ornate: bool,
}

fn theme_a() -> Theme {
    Theme {
        id: "A",
        bg: Color32::from_rgb(0x14, 0x12, 0x1a),
        panel: Color32::from_rgb(0x1d, 0x1a, 0x24),
        panel_hi: Color32::from_rgb(0x2a, 0x24, 0x30),
        ink: Color32::from_rgb(0xe8, 0xe2, 0xd6),
        dim: Color32::from_rgb(0x9a, 0x93, 0x8a),
        accent: Color32::from_rgb(0xc9, 0xa2, 0x27), // brass
        accent2: Color32::from_rgb(0x8a, 0x6f, 0x2a),
        sel: Color32::from_rgb(0x4a, 0x3a, 0x14),
        heading: "georgia",
        body: "arial",
        ornate: true,
    }
}
fn theme_b() -> Theme {
    Theme {
        id: "B",
        bg: Color32::from_rgb(0x17, 0x10, 0x19),
        panel: Color32::from_rgb(0x22, 0x17, 0x24),
        panel_hi: Color32::from_rgb(0x2e, 0x1f, 0x31),
        ink: Color32::from_rgb(0xf0, 0xe9, 0xdf),
        dim: Color32::from_rgb(0xa7, 0x97, 0xa4),
        accent: Color32::from_rgb(0xd4, 0xaf, 0x37), // gold
        accent2: Color32::from_rgb(0x7c, 0x3a, 0xed), // jewel violet
        sel: Color32::from_rgb(0x3a, 0x24, 0x40),
        heading: "georgia",
        body: "calibri",
        ornate: true,
    }
}
fn theme_c() -> Theme {
    Theme {
        id: "C",
        bg: Color32::from_rgb(0x0b, 0x0e, 0x12),
        panel: Color32::from_rgb(0x12, 0x16, 0x1d),
        panel_hi: Color32::from_rgb(0x1a, 0x21, 0x2b),
        ink: Color32::from_rgb(0xe5, 0xea, 0xf0),
        dim: Color32::from_rgb(0x8b, 0x94, 0xa3),
        accent: Color32::from_rgb(0x38, 0xbd, 0xf8), // azure
        accent2: Color32::from_rgb(0x22, 0x86, 0xb8),
        sel: Color32::from_rgb(0x14, 0x3a, 0x50),
        heading: "calibri",
        body: "calibri",
        ornate: false,
    }
}

struct Mineral {
    name: &'static str,
    kind: &'static str,
    rgb: [u8; 3],
    value: u32,
    stock: u32,
    cut: &'static str,
    clarity: &'static str,
}

const MINERALS: &[Mineral] = &[
    Mineral {
        name: "Amethyst",
        kind: "Purple quartz",
        rgb: [154, 86, 188],
        value: 1250,
        stock: 14,
        cut: "Round Brilliant",
        clarity: "VS1",
    },
    Mineral {
        name: "Diamond",
        kind: "Carbon",
        rgb: [226, 240, 255],
        value: 9800,
        stock: 3,
        cut: "Round Brilliant",
        clarity: "IF",
    },
    Mineral {
        name: "Emerald",
        kind: "Green beryl",
        rgb: [22, 163, 74],
        value: 4300,
        stock: 7,
        cut: "Emerald",
        clarity: "SI2",
    },
    Mineral {
        name: "Ruby",
        kind: "Red corundum",
        rgb: [220, 38, 38],
        value: 6100,
        stock: 5,
        cut: "Oval",
        clarity: "VS2",
    },
    Mineral {
        name: "Sapphire",
        kind: "Blue corundum",
        rgb: [37, 99, 235],
        value: 3900,
        stock: 9,
        cut: "Oval",
        clarity: "VS1",
    },
    Mineral {
        name: "Garnet",
        kind: "Red silicate",
        rgb: [185, 28, 28],
        value: 800,
        stock: 21,
        cut: "Pear",
        clarity: "SI1",
    },
    Mineral {
        name: "Aquamarine",
        kind: "Blue beryl",
        rgb: [103, 232, 249],
        value: 1600,
        stock: 12,
        cut: "Marquise",
        clarity: "VVS2",
    },
    Mineral {
        name: "Citrine",
        kind: "Yellow quartz",
        rgb: [250, 204, 21],
        value: 700,
        stock: 26,
        cut: "Asscher",
        clarity: "VS2",
    },
    Mineral {
        name: "Abyssal Serpentine of the Ninth Vault",
        kind: "Sheet silicate",
        rgb: [64, 120, 96],
        value: 120,
        stock: 40,
        cut: "Briolette",
        clarity: "—",
    },
];

fn apply_theme(ctx: &egui::Context, th: &Theme) {
    ctx.style_mut_of(ctx.theme(), |style| {
        let v = &mut style.visuals;
        v.window_fill = th.bg;
        v.panel_fill = th.panel;
        v.override_text_color = Some(th.ink);
        v.selection.bg_fill = th.sel;
    });
}

fn fam(name: &str) -> FontFamily {
    FontFamily::Name(name.into())
}
fn hdr(ui: &mut Ui, th: &Theme, s: &str, size: f32) {
    ui.label(
        RichText::new(s)
            .family(fam(th.heading))
            .size(size)
            .color(th.ink),
    );
}
fn txt(ui: &mut Ui, th: &Theme, s: &str, size: f32, dim: bool) {
    let c = if dim { th.dim } else { th.ink };
    ui.label(RichText::new(s).family(fam(th.body)).size(size).color(c));
}
/// Ornate/plain container frame with real content inside.
fn frame(ui: &mut Ui, th: &Theme, fill: Color32, pad: f32, add: impl FnOnce(&mut Ui)) {
    let stroke = if th.ornate {
        Stroke::new(1.0, th.accent2)
    } else {
        Stroke::new(1.0, th.panel_hi)
    };
    egui::Frame::default()
        .fill(fill)
        .inner_margin(pad)
        .corner_radius(if th.ornate { 4.0 } else { 8.0 })
        .stroke(stroke)
        .show(ui, |ui| add(ui));
}

/// Procedural faceted gem swatch (approximate material response; doc 08 P-G1 look).
fn gem(painter: &egui::Painter, center: Pos2, r: f32, tint: [u8; 3], th: &Theme) {
    let shade = |f: f32| {
        Color32::from_rgb(
            (tint[0] as f32 * f).clamp(0.0, 255.0) as u8,
            (tint[1] as f32 * f).clamp(0.0, 255.0) as u8,
            (tint[2] as f32 * f).clamp(0.0, 255.0) as u8,
        )
    };
    let mut outer = Vec::new();
    let mut inner = Vec::new();
    for i in 0..8 {
        let a = std::f32::consts::TAU * i as f32 / 8.0 + 0.39;
        outer.push(egui::pos2(center.x + r * a.cos(), center.y + r * a.sin()));
        inner.push(egui::pos2(
            center.x + r * 0.5 * a.cos(),
            center.y + r * 0.5 * a.sin(),
        ));
    }
    painter.add(egui::Shape::convex_polygon(
        outer.clone(),
        shade(0.55),
        Stroke::new(1.0, shade(0.35)),
    ));
    painter.add(egui::Shape::convex_polygon(
        inner.clone(),
        shade(1.0),
        Stroke::new(1.0, shade(0.7)),
    ));
    for i in 0..8 {
        painter.line_segment([inner[i], outer[i]], Stroke::new(1.0, shade(0.8)));
    }
    if th.ornate {
        painter.circle_filled(
            egui::pos2(center.x - r * 0.3, center.y - r * 0.35),
            r * 0.12,
            Color32::from_rgba_unmultiplied(255, 255, 255, 90),
        );
    }
}

// ---- the nine mandated scenarios ----------------------------------------------------

fn sc_catalogue(ui: &mut Ui, th: &Theme) {
    frame(ui, th, th.panel, 10.0, |ui| {
        ui.horizontal(|ui| {
            hdr(ui, th, "Abyssal Lapidary — Workshop Catalogue", 20.0);
            ui.with_layout(egui::Layout::right_to_left(egui::Align::Center), |ui| {
                txt(ui, th, "Licence: Master · Reputation 87", 13.0, true);
            });
        });
    });
    ui.add_space(6.0);
    let body_h = ui.available_height();
    ui.horizontal_top(|ui| {
        // Left list: fixed-width column frame.
        ui.allocate_ui_with_layout(
            egui::vec2(240.0, body_h),
            egui::Layout::top_down(egui::Align::LEFT),
            |ui| {
                frame(ui, th, th.panel, 8.0, |ui| {
                    hdr(ui, th, "Minerals", 16.0);
                    ui.add_space(6.0);
                    for (i, m) in MINERALS.iter().enumerate() {
                        let sel = i == 0;
                        let f = if sel { th.sel } else { Color32::TRANSPARENT };
                        egui::Frame::default()
                            .fill(f)
                            .corner_radius(3.0)
                            .inner_margin(6.0)
                            .show(ui, |ui| {
                                ui.horizontal(|ui| {
                                    let (rect, _) = ui.allocate_exact_size(
                                        egui::vec2(18.0, 18.0),
                                        egui::Sense::hover(),
                                    );
                                    gem(ui.painter(), rect.center(), 8.0, m.rgb, th);
                                    txt(ui, th, m.name, 14.0, !sel);
                                });
                            });
                    }
                });
            },
        );
        ui.add_space(6.0);
        // Right detail: fills remaining width.
        ui.allocate_ui_with_layout(
            egui::vec2(ui.available_width(), body_h),
            egui::Layout::top_down(egui::Align::LEFT),
            |ui| {
                frame(ui, th, th.panel, 10.0, |ui| {
                    let m = &MINERALS[0];
                    ui.horizontal_top(|ui| {
                        let (rect, _) =
                            ui.allocate_exact_size(egui::vec2(170.0, 170.0), egui::Sense::hover());
                        ui.painter().rect_filled(rect, 6.0, th.panel_hi);
                        gem(ui.painter(), rect.center(), 70.0, m.rgb, th);
                        ui.add_space(12.0);
                        ui.vertical(|ui| {
                            hdr(ui, th, m.name, 24.0);
                            txt(ui, th, m.kind, 14.0, true);
                            ui.add_space(8.0);
                            txt(
                                ui,
                                th,
                                &format!("Cut: {} · Clarity: {}", m.cut, m.clarity),
                                13.0,
                                false,
                            );
                            txt(
                                ui,
                                th,
                                &format!("Value: {} · Stock: {}", m.value, m.stock),
                                13.0,
                                false,
                            );
                        });
                    });
                });
            },
        );
    });
}

fn sc_detail(ui: &mut Ui, th: &Theme) {
    hdr(ui, th, "Mineral detail — Ruby", 22.0);
    ui.add_space(8.0);
    ui.horizontal_top(|ui| {
        let (rect, _) = ui.allocate_exact_size(egui::vec2(260.0, 260.0), egui::Sense::hover());
        gem(ui.painter(), rect.center(), 110.0, [220, 38, 38], th);
        ui.add_space(16.0);
        ui.vertical(|ui| {
            let rows = [
                ("Cut", "Oval"),
                ("Clarity", "VS2"),
                ("Carat", "3.2"),
                ("Value", "6,100"),
                ("Stock", "5"),
            ];
            for (k, v) in rows {
                ui.horizontal(|ui| {
                    ui.allocate_ui_with_layout(
                        egui::vec2(90.0, 0.0),
                        egui::Layout::left_to_right(egui::Align::Center),
                        |ui| {
                            txt(ui, th, k, 13.0, true);
                        },
                    );
                    txt(ui, th, v, 14.0, false);
                });
            }
            ui.add_space(10.0);
            ui.horizontal(|ui| {
                let _ = ui.button(
                    RichText::new("Pin compare")
                        .family(fam(th.body))
                        .color(th.ink),
                );
                let _ = ui.button(
                    RichText::new("Add to commission")
                        .family(fam(th.body))
                        .color(th.ink),
                );
            });
        });
    });
}

fn sc_search(ui: &mut Ui, th: &Theme) {
    hdr(ui, th, "Search & filtering", 20.0);
    ui.add_space(6.0);
    let mut q = String::from("cor");
    egui::TextEdit::singleline(&mut q)
        .hint_text("Search minerals…")
        .show(ui);
    ui.add_space(6.0);
    ui.horizontal(|ui| {
        for chip in ["All", "Corundum", "Beryl", "Quartz"] {
            let _ = ui.selectable_label(
                chip == "Corundum",
                RichText::new(chip).family(fam(th.body)).size(13.0),
            );
        }
    });
    ui.add_space(6.0);
    txt(ui, th, "2 matches for “cor” (filter: Corundum)", 13.0, true);
    for m in MINERALS.iter().filter(|m| m.kind.contains("corundum")) {
        ui.horizontal(|ui| {
            let (rect, _) = ui.allocate_exact_size(egui::vec2(16.0, 16.0), egui::Sense::hover());
            gem(ui.painter(), rect.center(), 7.0, m.rgb, th);
            txt(ui, th, &format!("{} — {}", m.name, m.kind), 14.0, false);
        });
    }
}

fn sc_compare(ui: &mut Ui, th: &Theme) {
    hdr(ui, th, "Comparison view", 20.0);
    ui.add_space(6.0);
    ui.columns(3, |cols| {
        for (i, m) in MINERALS[..3].iter().enumerate() {
            cols[i].vertical(|ui| {
                frame(ui, th, th.panel, 10.0, |ui| {
                    let (rect, _) =
                        ui.allocate_exact_size(egui::vec2(90.0, 90.0), egui::Sense::hover());
                    gem(ui.painter(), rect.center(), 38.0, m.rgb, th);
                    hdr(ui, th, m.name, 16.0);
                    txt(ui, th, &format!("Value {}", m.value), 13.0, true);
                    txt(ui, th, &format!("Stock {}", m.stock), 13.0, true);
                    if i == 0 {
                        txt(ui, th, "● pinned", 12.0, false);
                    }
                });
            });
        }
    });
}

fn sc_nav(ui: &mut Ui, th: &Theme) {
    frame(ui, th, th.panel, 10.0, |ui| {
        hdr(ui, th, "Navigation", 18.0);
    });
    ui.add_space(6.0);
    let body_h = ui.available_height();
    ui.horizontal_top(|ui| {
        ui.allocate_ui_with_layout(
            egui::vec2(180.0, body_h),
            egui::Layout::top_down(egui::Align::LEFT),
            |ui| {
                frame(ui, th, th.panel, 8.0, |ui| {
                    for (i, item) in [
                        "Catalogue",
                        "Commissions",
                        "Inventory",
                        "Faceting",
                        "Settings",
                    ]
                    .iter()
                    .enumerate()
                    {
                        let active = i == 0;
                        let f = if active { th.sel } else { Color32::TRANSPARENT };
                        egui::Frame::default()
                            .fill(f)
                            .corner_radius(4.0)
                            .inner_margin(8.0)
                            .show(ui, |ui| {
                                ui.horizontal(|ui| {
                                    let (rect, _) = ui.allocate_exact_size(
                                        egui::vec2(12.0, 12.0),
                                        egui::Sense::hover(),
                                    );
                                    ui.painter().circle_filled(rect.center(), 5.0, th.accent);
                                    txt(ui, th, item, 14.0, !active);
                                });
                            });
                    }
                });
            },
        );
        ui.add_space(6.0);
        ui.allocate_ui_with_layout(
            egui::vec2(ui.available_width(), body_h),
            egui::Layout::top_down(egui::Align::LEFT),
            |ui| {
                frame(ui, th, th.panel, 10.0, |ui| {
                    txt(
                        ui,
                        th,
                        "Page content area — Catalogue selected.",
                        14.0,
                        true,
                    );
                });
            },
        );
    });
}

fn sc_states(ui: &mut Ui, th: &Theme) {
    hdr(ui, th, "Buttons & interaction states", 20.0);
    ui.add_space(8.0);
    ui.horizontal(|ui| {
        let _ = ui.button(RichText::new("Default").family(fam(th.body)).color(th.ink));
        let _ = ui.button(RichText::new("Hover").family(fam(th.body)).color(th.accent));
        let _ = ui.button(RichText::new("Pressed").family(fam(th.body)).color(th.ink));
        ui.add_enabled(
            false,
            egui::Button::new(RichText::new("Disabled").family(fam(th.body)).color(th.dim)),
        );
    });
    ui.add_space(8.0);
    let mut on = true;
    ui.checkbox(
        &mut on,
        RichText::new("Toggle sample")
            .family(fam(th.body))
            .size(13.0),
    );
    ui.add_space(4.0);
    txt(
        ui,
        th,
        "State palette demonstrates default/hover/pressed/disabled + checkbox.",
        12.0,
        true,
    );
}

fn sc_tooltip(ui: &mut Ui, th: &Theme) {
    hdr(ui, th, "Tooltips", 20.0);
    ui.add_space(8.0);
    let resp = ui.button(RichText::new("Compare").family(fam(th.body)).color(th.ink));
    let rect = resp.rect.translate(egui::vec2(8.0, -6.0));
    let tip = egui::Rect::from_min_size(rect.min, egui::vec2(220.0, 44.0));
    ui.painter().rect_filled(tip, 6.0, th.panel_hi);
    ui.painter().rect_stroke(
        tip,
        6.0,
        Stroke::new(1.0, th.accent),
        egui::StrokeKind::Middle,
    );
    ui.painter().text(
        tip.min + egui::vec2(10.0, 8.0),
        egui::Align2::LEFT_TOP,
        "Side-by-side mineral comparison",
        egui::FontId::new(13.0, fam(th.body)),
        th.ink,
    );
}

fn sc_empty_loading(ui: &mut Ui, th: &Theme) {
    ui.horizontal_top(|ui| {
        ui.vertical(|ui| {
            hdr(ui, th, "Empty state", 16.0);
            ui.add_space(6.0);
            frame(ui, th, th.panel, 16.0, |ui| {
                txt(ui, th, "◇", 28.0, true);
                txt(ui, th, "No minerals match this filter.", 14.0, true);
                let _ = ui.button(
                    RichText::new("Clear filters")
                        .family(fam(th.body))
                        .color(th.ink),
                );
            });
        });
        ui.add_space(16.0);
        ui.vertical(|ui| {
            hdr(ui, th, "Loading state", 16.0);
            ui.add_space(6.0);
            frame(ui, th, th.panel, 16.0, |ui| {
                ui.horizontal(|ui| {
                    ui.add(egui::Spinner::default());
                    txt(ui, th, "Fetching catalogue…", 13.0, true);
                });
                for _ in 0..3 {
                    ui.add_space(4.0);
                    let (rect, _) =
                        ui.allocate_exact_size(egui::vec2(180.0, 12.0), egui::Sense::hover());
                    ui.painter().rect_filled(rect, 3.0, th.panel_hi);
                }
            });
        });
    });
}

fn sc_dense(ui: &mut Ui, th: &Theme) {
    hdr(ui, th, "Long-name & dense-data handling", 20.0);
    ui.add_space(6.0);
    let long = MINERALS.iter().find(|m| m.name.len() > 20).unwrap();
    txt(ui, th, "Ellipsized long name:", 12.0, true);
    let clipped: String = if long.name.chars().count() > 24 {
        let mut s: String = long.name.chars().take(24).collect();
        s.push('…');
        s
    } else {
        long.name.to_string()
    };
    txt(ui, th, &clipped, 14.0, false);
    ui.add_space(8.0);
    ui.horizontal(|ui| {
        for (i, h) in ["Name", "Cut", "Value", "Stock"].iter().enumerate() {
            ui.allocate_ui_with_layout(
                egui::vec2(if i == 0 { 150.0 } else { 70.0 }, 0.0),
                egui::Layout::left_to_right(egui::Align::Center),
                |ui| txt(ui, th, h, 12.0, true),
            );
        }
    });
    ui.separator();
    for m in MINERALS.iter().take(6) {
        ui.horizontal(|ui| {
            let n = if m.name.chars().count() > 18 {
                let mut s: String = m.name.chars().take(18).collect();
                s.push('…');
                s
            } else {
                m.name.to_string()
            };
            for (i, cell) in [
                n,
                m.cut.to_string(),
                m.value.to_string(),
                m.stock.to_string(),
            ]
            .into_iter()
            .enumerate()
            {
                ui.allocate_ui_with_layout(
                    egui::vec2(if i == 0 { 150.0 } else { 70.0 }, 0.0),
                    egui::Layout::left_to_right(egui::Align::Center),
                    |ui| txt(ui, th, &cell, 13.0, i != 0),
                );
            }
        });
    }
}

fn render(outdir: &str, th: &Theme, scenario: &str, w: u32, h: u32) {
    let pixels = gui_proto_egui::render_frame(w, h, |ui| {
        apply_theme(ui.ctx(), th);
        // Base backdrop: the harness clear colour is linear-on-sRGB (renders grey),
        // so paint the theme background first and let frames draw over it.
        ui.painter().rect_filled(
            egui::Rect::from_min_size(egui::pos2(0.0, 0.0), egui::vec2(w as f32, h as f32)),
            0.0,
            th.bg,
        );
        match scenario {
            "catalogue" => sc_catalogue(ui, th),
            "detail" => sc_detail(ui, th),
            "search" => sc_search(ui, th),
            "compare" => sc_compare(ui, th),
            "nav" => sc_nav(ui, th),
            "states" => sc_states(ui, th),
            "tooltip" => sc_tooltip(ui, th),
            "empty_loading" => sc_empty_loading(ui, th),
            "dense" => sc_dense(ui, th),
            _ => unreachable!(),
        }
    });
    assert!(
        gui_proto_egui::non_blank(&pixels),
        "{}/{scenario} blank (regression #9)",
        th.id
    );
    let path = format!("{outdir}/{}-{}-{}x{}.png", th.id, scenario, w, h);
    gui_proto_egui::save_png(&path, w, h, &pixels);
    println!("wrote {path} non-blank ok");
}

fn main() {
    let outdir = std::env::args()
        .nth(1)
        .unwrap_or_else(|| "doc05-shots".to_string());
    std::fs::create_dir_all(&outdir).expect("mkdir");
    let scenarios = [
        "catalogue",
        "detail",
        "search",
        "compare",
        "nav",
        "states",
        "tooltip",
        "empty_loading",
        "dense",
    ];
    for th in [theme_a(), theme_b(), theme_c()] {
        for sc in scenarios {
            render(&outdir, &th, sc, 1280, 720);
        }
    }
    // Resolution sweep on the main catalogue for direction A (layout code is shared).
    for (w, h) in [(1440, 900), (1920, 1080), (2560, 1440), (3840, 2160)] {
        render(&outdir, &theme_a(), "catalogue", w, h);
    }
    println!("done: {outdir}");
}
