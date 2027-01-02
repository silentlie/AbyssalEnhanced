//! Persistent interactive `egui` session driving the real Direction A `App<LiveSnapshotEngine>`
//! from native Win32 input events forwarded by `CppMod.cpp`.

use std::sync::{Mutex, OnceLock};

use gui_proto_egui::{
    app::{App, Direction, Page},
    egui,
};

use crate::LiveSnapshotEngine;

/// Persistent UI session state across frames (preserves focus, scroll, filters, selection).
pub struct LiveUiSession {
    pub app: App<LiveSnapshotEngine>,
    pub events: Vec<egui::Event>,
    pub modifiers: egui::Modifiers,
    pub last_size: (u32, u32),
    pub pixels_per_point: f32,
    pub dirty: bool,
    pub data_version: u64,
}

impl LiveUiSession {
    pub fn new(engine: LiveSnapshotEngine, badge: &'static str) -> Self {
        let app = App::with_engine(Direction::A, engine, badge);
        Self {
            app,
            events: Vec::new(),
            modifiers: egui::Modifiers::NONE,
            last_size: (0, 0),
            pixels_per_point: 1.0,
            dirty: true,
            data_version: 0,
        }
    }

    pub fn sync_engine(&mut self, engine: LiveSnapshotEngine, badge: &'static str, version: u64) {
        if self.data_version != version {
            self.app.engine = engine;
            self.app.data_badge = badge;
            self.data_version = version;
            self.dirty = true;
        }
    }

    pub fn build_raw_input(&mut self, width: u32, height: u32) -> egui::RawInput {
        let events = std::mem::take(&mut self.events);
        egui::RawInput {
            screen_rect: Some(egui::Rect::from_min_size(
                egui::Pos2::ZERO,
                egui::vec2(
                    width as f32 / self.pixels_per_point,
                    height as f32 / self.pixels_per_point,
                ),
            )),
            events,
            ..Default::default()
        }
    }

    pub fn page_code(&self) -> u8 {
        match self.app.page {
            Page::Catalogue => 0,
            Page::Sources => 1,
            Page::Commissions => 2,
            Page::Inventory => 3,
        }
    }

    pub fn selected_index(&self) -> i32 {
        let rows = self.app.filtered();
        match &self.app.selected {
            Some(id) => rows
                .iter()
                .position(|r| &r.id == id)
                .map(|i| i as i32)
                .unwrap_or(-1),
            None => -1,
        }
    }
}

pub fn session_slot() -> &'static Mutex<Option<LiveUiSession>> {
    static SLOT: OnceLock<Mutex<Option<LiveUiSession>>> = OnceLock::new();
    SLOT.get_or_init(|| Mutex::new(None))
}

/// Map a Win32 virtual-key code (`VK_*`) to an `egui::Key`.
pub fn vk_to_egui_key(vk: u32) -> Option<egui::Key> {
    use egui::Key;
    Some(match vk {
        0x08 => Key::Backspace,
        0x09 => Key::Tab,
        0x0D => Key::Enter,
        0x1B => Key::Escape,
        0x20 => Key::Space,
        0x21 => Key::PageUp,
        0x22 => Key::PageDown,
        0x23 => Key::End,
        0x24 => Key::Home,
        0x25 => Key::ArrowLeft,
        0x26 => Key::ArrowUp,
        0x27 => Key::ArrowRight,
        0x28 => Key::ArrowDown,
        0x2E => Key::Delete,
        0x30 => Key::Num0,
        0x31 => Key::Num1,
        0x32 => Key::Num2,
        0x33 => Key::Num3,
        0x34 => Key::Num4,
        0x35 => Key::Num5,
        0x36 => Key::Num6,
        0x37 => Key::Num7,
        0x38 => Key::Num8,
        0x39 => Key::Num9,
        0x41 => Key::A,
        0x42 => Key::B,
        0x43 => Key::C,
        0x44 => Key::D,
        0x45 => Key::E,
        0x46 => Key::F,
        0x47 => Key::G,
        0x48 => Key::H,
        0x49 => Key::I,
        0x4A => Key::J,
        0x4B => Key::K,
        0x4C => Key::L,
        0x4D => Key::M,
        0x4E => Key::N,
        0x4F => Key::O,
        0x50 => Key::P,
        0x51 => Key::Q,
        0x52 => Key::R,
        0x53 => Key::S,
        0x54 => Key::T,
        0x55 => Key::U,
        0x56 => Key::V,
        0x57 => Key::W,
        0x58 => Key::X,
        0x59 => Key::Y,
        0x5A => Key::Z,
        0x70 => Key::F1,
        0x71 => Key::F2,
        0x72 => Key::F3,
        0x73 => Key::F4,
        0x74 => Key::F5,
        0x75 => Key::F6,
        0x76 => Key::F7,
        0x77 => Key::F8,
        0x78 => Key::F9,
        0x79 => Key::F10,
        0x7A => Key::F11,
        0x7B => Key::F12,
        _ => return None,
    })
}
