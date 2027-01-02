//! M1 catalogue UI (doc 10 §M1, FR-1…FR-8): filter algebra controls, typed detail with
//! P-G1 hero raster and honesty labels, world-transition cleanup (#42), session prefs
//! with explicit save (#41). Driven ONLY through `EngineAdapter` — the same code runs
//! against `SimEngine` now and the native adapter later (directive §5).

use std::path::PathBuf;

use egui::{self, Color32, Pos2, Ui};
use rebuild_core::{
    CatalogRecord, EngineAdapter, LicenceLevel, MineralId, ResourceHandle, WorldId,
    catalog::{
        AvailabilityFilter, ColourBand, FilterSpec, SortDirection, SortKey, apply_filters,
        classify_record_colour,
    },
    commissions::{
        CandidateVerification, CommissionCandidateSpec, InventoryNonClaimSet,
        find_commission_candidates, read_commissions,
    },
    prefs::SessionPrefs,
    sources::{MerchantKind, find_source_routes},
};
use rebuild_sim::SimEngine;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Page {
    Catalogue,
    Sources,
    Commissions,
    Inventory,
}

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub enum Direction {
    #[default]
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
            // A. SELECTED (M4): Native game extension — charcoal shell, brass accent, parchment text.
            Direction::A => Theme {
                bg: Color32::from_rgb(24, 21, 18),
                panel: Color32::from_rgb(33, 28, 22),
                accent: Color32::from_rgb(182, 140, 78),
                text: Color32::from_rgb(236, 224, 203),
                font: "georgia",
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

pub struct App<E: EngineAdapter = SimEngine> {
    pub engine: E,
    pub opened: bool,
    pub search: String,
    pub family: Option<String>,
    pub selected: Option<MineralId>,
    pub error: Option<String>,
    pub direction: Direction,
    /// Badge shown in the top bar ("SIMULATED DATA" offline vs "LIVE GAME DATA").
    pub data_badge: &'static str,
    // Filter algebra controls (doc 01 #6 semantics, core::catalog).
    pub rank_min: Option<u32>,
    pub rank_max: Option<u32>,
    pub availability_only: bool,
    pub include_hidden: bool,
    pub gems_only: bool,
    pub sort_key: SortKey,
    pub sort_dir: SortDirection,
    pub player_licence: LicenceLevel,
    // M3 subsystem navigation + view state (#12/#14/#16/#17/#18).
    pub page: Page,
    pub sources_include_all: bool,
    pub commission_query: String,
    pub inventory_query: String,
    // #42 map-transition cleanup: world identity observed by the UI.
    last_world: WorldId,
    // #41 session preferences + explicit save.
    prefs: SessionPrefs,
    prefs_path: Option<PathBuf>,
    // P-G1 hero raster cache (doc 05 §4: detail panels embed the full raster).
    gem_cache: Option<(MineralId, egui::TextureHandle)>,
    session: Option<ResourceHandle>,
    search_focused: bool,
}

impl App<SimEngine> {
    pub fn new(direction: Direction) -> Self {
        Self::with_prefs(direction, None)
    }

    /// Load session prefs from `path` (lenient: invalid/missing → defaults, #41).
    pub fn with_prefs(direction: Direction, path: Option<PathBuf>) -> Self {
        let prefs = path
            .as_ref()
            .map(|p| SessionPrefs::load(p))
            .unwrap_or_default();
        let engine = SimEngine::new();
        Self::with_engine_and_prefs(direction, engine, "SIMULATED DATA", prefs, path)
    }
}

impl<E: EngineAdapter> App<E> {
    /// Construct the exact same UI over any `EngineAdapter` (live or simulated).
    pub fn with_engine(direction: Direction, engine: E, data_badge: &'static str) -> Self {
        Self::with_engine_and_prefs(direction, engine, data_badge, SessionPrefs::default(), None)
    }

    pub fn with_engine_and_prefs(
        direction: Direction,
        engine: E,
        data_badge: &'static str,
        prefs: SessionPrefs,
        prefs_path: Option<PathBuf>,
    ) -> Self {
        let availability_only = prefs.default_licence_only;
        let last_world = engine.world_identity();
        Self {
            engine,
            opened: false,
            search: String::new(),
            family: None,
            selected: None,
            error: None,
            direction,
            data_badge,
            rank_min: None,
            rank_max: None,
            availability_only,
            include_hidden: false,
            gems_only: false,
            sort_key: SortKey::Name,
            sort_dir: SortDirection::Asc,
            player_licence: LicenceLevel::Basic,
            page: Page::Catalogue,
            sources_include_all: false,
            commission_query: String::new(),
            inventory_query: String::new(),
            last_world,
            prefs,
            prefs_path,
            gem_cache: None,
            session: None,
            search_focused: false,
        }
    }

    /// Open the workshop: takes a session handle (ownership tracked, released on close).
    pub fn open(&mut self) {
        self.opened = true;
        self.session = Some(self.engine.open_session());
        if self.prefs.default_licence_only {
            self.availability_only = true;
        }
        if self.prefs.remember_filters {
            self.restore_remembered_filters();
        }
    }

    /// Close releases the owned session handle; engine-side GC is delayed by design.
    pub fn close(&mut self) {
        if let Some(h) = self.session.take() {
            self.engine.close_session(&h);
        }
        self.opened = false;
        self.selected = None;
    }

    /// #42 map-transition cleanup: close the UI, clear caches and filters, re-anchor
    /// world identity. Called automatically when the adapter reports a new world.
    pub fn handle_world_transition(&mut self) {
        self.close();
        self.search.clear();
        self.family = None;
        self.error = None;
        self.rank_min = None;
        self.rank_max = None;
        self.gems_only = false;
        self.include_hidden = false;
        self.availability_only = self.prefs.default_licence_only;
        self.sort_key = SortKey::Name;
        self.sort_dir = SortDirection::Asc;
        self.page = Page::Catalogue;
        self.sources_include_all = false;
        self.commission_query.clear();
        self.inventory_query.clear();
        self.gem_cache = None;
        self.last_world = self.engine.world_identity();
    }

    /// Rows visible under the current filter algebra (core::catalog::apply_filters).
    pub fn filtered(&self) -> Vec<CatalogRecord> {
        let spec = FilterSpec {
            query: self.search.clone(),
            family: self.family.clone(),
            rank_min: self.rank_min,
            rank_max: self.rank_max,
            colour_band: None,
            availability: if self.availability_only {
                AvailabilityFilter::EligibleOnly {
                    player_licence: self.player_licence,
                }
            } else {
                AvailabilityFilter::Any
            },
            sort: self.sort_key,
            direction: self.sort_dir,
            include_hidden: self.include_hidden,
            gems_only: self.gems_only,
        };
        apply_filters(&self.engine.catalog(), &spec)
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

    /// #41 explicit save: prefs file + (when remember_filters) the current filter
    /// algebra in a sibling file. Errors surface in the banner, never panic.
    pub fn save_prefs(&mut self) -> Result<(), String> {
        let path = self.prefs_path.clone().ok_or("no prefs path configured")?;
        self.prefs
            .save(&path)
            .map_err(|e| format!("prefs save failed: {e}"))?;
        if self.prefs.remember_filters {
            let spec = FilterSpec {
                query: self.search.clone(),
                family: self.family.clone(),
                rank_min: self.rank_min,
                rank_max: self.rank_max,
                colour_band: None,
                availability: AvailabilityFilter::Any,
                sort: self.sort_key,
                direction: self.sort_dir,
                include_hidden: self.include_hidden,
                gems_only: self.gems_only,
            };
            let side = side_filters_path(&path);
            serde_json::to_string(&spec)
                .map_err(|e| e.to_string())
                .and_then(|t| std::fs::write(side, t).map_err(|e| e.to_string()))?;
        }
        Ok(())
    }

    fn restore_remembered_filters(&mut self) {
        let Some(path) = &self.prefs_path else { return };
        let Ok(text) = std::fs::read_to_string(side_filters_path(path)) else {
            return;
        };
        let Ok(spec) = serde_json::from_str::<FilterSpec>(&text) else {
            return;
        };
        self.search = spec.query;
        self.family = spec.family;
        self.rank_min = spec.rank_min;
        self.rank_max = spec.rank_max;
        self.sort_key = spec.sort;
        self.sort_dir = spec.direction;
        self.include_hidden = spec.include_hidden;
        self.gems_only = spec.gems_only;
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
            egui::Key::Num1 => {
                self.page = Page::Catalogue;
                true
            }
            egui::Key::Num2 => {
                self.page = Page::Sources;
                true
            }
            egui::Key::Num3 => {
                self.page = Page::Commissions;
                true
            }
            egui::Key::Num4 => {
                self.page = Page::Inventory;
                true
            }
            _ => false,
        }
    }

    pub fn ui(&mut self, ui: &mut Ui) {
        let theme = self.direction.theme();

        // #42: world identity change is observed every frame and cleaned up once.
        if self.opened && self.engine.world_identity() != self.last_world {
            self.handle_world_transition();
        }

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
                for (p, label) in [
                    (Page::Catalogue, "Catalogue"),
                    (Page::Sources, "Sources"),
                    (Page::Commissions, "Commissions"),
                    (Page::Inventory, "Inventory"),
                ] {
                    if ui.selectable_label(self.page == p, label).clicked() {
                        self.page = p;
                    }
                }
                let resp = ui.add(
                    egui::TextEdit::singleline(&mut self.search)
                        .hint_text("Search specimens…")
                        .desired_width(180.0),
                );
                self.search_focused = resp.has_focus();
                // Data-source badge: simulated vs native must never be confused (doc 07).
                ui.label(
                    egui::RichText::new(self.data_badge)
                        .color(theme.accent)
                        .small(),
                );
                if ui.button("Close").clicked() {
                    self.close();
                }
            });
        });
        egui::Panel::top("filters").show(ui, |ui| {
            ui.horizontal(|ui| {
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
                // Filter algebra (#6): sort key + direction.
                egui::ComboBox::from_id_salt("sort")
                    .selected_text(match self.sort_key {
                        SortKey::Name => "Sort: name",
                        SortKey::Rank => "Sort: rank",
                        SortKey::Value => "Sort: value",
                    })
                    .show_ui(ui, |ui| {
                        for (k, label) in [
                            (SortKey::Name, "Sort: name"),
                            (SortKey::Rank, "Sort: rank"),
                            (SortKey::Value, "Sort: value"),
                        ] {
                            if ui.selectable_label(self.sort_key == k, label).clicked() {
                                self.sort_key = k;
                            }
                        }
                    });
                if ui
                    .button(if self.sort_dir == SortDirection::Asc {
                        "↑"
                    } else {
                        "↓"
                    })
                    .clicked()
                {
                    self.sort_dir = if self.sort_dir == SortDirection::Asc {
                        SortDirection::Desc
                    } else {
                        SortDirection::Asc
                    };
                }
                ui.checkbox(&mut self.availability_only, "Eligible only");
                ui.checkbox(&mut self.include_hidden, "Show hidden");
                ui.checkbox(&mut self.gems_only, "Gems only");
                if ui.button("Save prefs").clicked()
                    && let Err(e) = self.save_prefs()
                {
                    self.error = Some(e);
                }
                if ui.button("Force resource refusal").clicked() {
                    self.simulate_capability_failure();
                }
            });
        });

        if self.page == Page::Catalogue {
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
                            let mut label = format!("{}  ·  {}", r.display_name, r.family);
                            if !r.availability.is_available() {
                                label.push_str("  (availability unverified)");
                            }
                            ui.horizontal(|ui| {
                                gem_chip(ui, r);
                                if ui.selectable_label(selected, label).clicked() {
                                    self.selected = Some(r.id.clone());
                                }
                            });
                        }
                    });
                });
        }

        egui::CentralPanel::default()
            .frame(egui::Frame::central_panel(ui.style()).fill(theme.bg))
            .show(ui, |ui| {
                if let Some(err) = &self.error {
                    ui.colored_label(Color32::from_rgb(240, 120, 100), err);
                    if ui.button("Dismiss").clicked() {
                        self.error = None;
                    }
                }
                match self.page {
                    Page::Catalogue => match &self.selected {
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
                                let rec = rec.clone();
                                details(ui, &rec, theme, viewport_w > 900.0, |ui, rec| {
                                    self.hero_image(ui, rec)
                                });
                            }
                        }
                    },
                    Page::Sources => self.render_sources_page(ui, &theme),
                    Page::Commissions => self.render_commissions_page(ui, &theme),
                    Page::Inventory => self.render_inventory_page(ui, &theme),
                }
            });
    }

    fn render_sources_page(&mut self, ui: &mut Ui, theme: &Theme) {
        ui.heading(egui::RichText::new("Sources & Ore Composition").font(font_of(theme)));
        ui.label(
            egui::RichText::new(
                "Non-claims: stock unverified · probability unverified · reputation unverified.",
            )
            .italics()
            .small(),
        );
        ui.horizontal_wrapped(|ui| {
            egui::ComboBox::from_id_salt("sources_licence")
                .selected_text(format!("Licence: {:?}", self.player_licence))
                .show_ui(ui, |ui| {
                    for lvl in [
                        LicenceLevel::None,
                        LicenceLevel::Basic,
                        LicenceLevel::Advanced,
                        LicenceLevel::Master,
                    ] {
                        if ui
                            .selectable_label(self.player_licence == lvl, format!("{lvl:?}"))
                            .clicked()
                        {
                            self.player_licence = lvl;
                        }
                    }
                });
            ui.checkbox(
                &mut self.sources_include_all,
                "Include direct & locked routes",
            );
        });
        ui.separator();
        let compositions = self.engine.ore_compositions();
        let mut all_pools = Vec::new();
        for comp in &compositions {
            all_pools.extend(comp.flatten_pools());
        }
        let lines = self.engine.supply_lines();
        let routes = find_source_routes(
            &all_pools,
            &lines,
            self.player_licence,
            self.sources_include_all,
        );
        let selected_filter = self.selected.clone();
        let shown: Vec<_> = routes
            .iter()
            .filter(|r| match &selected_filter {
                Some(id) if !self.sources_include_all => &r.mineral == id,
                _ => true,
            })
            .collect();
        egui::ScrollArea::vertical().show(ui, |ui| {
            if shown.is_empty() {
                ui.label(egui::RichText::new("No matching supply routes.").italics());
            } else {
                for r in shown {
                    let kind = match r.merchant_kind {
                        MerchantKind::Merchant => "Merchant",
                        MerchantKind::DirectMerchant => "Direct (not availability)",
                        MerchantKind::RecordingAsset => "Recording (excluded)",
                    };
                    let badge = if r.eligible {
                        "ELIGIBLE"
                    } else {
                        "LOCKED/DIRECT"
                    };
                    ui.label(format!(
                        "[{badge}] {} · pool={} (w={}) · line={} · {kind} · gate={:?}",
                        r.mineral.0, r.pool.0, r.pool_weight, r.line, r.open_license_level
                    ));
                }
            }
            ui.separator();
            ui.label(
                egui::RichText::new("Ore compositions (raw configuration candidates only):")
                    .strong(),
            );
            for comp in &compositions {
                ui.label(format!(
                    "• {} ({}): {} raw pool(s), {} SDF config(s)",
                    comp.display_name,
                    comp.id,
                    comp.pools.len(),
                    comp.sdf_configs.len()
                ));
            }
        });
    }

    fn render_commissions_page(&mut self, ui: &mut Ui, theme: &Theme) {
        ui.heading(egui::RichText::new("Commissions").font(font_of(theme)));
        ui.label(
            egui::RichText::new(
                "Records are not necessarily active commissions; authored quests excluded with count.",
            )
            .italics()
            .small(),
        );
        let report = read_commissions(&self.engine.raw_commissions());
        ui.label(format!(
            "Journal: {} · Offers: {} · Active: {} · Excluded authored: {}",
            report.journal_count(),
            report.offer_count(),
            report.active_count(),
            report.excluded_authored
        ));
        ui.separator();
        for rec in &report.records {
            let active = if rec.is_active() {
                "active"
            } else {
                "not active"
            };
            ui.label(format!(
                "• {:?} · {} · {:?} ({active})",
                rec.source, rec.quest_id, rec.state
            ));
        }
        ui.separator();
        ui.label(egui::RichText::new("Manual candidate search (#17)").strong());
        ui.label(
            egui::RichText::new(CandidateVerification::HONESTY_LABEL)
                .italics()
                .small(),
        );
        ui.add(
            egui::TextEdit::singleline(&mut self.commission_query)
                .hint_text("Filter candidates by name, id, or family…")
                .desired_width(280.0),
        );
        let spec = CommissionCandidateSpec {
            query: self.commission_query.clone(),
            ..Default::default()
        };
        let matches = find_commission_candidates(&self.engine.catalog(), &spec);
        egui::ScrollArea::vertical().show(ui, |ui| {
            if matches.is_empty() {
                ui.label(egui::RichText::new("No candidates match.").italics());
            } else {
                for m in matches {
                    ui.label(format!(
                        "[NOT VERIFIED] {} · {} · rank {}",
                        m.record.display_name, m.record.family, m.record.rank
                    ));
                }
            }
        });
    }

    fn render_inventory_page(&mut self, ui: &mut Ui, theme: &Theme) {
        ui.heading(egui::RichText::new("Inventory").font(font_of(theme)));
        ui.label(
            egui::RichText::new(InventoryNonClaimSet::HONESTY_LABEL)
                .italics()
                .small(),
        );
        let inv = self.engine.inventory();
        let cat = self.engine.catalog();
        ui.horizontal_wrapped(|ui| {
            ui.add(
                egui::TextEdit::singleline(&mut self.inventory_query)
                    .hint_text("Search character items…")
                    .desired_width(240.0),
            );
            ui.label(format!("Total character items: {}", inv.total_count()));
        });
        ui.separator();
        let filtered = inv.filter_by_query(&self.inventory_query, &cat);
        egui::ScrollArea::vertical().show(ui, |ui| {
            if filtered.is_empty() {
                ui.label(egui::RichText::new("No matching character items.").italics());
            } else {
                for (stack, rec) in filtered {
                    match rec {
                        Some(r) => ui.label(format!(
                            "• {} ({}) · {} · qty {}",
                            r.display_name, stack.mineral.0, r.family, stack.count
                        )),
                        None => ui.label(format!(
                            "• {} (unmatched in catalogue) · qty {}",
                            stack.mineral.0, stack.count
                        )),
                    };
                }
            }
        });
    }

    /// P-G1 procedural raster (doc 05 §4 / doc 08): the detail hero embeds the full
    /// round-brilliant raster tinted by the mineral colour — not a painter approximation.
    fn hero_image(&mut self, ui: &mut Ui, rec: &CatalogRecord) -> egui::TextureHandle {
        if let Some((id, tex)) = &self.gem_cache
            && *id == rec.id
        {
            return tex.clone();
        }
        let gem = gem_proto::geometry::round_brilliant();
        let rgba = gem_proto::raster::render(
            &gem,
            gem_proto::raster::Camera {
                azimuth_rad: 0.6,
                elevation_rad: 0.9,
                scale: 110.0,
            },
            256,
            256,
            rec.colour_rgb.into(),
        );
        let color = egui::ColorImage::from_rgba_unmultiplied([256, 256], &rgba);
        let tex = ui.ctx().load_texture(
            format!("gem-{}", rec.id.0),
            color,
            egui::TextureOptions::default(),
        );
        self.gem_cache = Some((rec.id.clone(), tex.clone()));
        tex
    }
}

fn side_filters_path(prefs_path: &std::path::Path) -> PathBuf {
    let mut side = prefs_path.as_os_str().to_os_string();
    side.push(".filters.json");
    PathBuf::from(side)
}

/// Faceted round-brilliant-ish swatch painted with egui shapes (list chips only; the
/// detail hero is the P-G1 raster above).
#[allow(dead_code)]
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

fn details(
    ui: &mut Ui,
    rec: &CatalogRecord,
    theme: Theme,
    wide: bool,
    hero: impl FnOnce(&mut Ui, &CatalogRecord) -> egui::TextureHandle,
) {
    let tex = hero(ui, rec);
    let size = if wide { 220.0 } else { 160.0 };
    if wide {
        ui.horizontal_top(|ui| {
            ui.add(egui::Image::from_texture(&tex).fit_to_exact_size(egui::vec2(size, size)));
            ui.vertical(|ui| {
                ui.add_space(8.0);
                fields(ui, rec, theme);
            });
        });
    } else {
        ui.add(egui::Image::from_texture(&tex).fit_to_exact_size(egui::vec2(size, size)));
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
    let band = classify_record_colour(rec);
    ui.label(format!("Display colour: {band:?}"));
    ui.label(
        egui::RichText::new(ColourBand::HONESTY_LABEL)
            .italics()
            .small(),
    );
    match rec.availability {
        rebuild_core::catalog::Availability::Confirmed { licence } => {
            ui.label(format!("Availability: confirmed at licence {licence:?}"));
        }
        rebuild_core::catalog::Availability::Unknown => {
            ui.label("Availability: unverified — no eligible supply line observed.");
        }
    }
    if rec.hidden {
        ui.label(
            egui::RichText::new("Hidden row (codex-excluded)")
                .italics()
                .small(),
        );
    }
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

    #[test]
    fn world_transition_closes_ui_and_clears_caches() {
        // #42: a new world identity must close the UI and reset filters/caches.
        let mut app = App::new(Direction::B);
        app.open();
        app.search = "qua".into();
        app.family = Some("Quartz".into());
        app.move_selection(1);
        app.engine.switch_world(WorldId(9));
        let ctx = egui::Context::default();
        ctx.set_pixels_per_point(1.0);
        let mut out = ctx.run_ui(egui::RawInput::default(), |root| app.ui(root));
        out.textures_delta.clear();
        assert!(!app.opened, "map transition closes the workshop UI");
        assert!(app.search.is_empty() && app.family.is_none());
        assert!(app.selected.is_none() && app.session.is_none());
        assert_eq!(app.last_world, WorldId(9));
    }

    #[test]
    fn prefs_round_trip_and_invalid_files_default() {
        let dir = std::env::temp_dir();
        let good = dir.join(format!("ale_prefs_good_{}.json", std::process::id()));
        let bad = dir.join(format!("ale_prefs_bad_{}.json", std::process::id()));
        std::fs::write(&bad, "{garbage").unwrap();
        // Invalid file → defaults, never crash (#41).
        let app = App::with_prefs(Direction::A, Some(bad.clone()));
        assert_eq!(app.prefs, SessionPrefs::default());
        // Explicit save + remember_filters round-trip.
        let mut app = App::with_prefs(Direction::A, Some(good.clone()));
        app.prefs = SessionPrefs {
            remember_filters: true,
            default_licence_only: true,
        };
        app.open();
        app.search = "qua".into();
        app.sort_key = SortKey::Value;
        app.save_prefs().unwrap();
        drop(app);
        let mut reopened = App::with_prefs(Direction::A, Some(good.clone()));
        assert!(reopened.prefs.remember_filters);
        assert!(reopened.availability_only, "default_licence_only applied");
        reopened.open();
        assert_eq!(reopened.search, "qua", "remembered filters restored");
        assert_eq!(reopened.sort_key, SortKey::Value);
        let _ = std::fs::remove_file(&good);
        let _ = std::fs::remove_file(dir.join(format!(
            "ale_prefs_good_{}.json.filters.json",
            std::process::id()
        )));
        let _ = std::fs::remove_file(&bad);
    }

    #[test]
    fn sort_direction_and_availability_toggle_change_rows() {
        let mut app = App::new(Direction::C);
        app.open();
        app.sort_key = SortKey::Value;
        app.sort_dir = SortDirection::Desc;
        let rows = app.filtered();
        assert!(
            rows.windows(2)
                .all(|w| w[0].value_minor >= w[1].value_minor)
        );
        // Eligible-only hides Unknown-availability rows without promoting them.
        app.availability_only = true;
        let rows2 = app.filtered();
        assert!(rows2.iter().all(|r| r.availability.is_available()));
        assert!(rows2.len() <= rows.len());
    }

    #[test]
    fn m3_pages_render_and_reset_on_world_transition() {
        let mut app = App::new(Direction::A);
        app.open();
        let ctx = egui::Context::default();
        ctx.set_pixels_per_point(1.0);
        for page in [
            Page::Catalogue,
            Page::Sources,
            Page::Commissions,
            Page::Inventory,
        ] {
            app.page = page;
            app.sources_include_all = page == Page::Sources;
            app.commission_query = "ruby".into();
            app.inventory_query = "amethyst".into();
            let mut out = ctx.run_ui(egui::RawInput::default(), |root| app.ui(root));
            out.textures_delta.clear();
        }
        // #42 map transition resets M3 navigation and filter state too.
        app.engine.switch_world(WorldId(42));
        let mut out = ctx.run_ui(egui::RawInput::default(), |root| app.ui(root));
        out.textures_delta.clear();
        assert_eq!(app.page, Page::Catalogue);
        assert!(!app.sources_include_all);
        assert!(app.commission_query.is_empty());
        assert!(app.inventory_query.is_empty());
    }

    #[test]
    fn m4_default_direction_is_native_a() {
        assert_eq!(Direction::default(), Direction::A);
        let t = Direction::A.theme();
        // Charcoal shell + brass accent (#B68C4E) + parchment text (#ECE0CB).
        assert_eq!(t.accent, Color32::from_rgb(182, 140, 78));
    }

    #[test]
    fn m5_keyboard_page_nav_respects_search_focus_and_error_injection() {
        let mut app = App::new(Direction::default());
        app.open();
        // While search is focused, digit keys must NOT steal input.
        app.search_focused = true;
        assert!(!app.handle_key(egui::Key::Num2));
        assert_eq!(app.page, Page::Catalogue);

        app.search_focused = false;
        assert!(app.handle_key(egui::Key::Num2));
        assert_eq!(app.page, Page::Sources);
        assert!(app.handle_key(egui::Key::Num3));
        assert_eq!(app.page, Page::Commissions);
        assert!(app.handle_key(egui::Key::Num4));
        assert_eq!(app.page, Page::Inventory);
        assert!(app.handle_key(egui::Key::Num1));
        assert_eq!(app.page, Page::Catalogue);

        // Error injection surfaces an honest banner without mutating catalogue rows.
        let before = app.engine.catalog().len();
        app.simulate_capability_failure();
        assert!(app.error.is_some());
        assert_eq!(app.engine.catalog().len(), before);
    }
}
