//! M0 vertical slice UI (doc 10 §M0): open/close, browsing, search, family filter,
//! selection, details with faceted gem swatch, keyboard + mouse paths, empty and error
//! states, resolution-aware layout. Driven ONLY through `EngineAdapter` — the same code
//! runs against `SimEngine` now and the native adapter later (directive §5).

use egui::{self, Color32, Pos2, Ui};
use rebuild_core::{CatalogRecord, EngineAdapter, MineralId, ResourceHandle};
use rebuild_sim::SimEngine;

#[derive(Clone, Copy, PartialEq, Eq)]
pub enum Direction {
    A,
    B,
    C,
}

/// Doc 05 direction palettes. Prototype typography = system fonts; production bundles
/// an open-license font (doc 02 resource discipline).
pub struct Theme {
    pub bg: Color32,
    pub panel: Color32,
    pub accent: Color32,
    pub text: Color32,
    pub font: &'static str,
}

impl Direction {
    pub fn theme(self) -> Theme {
        match self {
            // A. Native game extension: dark slate + ore-gold accents.
            Direction::A => Theme {
                bg: Color32::from_rgb(18, 20, 26),
                panel: Color32::from_rgb(26, 29, 38),
                accent: Color32::from_rgb(214, 178, 94),
                text: Color32::from_rgb(226, 228, 234),
                font: "arial",
            },
            // B. Premium artisan workshop: plum + parchment serif.
            Direction::B => Theme {
                bg: Color32::from_rgb(30, 20, 34),
                panel: Color32::from_rgb(44, 28, 50),
                accent: Color32::from_rgb(216, 146, 168),
                text: Color32::from_rgb(240, 230, 226),
                font: "georgia",
            },
            // C. Contemporary immersive: near-black + cyan glass.
            Direction::C => Theme {
                bg: Color32::from_rgb(10, 12, 16),
                panel: Color32::from_rgb(18, 22, 30),
                accent: Color32::from_rgb(96, 208, 232),
                text: Color32::from_rgb(224, 230, 238),
                font: "calibri",
            },
        }
    }
}

pub struct App {
    pub engine: SimEngine,
    pub opened: bool,
    pub search: String,
    pub family: Option<String>,
    pub selected: Option<MineralId>,
    pub error: Option<String>,
    pub direction: Direction,
    session: Option<ResourceHandle>,
    search_focused: bool,
}

impl App {
    pub fn new(direction: Direction) -> Self {
        Self {
            engine: SimEngine::new(),
            opened: false,
            search: String::new(),
            family: None,
            selected: None,
            error: None,
            direction,
            session: None,
            search_focused: false,
        }
    }

    /// Open the workshop: takes a session handle (ownership tracked, released on close).
    pub fn open(&mut self) {
        self.opened = true;
        self.session = Some(self.engine.open_session());
    }

    /// Close releases the owned session handle; engine-side GC is delayed by design.
    pub fn close(&mut self) {
        if let Some(h) = self.session.take() {
            self.engine.close_session(&h);
        }
        self.opened = false;
        self.selected = None;
    }

    /// Rows visible under the current family filter + search text.
    pub fn filtered(&self) -> Vec<CatalogRecord> {
        let q = self.search.to_lowercase();
        self.engine
            .catalog()
            .into_iter()
            .filter(|r| {
                self.family
                    .as_deref()
                    .is_none_or(|f| f == r.family.as_str())
                    && (q.is_empty()
                        || r.display_name.to_lowercase().contains(&q)
                        || r.family.to_lowercase().contains(&q))
            })
            .collect()
    }

    /// Cycle selection through the filtered rows; delta ±1. Empty list = no-op.
    pub fn move_selection(&mut self, delta: i32) {
        let rows = self.filtered();
        if rows.is_empty() {
            return;
        }
        let pos = match &self.selected {
            Some(id) => rows.iter().position(|r| &r.id == id).unwrap_or(0),
            None => usize::MAX,
        };
        let next = if pos == usize::MAX {
            0
        } else {
            (pos as i64 + delta as i64).rem_euclid(rows.len() as i64) as usize
        };
        self.selected = Some(rows[next].id.clone());
    }

    /// Simulate an engine capability refusal: request an unregistered resource role and
    /// show the honest-degradation banner instead of fabricating data.
    pub fn simulate_capability_failure(&mut self) {
        let refused = self
            .engine
            .request_resource(&ResourceHandle("ui.icon.not-registered".into()));
        self.error = Some(if refused {
            "Native resource unavailable — showing simulated swatch.".into()
        } else {
            "Unexpected: refusal did not occur.".into()
        });
    }

    /// Key handling; returns true when the key was consumed by the app.
    pub fn handle_key(&mut self, key: egui::Key) -> bool {
        if !self.opened {
            return false;
        }
        // While typing in search, only Escape escapes the field.
        if self.search_focused && key != egui::Key::Escape {
            return false;
        }
        match key {
            egui::Key::Escape => {
                self.close();
                true
            }
            egui::Key::ArrowDown => {
                self.move_selection(1);
                true
            }
            egui::Key::ArrowUp => {
                self.move_selection(-1);
                true
            }
            _ => false,
        }
    }

    pub fn ui(&mut self, ui: &mut Ui) {
        let theme = self.direction.theme();

        // Keyboard path (injected events reach us here; real keys arrive the same way).
        let events: Vec<egui::Event> = ui.ctx().input(|i| i.events.clone());
        for ev in events {
            if let egui::Event::Key { key, pressed, .. } = ev
                && pressed
                && self.handle_key(key)
            {
                // consumed
            }
        }

        if !self.opened {
            egui::CentralPanel::default()
                .frame(egui::Frame::central_panel(ui.style()).fill(theme.bg))
                .show(ui, |ui| {
                    ui.vertical_centered(|ui| {
                        ui.add_space(ui.available_height() / 3.0);
                        ui.heading(egui::RichText::new("Abyssal Lapidary").font(font_of(&theme)));
                        ui.label("Workshop closed — no engine resources held.");
                        ui.add_space(12.0);
                        if ui.button("Open workshop").clicked() {
                            self.open();
                        }
                    });
                });
            return;
        }

        let viewport_w = ui.available_width();
        let side_w = (viewport_w * 0.28).clamp(240.0, 420.0);

        egui::Panel::top("bar").show(ui, |ui| {
            ui.horizontal(|ui| {
                ui.heading(egui::RichText::new("Abyssal Lapidary").font(font_of(&theme)));
                let resp = ui.add(
                    egui::TextEdit::singleline(&mut self.search)
                        .hint_text("Search specimens…")
                        .desired_width(220.0),
                );
                self.search_focused = resp.has_focus();
                let families: Vec<String> = {
                    let mut f: Vec<String> = self
                        .engine
                        .catalog()
                        .iter()
                        .map(|r| r.family.clone())
                        .collect();
                    f.sort();
                    f.dedup();
                    f
                };
                egui::ComboBox::from_id_salt("family")
                    .selected_text(self.family.as_deref().unwrap_or("All families"))
                    .show_ui(ui, |ui| {
                        if ui
                            .selectable_label(self.family.is_none(), "All families")
                            .clicked()
                        {
                            self.family = None;
                        }
                        for f in &families {
                            if ui
                                .selectable_label(self.family.as_deref() == Some(f), f)
                                .clicked()
                            {
                                self.family = Some(f.clone());
                            }
                        }
                    });
                // Data-source badge: simulated vs native must never be confused (doc 07).
                ui.label(
                    egui::RichText::new("SIMULATED DATA")
                        .color(theme.accent)
                        .small(),
                );
                if ui.button("Force resource refusal").clicked() {
                    self.simulate_capability_failure();
                }
                if ui.button("Close").clicked() {
                    self.close();
                }
            });
        });

        egui::Panel::left("list")
            .resizable(true)
            .default_size(side_w)
            .show(ui, |ui| {
                ui.group(|ui| {
                    ui.set_min_width(side_w - 16.0);
                    let rows = self.filtered();
                    if rows.is_empty() {
                        ui.label(egui::RichText::new("No specimens match.").italics());
                        if ui.button("Clear search").clicked() {
                            self.search.clear();
                            self.family = None;
                        }
                    }
                    for r in &rows {
                        let selected = self.selected.as_ref() == Some(&r.id);
                        let resp = ui.selectable_label(selected, {
                            format!("{}  ·  {}", r.display_name, r.family)
                        });
                        if resp.clicked() {
                            self.selected = Some(r.id.clone());
                        }
                        gem_chip(ui, r);
                    }
                });
            });

        egui::CentralPanel::default()
            .frame(egui::Frame::central_panel(ui.style()).fill(theme.bg))
            .show(ui, |ui| {
                if let Some(err) = &self.error {
                    ui.colored_label(Color32::from_rgb(240, 120, 100), err);
                    if ui.button("Dismiss").clicked() {
                        self.error = None;
                    }
                }
                match &self.selected {
                    None => {
                        ui.vertical_centered(|ui| {
                            ui.add_space(ui.available_height() / 3.0);
                            ui.label(
                                egui::RichText::new("Select a specimen to inspect it.")
                                    .font(font_of(&theme)),
                            );
                            ui.label("(↑/↓ move · Enter selects · Esc closes)");
                        });
                    }
                    Some(id) => {
                        if let Some(rec) = self.engine.catalog().iter().find(|r| &r.id == id) {
                            details(ui, rec, theme, viewport_w > 900.0);
                        }
                    }
                }
            });
    }
}

/// Faceted round-brilliant-ish swatch painted with egui shapes (P-G1 topology spirit:
/// outline ring + table polygon + facet spokes; no SceneCapture2D, doc 08).
fn gem_swatch(ui: &mut Ui, rgb: (u8, u8, u8), size: f32) {
    let (rect, _) = ui.allocate_exact_size(egui::vec2(size, size), egui::Sense::hover());
    let p = ui.painter();
    let c = rect.center();
    let r = size * 0.46;
    let ring: Vec<Pos2> = (0..16)
        .map(|i| {
            let a = i as f32 * std::f32::consts::TAU / 16.0 - std::f32::consts::FRAC_PI_2;
            Pos2::new(c.x + a.cos() * r, c.y + a.sin() * r)
        })
        .collect();
    let base = Color32::from_rgb(rgb.0, rgb.1, rgb.2);
    p.add(egui::Shape::convex_polygon(
        ring.clone(),
        base,
        egui::Stroke::NONE,
    ));
    let table: Vec<Pos2> = (0..8)
        .map(|i| {
            let a = i as f32 * std::f32::consts::TAU / 8.0 - std::f32::consts::FRAC_PI_2;
            Pos2::new(c.x + a.cos() * r * 0.55, c.y + a.sin() * r * 0.55)
        })
        .collect();
    let light = Color32::from_rgb(
        (rgb.0 as u16 + 60).min(255) as u8,
        (rgb.1 as u16 + 60).min(255) as u8,
        (rgb.2 as u16 + 60).min(255) as u8,
    );
    p.add(egui::Shape::convex_polygon(
        table.clone(),
        light,
        egui::Stroke::NONE,
    ));
    let facet = egui::Stroke::new(1.0, Color32::from_black_alpha(90));
    for (o, t) in ring.iter().step_by(2).zip(table.iter()) {
        p.line_segment([*o, *t], facet);
    }
}

fn font_of(t: &Theme) -> egui::FontId {
    egui::FontId::new(18.0, egui::FontFamily::Name(t.font.into()))
}

/// Small colour chip beside each list row.
fn gem_chip(ui: &mut Ui, rec: &CatalogRecord) {
    let (rect, _) = ui.allocate_exact_size(egui::vec2(10.0, 10.0), egui::Sense::hover());
    ui.painter().rect_filled(
        rect,
        2.0,
        Color32::from_rgb(rec.colour_rgb.0, rec.colour_rgb.1, rec.colour_rgb.2),
    );
}

fn details(ui: &mut Ui, rec: &CatalogRecord, theme: Theme, wide: bool) {
    if wide {
        ui.horizontal_top(|ui| {
            gem_swatch(ui, rec.colour_rgb, 180.0);
            ui.vertical(|ui| {
                ui.add_space(8.0);
                fields(ui, rec, theme);
            });
        });
    } else {
        gem_swatch(ui, rec.colour_rgb, 140.0);
        fields(ui, rec, theme);
    }
}

fn fields(ui: &mut Ui, rec: &CatalogRecord, theme: Theme) {
    ui.heading(egui::RichText::new(&rec.display_name).font(font_of(&theme)));
    ui.label(format!("Family: {}", rec.family));
    ui.label(format!("Rank: {}", rec.rank));
    ui.label(format!(
        "Value: {}.{:02}",
        rec.value_minor.0 / 100,
        rec.value_minor.0 % 100
    ));
}

#[cfg(test)]
mod tests {
    use super::*;

    fn key(k: egui::Key) -> egui::Event {
        egui::Event::Key {
            key: k,
            physical_key: None,
            pressed: true,
            repeat: false,
            modifiers: Default::default(),
        }
    }

    #[test]
    fn keyboard_arrows_move_selection_and_escape_closes() {
        // Bare egui Context (no wgpu): proves the event→handler wiring deterministically;
        // pixel rendering is covered by the shot matrix, not by unit tests.
        let mut app = App::new(Direction::B);
        app.open();
        let first = app.filtered()[0].id.clone();
        let ctx = egui::Context::default();
        ctx.set_pixels_per_point(1.0);
        let press = |k: egui::Key, app: &mut App| {
            let mut out = ctx.run_ui(
                egui::RawInput {
                    events: vec![key(k)],
                    ..Default::default()
                },
                |root| app.ui(root),
            );
            out.textures_delta.clear();
        };
        press(egui::Key::ArrowDown, &mut app);
        assert_eq!(app.selected, Some(first.clone()));
        press(egui::Key::ArrowUp, &mut app);
        assert_ne!(
            app.selected,
            Some(first.clone()),
            "wrap-around moves selection"
        );
        press(egui::Key::Escape, &mut app);
        assert!(!app.opened && app.session.is_none());
    }

    #[test]
    fn close_releases_session_handle() {
        let mut app = App::new(Direction::A);
        app.open();
        assert!(app.session.is_some());
        app.close();
        assert!(app.session.is_none());
    }

    #[test]
    fn search_filters_and_empty_state_reported() {
        let mut app = App::new(Direction::C);
        app.open();
        app.search = "zzz-no-match".into();
        assert!(app.filtered().is_empty());
    }
}
