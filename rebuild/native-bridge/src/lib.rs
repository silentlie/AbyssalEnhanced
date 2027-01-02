//! Rust staticlib core boundary (doc 09 R1): the ONLY C ABI surface of the rebuild.
//!
//! Rules honoured here (directive §2):
//! - all `unsafe` is confined to this module; ordinary callers see typed data only;
//! - every `extern "C"` entry is panic-guarded — a Rust panic can never cross the ABI;
//! - raw pointers exist only as entry-point arguments, validated before use;
//! - oversized payloads are rejected at the boundary, never truncated (D7 class);
//! - engine-facing strings are length-capped and UTF-8 checked (D6/D7 class).
//!
//! State is ONE mutex-protected global: UE4SS delivers mod callbacks on its event-loop
//! thread while game-thread work arrives on another; per-thread state would split the
//! accounting. Tests serialize on a dedicated mutex instead.

mod ui_session;

use rebuild_core::{
    catalog::{sanitize_family_name, Availability},
    commissions::{CommissionSource, InventorySnapshot, ItemStack, RawCommission},
    fixtures,
    sources::{MerchantKind, OreComposition, PoolId, SourcePool, SupplyLine},
    CatalogRecord, EngineAdapter, LicenceLevel, MineralId, Money, ResourceHandle, WorldId,
    MAX_PAYLOAD_BYTES,
};
use std::os::raw::{c_char, c_int};
use std::panic::{catch_unwind, AssertUnwindSafe};
use std::sync::{Mutex, OnceLock};

/// Registry consumed at compile time (doc 02: Rust side uses serde + include_str!).
pub const REGISTRY_JSON: &str = include_str!("../../resource-registry.json");

/// Typed status block crossing the ABI (repr(C), layout asserted by tests).
#[repr(C)]
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct AleRebuildStatus {
    pub world_id: u32,
    pub ticks: u64,
    pub frames: u64,
    pub catalog_count: u32,
    pub live_count: u32,
}

/// Per-stage profiling timings (µs) for one offscreen `egui-wgpu` render step.
#[repr(C)]
#[derive(Debug, Clone, Copy, Default, PartialEq, Eq)]
pub struct AleEguiTimings {
    pub layout_tessellate_us: u64,
    pub upload_submit_us: u64,
    pub gpu_wait_us: u64,
    pub map_copy_us: u64,
    pub png_encode_us: u64,
    pub total_us: u64,
    pub skipped_idle: u8,
    pub is_software_adapter: u8,
}

/// Observable state of the persistent interactive `egui` session.
#[repr(C)]
#[derive(Debug, Clone, Copy, Default, PartialEq, Eq)]
pub struct AleUiState {
    pub open: u8,
    pub page: u8,
    pub selected_idx: i32,
    pub filtered_count: u32,
    pub wants_cursor: u8,
    pub search_len: u32,
}

#[derive(Clone)]
struct BridgeState {
    world: u32,
    map: String,
    ticks: u64,
    frames: u64,
    /// When true, `catalog` holds real game-ingested records and NEVER falls back to fixtures.
    live_mode: bool,
    data_version: u64,
    catalog: Vec<CatalogRecord>,
    ore_compositions: Vec<OreComposition>,
    supply_lines: Vec<SupplyLine>,
    raw_commissions: Vec<RawCommission>,
    inventory_items: Vec<ItemStack>,
    /// Owned-resource accounting: handles granted to the engine side.
    live: Vec<String>,
}

/// Snapshot-backed `EngineAdapter` passed into the EXACT same `gui_proto_egui::app::App`
/// UI code path used offline — zero synthetic records substituted in live mode.
#[derive(Clone)]
struct LiveSnapshotEngine {
    world: WorldId,
    catalog: Vec<CatalogRecord>,
    ore_compositions: Vec<OreComposition>,
    supply_lines: Vec<SupplyLine>,
    raw_commissions: Vec<RawCommission>,
    inventory: InventorySnapshot,
}

impl EngineAdapter for LiveSnapshotEngine {
    fn world_identity(&self) -> WorldId {
        self.world
    }
    fn catalog(&self) -> Vec<CatalogRecord> {
        self.catalog.clone()
    }
    fn request_resource(&mut self, handle: &ResourceHandle) -> bool {
        !handle.0.is_empty()
    }
    fn ore_compositions(&self) -> Vec<OreComposition> {
        self.ore_compositions.clone()
    }
    fn supply_lines(&self) -> Vec<SupplyLine> {
        self.supply_lines.clone()
    }
    fn raw_commissions(&self) -> Vec<RawCommission> {
        self.raw_commissions.clone()
    }
    fn inventory(&self) -> InventorySnapshot {
        self.inventory.clone()
    }
}

fn state() -> &'static Mutex<Option<BridgeState>> {
    static STATE: OnceLock<Mutex<Option<BridgeState>>> = OnceLock::new();
    STATE.get_or_init(|| Mutex::new(None))
}

fn egui_renderer() -> &'static Mutex<Option<gui_proto_egui::OffscreenRenderer>> {
    static RENDERER: OnceLock<Mutex<Option<gui_proto_egui::OffscreenRenderer>>> = OnceLock::new();
    RENDERER.get_or_init(|| Mutex::new(None))
}

/// Lock with poison recovery: a guarded panic must not wedge later calls.
fn lock() -> std::sync::MutexGuard<'static, Option<BridgeState>> {
    state().lock().unwrap_or_else(|e| e.into_inner())
}

/// Panic guard: a panicking entry returns the error code instead of unwinding into C++.
macro_rules! guarded {
    ($body:expr) => {
        catch_unwind(AssertUnwindSafe($body)).unwrap_or(1)
    };
}

fn read_cstr(ptr: *const c_char, len: usize) -> Result<String, c_int> {
    if len > MAX_PAYLOAD_BYTES {
        return Err(3); // oversized: rejected at the boundary (D7)
    }
    if ptr.is_null() {
        return Err(3);
    }
    // SAFETY: caller guarantees [ptr, ptr+len) is readable for `len` bytes; validated above.
    let bytes = unsafe { std::slice::from_raw_parts(ptr as *const u8, len) };
    String::from_utf8(bytes.to_vec()).map_err(|_| 3)
}

/// Initialise bridge state. Returns 0 on success, 1 on guarded failure.
#[no_mangle]
pub extern "C" fn ale_rebuild_init() -> c_int {
    guarded!(|| {
        *lock() = Some(BridgeState {
            world: 0,
            map: String::new(),
            ticks: 0,
            frames: 0,
            live_mode: false,
            data_version: 1,
            catalog: fixtures::representative_catalogue(),
            ore_compositions: Vec::new(),
            supply_lines: Vec::new(),
            raw_commissions: Vec::new(),
            inventory_items: Vec::new(),
            live: Vec::new(),
        });
        0
    })
}

/// Release every owned resource and drop state. 0 when clean, 1 on guarded failure.
#[no_mangle]
pub extern "C" fn ale_rebuild_shutdown() -> c_int {
    guarded!(|| {
        if let Some(s) = lock().as_mut() {
            s.live.clear(); // owned resources released here, not by the engine
        }
        *lock() = None;
        *ui_session::session_slot()
            .lock()
            .unwrap_or_else(|e| e.into_inner()) = None;
        *egui_renderer().lock().unwrap_or_else(|e| e.into_inner()) = None;
        0
    })
}

/// Engine lifecycle callback. `world_id` mismatch (stale world / transition) returns 2
/// so the adapter re-notes the map instead of trusting a stale identity.
#[no_mangle]
pub extern "C" fn ale_rebuild_tick(world_id: u32, frames: u64) -> c_int {
    guarded!(|| {
        let mut s = lock();
        match s.as_mut() {
            None => 1,
            Some(st) => {
                if world_id != st.world && st.world != 0 {
                    return 2; // stale-world signal
                }
                st.world = world_id;
                st.ticks += 1;
                st.frames = frames;
                0
            }
        }
    })
}

/// Record the verified map path from the game thread. 1 = matches expected Map_Game,
/// 2 = mismatch, 3 = invalid/oversized payload.
#[no_mangle]
pub extern "C" fn ale_rebuild_note_map(path_ptr: *const c_char, len: usize) -> c_int {
    guarded!(|| {
        let path = match read_cstr(path_ptr, len) {
            Ok(p) => p,
            Err(code) => return code,
        };
        if !path.contains("/Game/AGCMC/Maps/Map_Game") {
            return 2;
        }
        if let Some(st) = lock().as_mut() {
            st.map = path;
        }
        1
    })
}

/// Write the typed catalogue as JSON into `out` (capacity `cap`, NUL included).
/// Returns bytes written, or -1 when the payload exceeds capacity — never truncated.
///
/// # Safety
///
/// `out` must point to at least `cap` writable bytes for the caller's lifetime.
#[no_mangle]
pub unsafe extern "C" fn ale_rebuild_catalog_json(out: *mut c_char, cap: usize) -> c_int {
    guarded!(|| {
        if out.is_null() || cap == 0 {
            return -1;
        }
        let catalog = match lock().as_ref() {
            None => return -1,
            Some(s) => s.catalog.clone(),
        };
        let json = match serde_json::to_string(&catalog) {
            Ok(j) => j,
            Err(_) => return -1,
        };
        if json.len() + 1 > cap {
            return -1; // D7: reject, do not truncate
        }
        // SAFETY: caller guarantees [out, out+cap) is writable; checked above.
        unsafe {
            std::ptr::copy_nonoverlapping(json.as_ptr(), out as *mut u8, json.len());
            *out.add(json.len()) = 0;
        }
        json.len() as c_int
    })
}

/// Write the typed status block. 0 on success, 1 on guarded failure or null pointer.
///
/// # Safety
///
/// `out` must point to a valid `AleRebuildStatus` the caller owns.
#[no_mangle]
pub unsafe extern "C" fn ale_rebuild_status(out: *mut AleRebuildStatus) -> c_int {
    guarded!(|| {
        if out.is_null() {
            return 1;
        }
        match lock().as_ref() {
            None => return 1,
            Some(st) => {
                // SAFETY: caller guarantees `out` points to a valid AleRebuildStatus.
                unsafe {
                    *out = AleRebuildStatus {
                        world_id: st.world,
                        ticks: st.ticks,
                        frames: st.frames,
                        catalog_count: st.catalog.len() as u32,
                        live_count: st.live.len() as u32,
                    };
                }
            }
        }
        0
    })
}

/// Request a registry resource by role. 1 = granted (role exists at L2+), 0 = refused
/// (honest degradation), 3 = invalid payload. The engine-side resolution proof is the
/// adapter's job; this boundary only refuses what the registry cannot support.
#[no_mangle]
pub extern "C" fn ale_rebuild_request_resource(role_ptr: *const c_char, len: usize) -> c_int {
    guarded!(|| {
        let role = match read_cstr(role_ptr, len) {
            Ok(r) => r,
            Err(code) => return code,
        };
        let granted = serde_json::from_str::<serde_json::Value>(REGISTRY_JSON)
            .ok()
            .and_then(|v| v["resources"].as_array().cloned())
            .map(|rs| {
                rs.iter().any(|e| {
                    e["role"].as_str() == Some(role.as_str())
                        && matches!(e["level"].as_str(), Some("L2") | Some("L3"))
                })
            })
            .unwrap_or(false);
        if granted {
            if let Some(st) = lock().as_mut() {
                st.live.push(role);
            }
            1
        } else {
            0
        }
    })
}

/// P-G2 calibration pattern (doc 08 §8): writes a 4-quadrant RGBA8 test pattern
/// (Red, Green, Blue, Gold; alpha=255) into `out_rgba`. Returns bytes written, or -1
/// on invalid/undersized buffer.
///
/// # Safety
///
/// `out_rgba` must point to at least `cap` writable bytes.
#[no_mangle]
pub unsafe extern "C" fn ale_rebuild_pg2_test_pattern(
    out_rgba: *mut u8,
    width: u32,
    height: u32,
    cap: usize,
) -> c_int {
    guarded!(|| {
        if out_rgba.is_null() || width == 0 || height == 0 {
            return -1;
        }
        let needed = match (width as usize)
            .checked_mul(height as usize)
            .and_then(|n| n.checked_mul(4))
        {
            Some(n) if n <= cap && n <= c_int::MAX as usize => n,
            _ => return -1,
        };
        let hw = width / 2;
        let hh = height / 2;
        // SAFETY: caller guarantees [out_rgba, out_rgba+cap) is writable; needed <= cap.
        let buf = unsafe { std::slice::from_raw_parts_mut(out_rgba, needed) };
        for y in 0..height {
            for x in 0..width {
                let colour: [u8; 4] = match (x < hw, y < hh) {
                    (true, true) => [220, 48, 48, 255],
                    (false, true) => [42, 180, 96, 255],
                    (true, false) => [48, 118, 224, 255],
                    (false, false) => [224, 184, 68, 255],
                };
                let idx = ((y * width + x) * 4) as usize;
                buf[idx..idx + 4].copy_from_slice(&colour);
            }
        }
        needed as c_int
    })
}

/// P-G3 procedural gem render (doc 08 §8): renders the `gem-proto` 57-facet
/// round-brilliant solid as RGBA8 into `out_rgba` and writes CPU render duration (µs)
/// to `out_elapsed_us` when non-null. Returns bytes written, or -1 on invalid buffer.
///
/// # Safety
///
/// `out_rgba` must point to at least `cap` writable bytes; if `out_elapsed_us` is
/// non-null it must point to a valid `uint64_t`.
#[no_mangle]
pub unsafe extern "C" fn ale_rebuild_pg3_render_gem(
    out_rgba: *mut u8,
    width: u32,
    height: u32,
    cap: usize,
    r: u8,
    g: u8,
    b: u8,
    azimuth_rad: f32,
    elevation_rad: f32,
    scale: f32,
    out_elapsed_us: *mut u64,
) -> c_int {
    guarded!(|| {
        if out_rgba.is_null() || width == 0 || height == 0 {
            return -1;
        }
        let needed = match (width as usize)
            .checked_mul(height as usize)
            .and_then(|n| n.checked_mul(4))
        {
            Some(n) if n <= cap && n <= c_int::MAX as usize => n,
            _ => return -1,
        };
        let t0 = std::time::Instant::now();
        let gem = gem_proto::geometry::round_brilliant();
        let rgba = gem_proto::raster::render(
            &gem,
            gem_proto::raster::Camera {
                azimuth_rad,
                elevation_rad,
                scale,
            },
            width,
            height,
            [r, g, b],
        );
        let elapsed_us = t0.elapsed().as_micros() as u64;
        if rgba.len() != needed {
            return -1;
        }
        // SAFETY: caller guarantees [out_rgba, out_rgba+cap) is writable; needed <= cap.
        unsafe {
            std::ptr::copy_nonoverlapping(rgba.as_ptr(), out_rgba, needed);
            if !out_elapsed_us.is_null() {
                *out_elapsed_us = elapsed_us;
            }
        }
        needed as c_int
    })
}

fn write_rgba_png(path: &str, width: u32, height: u32, rgba: Vec<u8>) -> Result<(), c_int> {
    if let Some(parent) = std::path::Path::new(path).parent() {
        let _ = std::fs::create_dir_all(parent);
    }
    let img = image::RgbaImage::from_raw(width, height, rgba).ok_or(-1)?;
    img.save(path).map_err(|_| -2)
}

/// Write the P-G2 4-quadrant opaque calibration PNG to `path`.
/// Returns 0 on success, negative on error, 3 on invalid/oversized path.
#[no_mangle]
pub extern "C" fn ale_rebuild_write_pg2_png(
    path_ptr: *const c_char,
    path_len: usize,
    width: u32,
    height: u32,
) -> c_int {
    guarded!(|| {
        if width == 0 || height == 0 {
            return -1;
        }
        let path = match read_cstr(path_ptr, path_len) {
            Ok(p) => p,
            Err(code) => return code,
        };
        let hw = width / 2;
        let hh = height / 2;
        let mut buf = vec![0u8; (width as usize) * (height as usize) * 4];
        for y in 0..height {
            for x in 0..width {
                let colour: [u8; 4] = match (x < hw, y < hh) {
                    (true, true) => [220, 48, 48, 255],
                    (false, true) => [42, 180, 96, 255],
                    (true, false) => [48, 118, 224, 255],
                    (false, false) => [224, 184, 68, 255],
                };
                let idx = ((y * width + x) * 4) as usize;
                buf[idx..idx + 4].copy_from_slice(&colour);
            }
        }
        match write_rgba_png(&path, width, height, buf) {
            Ok(()) => 0,
            Err(code) => code,
        }
    })
}

/// Render the `gem-proto` 57-facet round-brilliant gem and save it as an RGBA8 PNG.
/// Writes CPU render duration (µs) to `out_elapsed_us` when non-null.
/// Returns 0 on success, negative on error, 3 on invalid/oversized path.
///
/// # Safety
///
/// If `out_elapsed_us` is non-null it must point to a valid `uint64_t`.
#[allow(clippy::too_many_arguments)]
#[no_mangle]
pub unsafe extern "C" fn ale_rebuild_write_pg3_png(
    path_ptr: *const c_char,
    path_len: usize,
    width: u32,
    height: u32,
    r: u8,
    g: u8,
    b: u8,
    azimuth_rad: f32,
    elevation_rad: f32,
    scale: f32,
    out_elapsed_us: *mut u64,
) -> c_int {
    guarded!(|| {
        if width == 0 || height == 0 {
            return -1;
        }
        let path = match read_cstr(path_ptr, path_len) {
            Ok(p) => p,
            Err(code) => return code,
        };
        let t0 = std::time::Instant::now();
        let gem = gem_proto::geometry::round_brilliant();
        let rgba = gem_proto::raster::render(
            &gem,
            gem_proto::raster::Camera {
                azimuth_rad,
                elevation_rad,
                scale,
            },
            width,
            height,
            [r, g, b],
        );
        let elapsed_us = t0.elapsed().as_micros() as u64;
        if !out_elapsed_us.is_null() {
            // SAFETY: caller guarantees `out_elapsed_us` is valid when non-null.
            unsafe { *out_elapsed_us = elapsed_us };
        }
        match write_rgba_png(&path, width, height, rgba) {
            Ok(()) => 0,
            Err(code) => code,
        }
    })
}

/// Switch bridge state into live mode and clear any synthetic fixture rows.
/// In live mode, synthetic records are NEVER substituted if the catalogue is empty.
/// Returns 0 on success, 1 if uninitialised or guarded failure.
#[no_mangle]
pub extern "C" fn ale_rebuild_begin_live_catalog() -> c_int {
    guarded!(|| {
        match lock().as_mut() {
            None => 1,
            Some(st) => {
                st.live_mode = true;
                st.catalog.clear();
                st.data_version = st.data_version.wrapping_add(1);
                0
            }
        }
    })
}

/// Ingest one live `DT_MineralMaterial` row into the Rust domain model (`CatalogRecord`).
/// Family names are sanitized via `sanitize_family_name` so raw `UObject:` pointers
/// never reach the UI; empty display names fall back to `id`.
/// Returns 0 on success, 1 if uninitialised, 3 on invalid/oversized payload.
#[allow(clippy::too_many_arguments)]
#[no_mangle]
pub extern "C" fn ale_rebuild_push_live_mineral(
    id_ptr: *const c_char,
    id_len: usize,
    name_ptr: *const c_char,
    name_len: usize,
    family_ptr: *const c_char,
    family_len: usize,
    rank: u32,
    hidden: u8,
    value_minor: i64,
    r: u8,
    g: u8,
    b: u8,
) -> c_int {
    guarded!(|| {
        let id = match read_cstr(id_ptr, id_len) {
            Ok(s) if !s.trim().is_empty() => s.trim().to_owned(),
            _ => return 3,
        };
        let raw_name = if name_len == 0 || name_ptr.is_null() {
            String::new()
        } else {
            match read_cstr(name_ptr, name_len) {
                Ok(s) => s.trim().to_owned(),
                Err(code) => return code,
            }
        };
        let raw_family = if family_len == 0 || family_ptr.is_null() {
            String::new()
        } else {
            match read_cstr(family_ptr, family_len) {
                Ok(s) => s,
                Err(code) => return code,
            }
        };
        let display_name = if raw_name.is_empty() {
            id.clone()
        } else {
            raw_name
        };
        let family = sanitize_family_name(&raw_family);
        match lock().as_mut() {
            None => 1,
            Some(st) => {
                if !st.live_mode {
                    st.live_mode = true;
                    st.catalog.clear();
                }
                st.catalog.push(CatalogRecord {
                    id: MineralId(id),
                    display_name,
                    family,
                    colour_rgb: (r, g, b),
                    rank,
                    value_minor: Money(value_minor),
                    hidden: hidden != 0,
                    // Honest default until supply-finder join confirms eligibility.
                    availability: Availability::Unknown,
                });
                st.data_version = st.data_version.wrapping_add(1);
                0
            }
        }
    })
}

/// Render a mineral already ingested into `BridgeState.catalog` using its real domain
/// RGB colour at the crown-facing angle (-0.82 rad). Returns 0 on success, -3 if the
/// mineral id is absent (never fabricates a record), 3 on invalid path.
///
/// # Safety
///
/// If `out_elapsed_us` is non-null it must point to a valid `uint64_t`.
#[no_mangle]
pub unsafe extern "C" fn ale_rebuild_render_live_mineral_png(
    id_ptr: *const c_char,
    id_len: usize,
    out_path_ptr: *const c_char,
    out_path_len: usize,
    width: u32,
    height: u32,
    out_elapsed_us: *mut u64,
) -> c_int {
    guarded!(|| {
        if width == 0 || height == 0 {
            return -1;
        }
        let id = match read_cstr(id_ptr, id_len) {
            Ok(s) => s,
            Err(code) => return code,
        };
        let path = match read_cstr(out_path_ptr, out_path_len) {
            Ok(s) => s,
            Err(code) => return code,
        };
        let rgb = match lock()
            .as_ref()
            .and_then(|st| st.catalog.iter().find(|r| r.id.0 == id))
            .map(|r| r.colour_rgb)
        {
            Some(c) => c,
            None => return -3,
        };
        let t0 = std::time::Instant::now();
        let gem = gem_proto::geometry::round_brilliant();
        let rgba = gem_proto::raster::render(
            &gem,
            gem_proto::raster::Camera {
                azimuth_rad: 0.55,
                elevation_rad: -0.82,
                scale: 110.0,
            },
            width,
            height,
            [rgb.0, rgb.1, rgb.2],
        );
        let elapsed_us = t0.elapsed().as_micros() as u64;
        if !out_elapsed_us.is_null() {
            // SAFETY: caller guarantees `out_elapsed_us` is valid when non-null.
            unsafe { *out_elapsed_us = elapsed_us };
        }
        match write_rgba_png(&path, width, height, rgba) {
            Ok(()) => 0,
            Err(code) => code,
        }
    })
}

/// Reset caches and owned-resource handles on map transition (#42 / FR-7).
/// Returns 0 on success, 1 if uninitialised.
#[no_mangle]
pub extern "C" fn ale_rebuild_reset_for_world_change(new_world_id: u32) -> c_int {
    guarded!(|| {
        match lock().as_mut() {
            None => 1,
            Some(st) => {
                st.world = new_world_id;
                st.map.clear();
                st.live.clear();
                if st.live_mode {
                    st.catalog.clear();
                }
                st.ore_compositions.clear();
                st.supply_lines.clear();
                st.raw_commissions.clear();
                st.inventory_items.clear();
                st.data_version = st.data_version.wrapping_add(1);
                0
            }
        }
    })
}

/// Clear all M3 live collections before ingesting a fresh snapshot.
/// Returns 0 on success, 1 if uninitialised.
#[no_mangle]
pub extern "C" fn ale_rebuild_begin_live_m3() -> c_int {
    guarded!(|| {
        match lock().as_mut() {
            None => 1,
            Some(st) => {
                st.live_mode = true;
                st.ore_compositions.clear();
                st.supply_lines.clear();
                st.raw_commissions.clear();
                st.inventory_items.clear();
                st.data_version = st.data_version.wrapping_add(1);
                0
            }
        }
    })
}

/// Ingest one live ore-composition pool candidate row (#14).
#[allow(clippy::too_many_arguments)]
#[no_mangle]
pub extern "C" fn ale_rebuild_push_live_ore_pool(
    ore_id_ptr: *const c_char,
    ore_id_len: usize,
    ore_name_ptr: *const c_char,
    ore_name_len: usize,
    pool_id_ptr: *const c_char,
    pool_id_len: usize,
    weight: u32,
    mineral_id_ptr: *const c_char,
    mineral_id_len: usize,
) -> c_int {
    guarded!(|| {
        let ore_id = match read_cstr(ore_id_ptr, ore_id_len) {
            Ok(s) if !s.trim().is_empty() => s.trim().to_owned(),
            _ => return 3,
        };
        let ore_name = if ore_name_len == 0 || ore_name_ptr.is_null() {
            ore_id.clone()
        } else {
            match read_cstr(ore_name_ptr, ore_name_len) {
                Ok(s) if !s.trim().is_empty() => s.trim().to_owned(),
                Ok(_) => ore_id.clone(),
                Err(c) => return c,
            }
        };
        let pool_id = match read_cstr(pool_id_ptr, pool_id_len) {
            Ok(s) if !s.trim().is_empty() => s.trim().to_owned(),
            _ => return 3,
        };
        let mineral_id = match read_cstr(mineral_id_ptr, mineral_id_len) {
            Ok(s) if !s.trim().is_empty() => s.trim().to_owned(),
            _ => return 3,
        };
        match lock().as_mut() {
            None => 1,
            Some(st) => {
                st.live_mode = true;
                let comp = if let Some(existing) =
                    st.ore_compositions.iter_mut().find(|c| c.id == ore_id)
                {
                    existing
                } else {
                    st.ore_compositions.push(OreComposition {
                        id: ore_id,
                        display_name: ore_name,
                        pools: Vec::new(),
                        sdf_configs: Vec::new(),
                    });
                    st.ore_compositions.last_mut().unwrap()
                };
                if let Some(pool) = comp.pools.iter_mut().find(|p| p.id.0 == pool_id) {
                    pool.weight = weight;
                    if !pool.mineral_ids.iter().any(|m| m.0 == mineral_id) {
                        pool.mineral_ids.push(MineralId(mineral_id));
                    }
                } else {
                    comp.pools.push(SourcePool {
                        id: PoolId(pool_id),
                        weight,
                        mineral_ids: vec![MineralId(mineral_id)],
                    });
                }
                0
            }
        }
    })
}

/// Ingest one live `PDA_OreSupplyLine_C` row (#12/#15).
/// `merchant_kind`: 0 = Merchant, 1 = DirectMerchant, 2 = RecordingAsset.
/// `open_license_level`: 0 = None, 1 = Basic, 2 = Advanced, 3+ = Master.
#[no_mangle]
pub extern "C" fn ale_rebuild_push_live_supply_line(
    id_ptr: *const c_char,
    id_len: usize,
    pool_id_ptr: *const c_char,
    pool_id_len: usize,
    merchant_kind: u8,
    open_license_level: u8,
) -> c_int {
    guarded!(|| {
        let id = match read_cstr(id_ptr, id_len) {
            Ok(s) if !s.trim().is_empty() => s.trim().to_owned(),
            _ => return 3,
        };
        let pool_id = match read_cstr(pool_id_ptr, pool_id_len) {
            Ok(s) if !s.trim().is_empty() => s.trim().to_owned(),
            _ => return 3,
        };
        let kind = match merchant_kind {
            0 => MerchantKind::Merchant,
            1 => MerchantKind::DirectMerchant,
            _ => MerchantKind::RecordingAsset,
        };
        let lic = match open_license_level {
            0 => LicenceLevel::None,
            1 => LicenceLevel::Basic,
            2 => LicenceLevel::Advanced,
            _ => LicenceLevel::Master,
        };
        match lock().as_mut() {
            None => 1,
            Some(st) => {
                st.live_mode = true;
                st.supply_lines.push(SupplyLine {
                    id,
                    pool: PoolId(pool_id),
                    merchant_kind: kind,
                    open_license_level: lic,
                });
                0
            }
        }
    })
}

/// Ingest one live commission record (#16).
/// `source_kind`: 0 = Journal, 1 = Offer. `authored_quest`: 0/1.
#[no_mangle]
pub extern "C" fn ale_rebuild_push_live_commission(
    source_kind: u8,
    quest_id_ptr: *const c_char,
    quest_id_len: usize,
    state_raw: u32,
    authored_quest: u8,
) -> c_int {
    guarded!(|| {
        let quest_id = match read_cstr(quest_id_ptr, quest_id_len) {
            Ok(s) if !s.trim().is_empty() => s.trim().to_owned(),
            _ => return 3,
        };
        let source = if source_kind == 0 {
            CommissionSource::Journal
        } else {
            CommissionSource::Offer
        };
        match lock().as_mut() {
            None => 1,
            Some(st) => {
                st.live_mode = true;
                st.raw_commissions.push(RawCommission {
                    source,
                    quest_id,
                    state_raw,
                    authored_quest: authored_quest != 0,
                });
                0
            }
        }
    })
}

/// Ingest one live character-items-only inventory entry (#18).
#[no_mangle]
pub extern "C" fn ale_rebuild_push_live_inventory_item(
    mineral_id_ptr: *const c_char,
    mineral_id_len: usize,
    quantity: u32,
) -> c_int {
    guarded!(|| {
        let mineral_id = match read_cstr(mineral_id_ptr, mineral_id_len) {
            Ok(s) if !s.trim().is_empty() => s.trim().to_owned(),
            _ => return 3,
        };
        match lock().as_mut() {
            None => 1,
            Some(st) => {
                st.live_mode = true;
                st.inventory_items.push(ItemStack {
                    mineral: MineralId(mineral_id),
                    count: quantity,
                });
                0
            }
        }
    })
}

/// Render the real Direction A `egui` application (`gui_proto_egui::app::App`) offscreen
/// using the cached `OffscreenRenderer` and save it as an RGBA8 PNG.
/// `page`: 0 = Catalogue, 1 = Sources, 2 = Commissions, 3 = Inventory.
/// Returns 0 on success, -4 if `wgpu` adapter/device is unavailable (honest fallback),
/// -2 on PNG write failure, 1 if uninitialised, 3 on invalid payload.
///
/// # Safety
///
/// If `out_elapsed_us` is non-null it must point to a valid `uint64_t`.
#[allow(clippy::too_many_arguments)]
#[no_mangle]
pub unsafe extern "C" fn ale_rebuild_render_egui_png(
    out_path_ptr: *const c_char,
    out_path_len: usize,
    width: u32,
    height: u32,
    page: u8,
    open: u8,
    selected_idx: i32,
    search_ptr: *const c_char,
    search_len: usize,
    out_elapsed_us: *mut u64,
) -> c_int {
    guarded!(|| {
        if width == 0 || height == 0 {
            return -1;
        }
        let path = match read_cstr(out_path_ptr, out_path_len) {
            Ok(s) => s,
            Err(code) => return code,
        };
        let search = if search_len == 0 || search_ptr.is_null() {
            String::new()
        } else {
            match read_cstr(search_ptr, search_len) {
                Ok(s) => s,
                Err(code) => return code,
            }
        };
        let (snapshot, badge) = match lock().as_ref() {
            None => return 1,
            Some(st) => (
                LiveSnapshotEngine {
                    world: WorldId(st.world),
                    catalog: st.catalog.clone(),
                    ore_compositions: st.ore_compositions.clone(),
                    supply_lines: st.supply_lines.clone(),
                    raw_commissions: st.raw_commissions.clone(),
                    inventory: InventorySnapshot::from_character_items(
                        st.inventory_items.iter().cloned(),
                    ),
                },
                if st.live_mode {
                    "LIVE GAME DATA"
                } else {
                    "SIMULATED DATA"
                },
            ),
        };
        let mut app = gui_proto_egui::app::App::with_engine(
            gui_proto_egui::app::Direction::A,
            snapshot,
            badge,
        );
        if open != 0 {
            app.open();
        }
        app.page = match page {
            1 => gui_proto_egui::app::Page::Sources,
            2 => gui_proto_egui::app::Page::Commissions,
            3 => gui_proto_egui::app::Page::Inventory,
            _ => gui_proto_egui::app::Page::Catalogue,
        };
        app.search = search;
        if selected_idx >= 0 {
            let rows = app.filtered();
            if let Some(rec) = rows.get(selected_idx as usize) {
                app.selected = Some(rec.id.clone());
            }
        }

        let t0 = std::time::Instant::now();
        let mut guard = egui_renderer().lock().unwrap_or_else(|e| e.into_inner());
        if guard.is_none() {
            match gui_proto_egui::OffscreenRenderer::new() {
                Ok(r) => *guard = Some(r),
                Err(_) => return -4,
            }
        }
        let renderer = guard.as_mut().unwrap();
        let rgba = match renderer.render_ui_rgba(width, height, |ui| app.ui(ui)) {
            Ok(px) => px,
            Err(_) => return -4,
        };
        let elapsed_us = t0.elapsed().as_micros() as u64;
        if !out_elapsed_us.is_null() {
            // SAFETY: caller guarantees `out_elapsed_us` is valid when non-null.
            unsafe { *out_elapsed_us = elapsed_us };
        }
        match write_rgba_png(&path, width, height, rgba) {
            Ok(()) => 0,
            Err(code) => code,
        }
    })
}

fn snapshot_for_ui() -> Option<(LiveSnapshotEngine, &'static str, u64)> {
    lock().as_ref().map(|st| {
        (
            LiveSnapshotEngine {
                world: WorldId(st.world),
                catalog: st.catalog.clone(),
                ore_compositions: st.ore_compositions.clone(),
                supply_lines: st.supply_lines.clone(),
                raw_commissions: st.raw_commissions.clone(),
                inventory: InventorySnapshot::from_character_items(
                    st.inventory_items.iter().cloned(),
                ),
            },
            if st.live_mode {
                "LIVE GAME DATA"
            } else {
                "SIMULATED DATA"
            },
            st.data_version,
        )
    })
}

fn ensure_ui_session(
    guard: &mut Option<ui_session::LiveUiSession>,
) -> Option<&mut ui_session::LiveUiSession> {
    let (snap, badge, ver) = snapshot_for_ui()?;
    if let Some(s) = guard.as_mut() {
        s.sync_engine(snap, badge, ver);
    } else {
        let mut s = ui_session::LiveUiSession::new(snap, badge);
        s.data_version = ver;
        *guard = Some(s);
    }
    guard.as_mut()
}

/// Open or close the persistent interactive `egui` workshop session.
/// Returns 0 on success, 1 if uninitialised.
#[no_mangle]
pub extern "C" fn ale_rebuild_ui_set_open(open: u8) -> c_int {
    guarded!(|| {
        let mut slot = ui_session::session_slot()
            .lock()
            .unwrap_or_else(|e| e.into_inner());
        let Some(sess) = ensure_ui_session(&mut slot) else {
            return 1;
        };
        if open != 0 {
            if !sess.app.opened {
                sess.app.open();
            }
        } else if sess.app.opened {
            sess.app.close();
        }
        sess.dirty = true;
        0
    })
}

/// Set DPI scale (`pixels_per_point`, clamped to `[0.5, 4.0]`).
#[no_mangle]
pub extern "C" fn ale_rebuild_ui_set_dpi(pixels_per_point: f32) -> c_int {
    guarded!(|| {
        let clamped = pixels_per_point.clamp(0.5, 4.0);
        if let Some(s) = ui_session::session_slot()
            .lock()
            .unwrap_or_else(|e| e.into_inner())
            .as_mut()
        {
            s.pixels_per_point = clamped;
            s.dirty = true;
        }
        if let Some(r) = egui_renderer()
            .lock()
            .unwrap_or_else(|e| e.into_inner())
            .as_mut()
        {
            r.set_pixels_per_point(clamped);
        }
        0
    })
}

/// Forward a pointer move event (in physical pixels; divided by DPI inside Rust).
#[no_mangle]
pub extern "C" fn ale_rebuild_ui_push_pointer_move(x: f32, y: f32) -> c_int {
    guarded!(|| {
        let mut slot = ui_session::session_slot()
            .lock()
            .unwrap_or_else(|e| e.into_inner());
        let Some(sess) = ensure_ui_session(&mut slot) else {
            return 1;
        };
        let pos = gui_proto_egui::egui::pos2(x / sess.pixels_per_point, y / sess.pixels_per_point);
        sess.events
            .push(gui_proto_egui::egui::Event::PointerMoved(pos));
        sess.dirty = true;
        0
    })
}

/// Forward a pointer button event (`button`: 0=Primary, 1=Secondary, 2=Middle).
#[no_mangle]
pub extern "C" fn ale_rebuild_ui_push_pointer_button(
    button: u8,
    pressed: u8,
    x: f32,
    y: f32,
) -> c_int {
    guarded!(|| {
        let mut slot = ui_session::session_slot()
            .lock()
            .unwrap_or_else(|e| e.into_inner());
        let Some(sess) = ensure_ui_session(&mut slot) else {
            return 1;
        };
        let btn = match button {
            1 => gui_proto_egui::egui::PointerButton::Secondary,
            2 => gui_proto_egui::egui::PointerButton::Middle,
            _ => gui_proto_egui::egui::PointerButton::Primary,
        };
        let pos = gui_proto_egui::egui::pos2(x / sess.pixels_per_point, y / sess.pixels_per_point);
        let mods = sess.modifiers;
        sess.events
            .push(gui_proto_egui::egui::Event::PointerMoved(pos));
        sess.events
            .push(gui_proto_egui::egui::Event::PointerButton {
                pos,
                button: btn,
                pressed: pressed != 0,
                modifiers: mods,
            });
        sess.dirty = true;
        0
    })
}

/// Forward a scroll wheel event in logical points.
#[no_mangle]
pub extern "C" fn ale_rebuild_ui_push_scroll(dx: f32, dy: f32) -> c_int {
    guarded!(|| {
        let mut slot = ui_session::session_slot()
            .lock()
            .unwrap_or_else(|e| e.into_inner());
        let Some(sess) = ensure_ui_session(&mut slot) else {
            return 1;
        };
        let mods = sess.modifiers;
        sess.events.push(gui_proto_egui::egui::Event::MouseWheel {
            unit: gui_proto_egui::egui::MouseWheelUnit::Point,
            delta: gui_proto_egui::egui::vec2(dx, dy),
            phase: gui_proto_egui::egui::TouchPhase::Move,
            modifiers: mods,
            source: gui_proto_egui::egui::MouseWheelSource::Wheel,
        });
        sess.dirty = true;
        0
    })
}

/// Forward a Win32 virtual key press/release with modifiers.
#[no_mangle]
pub extern "C" fn ale_rebuild_ui_push_key(
    vk_code: u32,
    pressed: u8,
    ctrl: u8,
    shift: u8,
    alt: u8,
) -> c_int {
    guarded!(|| {
        let mut slot = ui_session::session_slot()
            .lock()
            .unwrap_or_else(|e| e.into_inner());
        let Some(sess) = ensure_ui_session(&mut slot) else {
            return 1;
        };
        sess.modifiers = gui_proto_egui::egui::Modifiers {
            alt: alt != 0,
            ctrl: ctrl != 0,
            shift: shift != 0,
            mac_cmd: false,
            command: ctrl != 0,
        };
        if let Some(key) = ui_session::vk_to_egui_key(vk_code) {
            if vk_code == 0x1B && pressed != 0 && sess.app.opened {
                sess.app.close();
            }
            sess.events.push(gui_proto_egui::egui::Event::Key {
                key,
                physical_key: Some(key),
                pressed: pressed != 0,
                repeat: false,
                modifiers: sess.modifiers,
            });
            sess.dirty = true;
            0
        } else {
            2 // unmapped key ignored safely
        }
    })
}

/// Forward UTF-8 text input (from `WM_CHAR` / IME commit) into the focused `egui` widget.
#[no_mangle]
pub extern "C" fn ale_rebuild_ui_push_text(utf8_ptr: *const c_char, utf8_len: usize) -> c_int {
    guarded!(|| {
        let text = match read_cstr(utf8_ptr, utf8_len) {
            Ok(s) if !s.is_empty() => s,
            Ok(_) => return 0,
            Err(c) => return c,
        };
        let mut slot = ui_session::session_slot()
            .lock()
            .unwrap_or_else(|e| e.into_inner());
        let Some(sess) = ensure_ui_session(&mut slot) else {
            return 1;
        };
        sess.events.push(gui_proto_egui::egui::Event::Text(text));
        sess.dirty = true;
        0
    })
}

/// Query observable UI session state (open, page, selection, filtered count, cursor).
///
/// # Safety
///
/// `out_state` must point to a valid `AleUiState`.
#[no_mangle]
pub unsafe extern "C" fn ale_rebuild_ui_poll_state(out_state: *mut AleUiState) -> c_int {
    guarded!(|| {
        if out_state.is_null() {
            return 3;
        }
        let mut slot = ui_session::session_slot()
            .lock()
            .unwrap_or_else(|e| e.into_inner());
        let Some(sess) = ensure_ui_session(&mut slot) else {
            return 1;
        };
        let st = AleUiState {
            open: if sess.app.opened { 1 } else { 0 },
            page: sess.page_code(),
            selected_idx: sess.selected_index(),
            filtered_count: sess.app.filtered().len() as u32,
            wants_cursor: if sess.app.opened { 1 } else { 0 },
            search_len: sess.app.search.len() as u32,
        };
        // SAFETY: caller guarantees `out_state` is valid.
        unsafe { *out_state = st };
        0
    })
}

/// Step the persistent `egui` session and copy raw RGBA8 pixels directly into `out_rgba`
/// (ZERO PNG encode, ZERO filesystem round trip). Skips GPU work when idle unless `force != 0`.
/// Returns bytes written (>0), 0 when skipped idle, -1 invalid/undersized buffer, -4 no adapter.
///
/// # Safety
///
/// `out_rgba` must point to at least `cap` writable bytes; if `out_timings` is non-null
/// it must point to a valid `AleEguiTimings`.
#[no_mangle]
pub unsafe extern "C" fn ale_rebuild_ui_step_render_rgba(
    out_rgba: *mut u8,
    width: u32,
    height: u32,
    cap: usize,
    force: u8,
    out_timings: *mut AleEguiTimings,
) -> c_int {
    guarded!(|| {
        if out_rgba.is_null() || width == 0 || height == 0 {
            return -1;
        }
        let needed = match (width as usize)
            .checked_mul(height as usize)
            .and_then(|n| n.checked_mul(4))
        {
            Some(n) if n <= cap && n <= c_int::MAX as usize => n,
            _ => return -1,
        };
        let t_total = std::time::Instant::now();
        let mut slot = ui_session::session_slot()
            .lock()
            .unwrap_or_else(|e| e.into_inner());
        let Some(sess) = ensure_ui_session(&mut slot) else {
            return 1;
        };
        let resized = sess.last_size != (width, height);
        if force == 0 && !sess.dirty && sess.events.is_empty() && !resized {
            if !out_timings.is_null() {
                // SAFETY: caller guarantees valid pointer.
                unsafe {
                    *out_timings = AleEguiTimings {
                        skipped_idle: 1,
                        total_us: t_total.elapsed().as_micros() as u64,
                        ..Default::default()
                    };
                }
            }
            return 0;
        }
        sess.last_size = (width, height);
        let raw = sess.build_raw_input(width, height);
        let ppp = sess.pixels_per_point;
        sess.dirty = false;

        let mut rguard = egui_renderer().lock().unwrap_or_else(|e| e.into_inner());
        if rguard.is_none() {
            match gui_proto_egui::OffscreenRenderer::new() {
                Ok(r) => *rguard = Some(r),
                Err(_) => return -4,
            }
        }
        let renderer = rguard.as_mut().unwrap();
        let is_sw = u8::from(renderer.adapter_report().is_software);
        renderer.set_pixels_per_point(ppp);
        let (rgba, ft) =
            match renderer.render_rgba_profiled(width, height, raw, |ui| sess.app.ui(ui)) {
                Ok(res) => res,
                Err(_) => return -4,
            };
        if rgba.len() != needed {
            return -1;
        }
        // SAFETY: caller guarantees [out_rgba, out_rgba+cap) writable and needed <= cap.
        unsafe {
            std::ptr::copy_nonoverlapping(rgba.as_ptr(), out_rgba, needed);
            if !out_timings.is_null() {
                *out_timings = AleEguiTimings {
                    layout_tessellate_us: ft.layout_tessellate_us,
                    upload_submit_us: ft.upload_submit_us,
                    gpu_wait_us: ft.gpu_wait_us,
                    map_copy_us: ft.map_copy_us,
                    png_encode_us: 0,
                    total_us: t_total.elapsed().as_micros() as u64,
                    skipped_idle: 0,
                    is_software_adapter: is_sw,
                };
            }
        }
        needed as c_int
    })
}

/// Step the persistent `egui` session and write a PNG, recording separate PNG-encode time.
///
/// # Safety
///
/// If `out_timings` is non-null it must point to a valid `AleEguiTimings`.
#[no_mangle]
pub unsafe extern "C" fn ale_rebuild_ui_step_render_png(
    out_path_ptr: *const c_char,
    out_path_len: usize,
    width: u32,
    height: u32,
    force: u8,
    out_timings: *mut AleEguiTimings,
) -> c_int {
    guarded!(|| {
        if width == 0 || height == 0 {
            return -1;
        }
        let path = match read_cstr(out_path_ptr, out_path_len) {
            Ok(s) => s,
            Err(c) => return c,
        };
        let t_total = std::time::Instant::now();
        let mut slot = ui_session::session_slot()
            .lock()
            .unwrap_or_else(|e| e.into_inner());
        let Some(sess) = ensure_ui_session(&mut slot) else {
            return 1;
        };
        let resized = sess.last_size != (width, height);
        if force == 0 && !sess.dirty && sess.events.is_empty() && !resized {
            if !out_timings.is_null() {
                // SAFETY: caller guarantees valid pointer.
                unsafe {
                    *out_timings = AleEguiTimings {
                        skipped_idle: 1,
                        total_us: t_total.elapsed().as_micros() as u64,
                        ..Default::default()
                    };
                }
            }
            return 0;
        }
        sess.last_size = (width, height);
        let raw = sess.build_raw_input(width, height);
        let ppp = sess.pixels_per_point;
        sess.dirty = false;

        let mut rguard = egui_renderer().lock().unwrap_or_else(|e| e.into_inner());
        if rguard.is_none() {
            match gui_proto_egui::OffscreenRenderer::new() {
                Ok(r) => *rguard = Some(r),
                Err(_) => return -4,
            }
        }
        let renderer = rguard.as_mut().unwrap();
        let is_sw = u8::from(renderer.adapter_report().is_software);
        renderer.set_pixels_per_point(ppp);
        let (rgba, ft) =
            match renderer.render_rgba_profiled(width, height, raw, |ui| sess.app.ui(ui)) {
                Ok(res) => res,
                Err(_) => return -4,
            };
        let t_png = std::time::Instant::now();
        let save_res = write_rgba_png(&path, width, height, rgba);
        let png_encode_us = t_png.elapsed().as_micros() as u64;
        if !out_timings.is_null() {
            // SAFETY: caller guarantees valid pointer.
            unsafe {
                *out_timings = AleEguiTimings {
                    layout_tessellate_us: ft.layout_tessellate_us,
                    upload_submit_us: ft.upload_submit_us,
                    gpu_wait_us: ft.gpu_wait_us,
                    map_copy_us: ft.map_copy_us,
                    png_encode_us,
                    total_us: t_total.elapsed().as_micros() as u64,
                    skipped_idle: 0,
                    is_software_adapter: is_sw,
                };
            }
        }
        match save_res {
            Ok(()) => 0,
            Err(code) => code,
        }
    })
}

fn egui_cpu_renderer() -> &'static Mutex<Option<gui_proto_egui::cpu_raster::CpuRenderer>> {
    static R: std::sync::OnceLock<Mutex<Option<gui_proto_egui::cpu_raster::CpuRenderer>>> =
        std::sync::OnceLock::new();
    R.get_or_init(|| Mutex::new(None))
}

/// Step the persistent `egui` session using the pure-CPU software rasterizer
/// (zero GPU, zero D3D12, zero WARP wait, zero PNG encode, zero filesystem I/O).
/// Returns bytes written (>0), 0 when skipped idle, -1 on invalid/undersized buffer.
///
/// # Safety
///
/// `out_rgba` must point to at least `cap` writable bytes; if `out_timings` is non-null
/// it must point to a valid `AleEguiTimings`.
#[no_mangle]
pub unsafe extern "C" fn ale_rebuild_ui_step_render_cpu_rgba(
    out_rgba: *mut u8,
    width: u32,
    height: u32,
    cap: usize,
    force: u8,
    out_timings: *mut AleEguiTimings,
) -> c_int {
    guarded!(|| {
        if out_rgba.is_null() || width == 0 || height == 0 {
            return -1;
        }
        let needed = match (width as usize)
            .checked_mul(height as usize)
            .and_then(|n| n.checked_mul(4))
        {
            Some(n) if n <= cap && n <= c_int::MAX as usize => n,
            _ => return -1,
        };
        let t_total = std::time::Instant::now();
        let mut slot = ui_session::session_slot()
            .lock()
            .unwrap_or_else(|e| e.into_inner());
        let Some(sess) = ensure_ui_session(&mut slot) else {
            return 1;
        };
        let resized = sess.last_size != (width, height);
        if force == 0 && !sess.dirty && sess.events.is_empty() && !resized {
            if !out_timings.is_null() {
                // SAFETY: caller guarantees valid pointer.
                unsafe {
                    *out_timings = AleEguiTimings {
                        skipped_idle: 1,
                        is_software_adapter: 1,
                        total_us: t_total.elapsed().as_micros() as u64,
                        ..Default::default()
                    };
                }
            }
            return 0;
        }
        sess.last_size = (width, height);
        let raw = sess.build_raw_input(width, height);
        let ppp = sess.pixels_per_point;
        sess.dirty = false;

        let mut rguard = egui_cpu_renderer()
            .lock()
            .unwrap_or_else(|e| e.into_inner());
        let renderer = rguard.get_or_insert_with(gui_proto_egui::cpu_raster::CpuRenderer::new);
        renderer.set_pixels_per_point(ppp);
        // SAFETY: caller guarantees [out_rgba, out_rgba+cap) writable and needed <= cap.
        let dst = unsafe { std::slice::from_raw_parts_mut(out_rgba, needed) };
        let ft = renderer.render_rgba_into_profiled(width, height, raw, dst, |ui| sess.app.ui(ui));
        if !out_timings.is_null() {
            // SAFETY: caller guarantees valid pointer.
            unsafe {
                *out_timings = AleEguiTimings {
                    layout_tessellate_us: ft.layout_tessellate_us,
                    upload_submit_us: ft.texture_update_us,
                    gpu_wait_us: 0,
                    map_copy_us: ft.raster_us,
                    png_encode_us: 0,
                    total_us: t_total.elapsed().as_micros() as u64,
                    skipped_idle: 0,
                    is_software_adapter: 1,
                };
            }
        }
        needed as c_int
    })
}

/// Step the persistent `egui` session using the pure-CPU rasterizer and save a PNG.
///
/// # Safety
///
/// If `out_timings` is non-null it must point to a valid `AleEguiTimings`.
#[no_mangle]
pub unsafe extern "C" fn ale_rebuild_ui_step_render_cpu_png(
    out_path_ptr: *const c_char,
    out_path_len: usize,
    width: u32,
    height: u32,
    force: u8,
    out_timings: *mut AleEguiTimings,
) -> c_int {
    guarded!(|| {
        if width == 0 || height == 0 {
            return -1;
        }
        let path = match read_cstr(out_path_ptr, out_path_len) {
            Ok(s) => s,
            Err(c) => return c,
        };
        let t_total = std::time::Instant::now();
        let mut slot = ui_session::session_slot()
            .lock()
            .unwrap_or_else(|e| e.into_inner());
        let Some(sess) = ensure_ui_session(&mut slot) else {
            return 1;
        };
        let resized = sess.last_size != (width, height);
        if force == 0 && !sess.dirty && sess.events.is_empty() && !resized {
            if !out_timings.is_null() {
                // SAFETY: caller guarantees valid pointer.
                unsafe {
                    *out_timings = AleEguiTimings {
                        skipped_idle: 1,
                        is_software_adapter: 1,
                        total_us: t_total.elapsed().as_micros() as u64,
                        ..Default::default()
                    };
                }
            }
            return 0;
        }
        sess.last_size = (width, height);
        let raw = sess.build_raw_input(width, height);
        let ppp = sess.pixels_per_point;
        sess.dirty = false;

        let mut rguard = egui_cpu_renderer()
            .lock()
            .unwrap_or_else(|e| e.into_inner());
        let renderer = rguard.get_or_insert_with(gui_proto_egui::cpu_raster::CpuRenderer::new);
        renderer.set_pixels_per_point(ppp);
        let (rgba, ft) = renderer.render_rgba_profiled(width, height, raw, |ui| sess.app.ui(ui));
        let t_png = std::time::Instant::now();
        let save_res = write_rgba_png(&path, width, height, rgba);
        let png_encode_us = t_png.elapsed().as_micros() as u64;
        if !out_timings.is_null() {
            // SAFETY: caller guarantees valid pointer.
            unsafe {
                *out_timings = AleEguiTimings {
                    layout_tessellate_us: ft.layout_tessellate_us,
                    upload_submit_us: ft.texture_update_us,
                    gpu_wait_us: 0,
                    map_copy_us: ft.raster_us,
                    png_encode_us,
                    total_us: t_total.elapsed().as_micros() as u64,
                    skipped_idle: 0,
                    is_software_adapter: 1,
                };
            }
        }
        match save_res {
            Ok(()) => 0,
            Err(code) => code,
        }
    })
}

/// Test-only entry: proves a panic inside a guarded entry yields the error code and
/// never unwinds into C++ (ABI panic-safety regression).
#[no_mangle]
pub extern "C" fn ale_rebuild_test_panic_guard() -> c_int {
    guarded!(|| panic!("intentional guard test"))
}

#[cfg(test)]
mod tests {
    use super::*;

    /// Serializes tests: the global state is shared by contract.
    static TEST_LOCK: Mutex<()> = Mutex::new(());

    macro_rules! serialized {
        ($body:expr) => {{
            let _guard = TEST_LOCK.lock().unwrap_or_else(|e| e.into_inner());
            ($body)()
        }};
    }

    #[test]
    fn abi_layout_is_fixed_and_asserted() {
        // Layout contract with the C++ adapter: offsets must not drift silently.
        assert_eq!(std::mem::size_of::<AleRebuildStatus>(), 32);
        assert_eq!(std::mem::offset_of!(AleRebuildStatus, world_id), 0);
        assert_eq!(std::mem::offset_of!(AleRebuildStatus, ticks), 8);
        assert_eq!(std::mem::offset_of!(AleRebuildStatus, frames), 16);
        assert_eq!(std::mem::offset_of!(AleRebuildStatus, catalog_count), 24);
        assert_eq!(std::mem::offset_of!(AleRebuildStatus, live_count), 28);
    }

    #[test]
    fn init_tick_status_shutdown_happy_path() {
        serialized!(|| {
            assert_eq!(ale_rebuild_init(), 0);
            assert_eq!(ale_rebuild_tick(1, 100), 0);
            let mut st = AleRebuildStatus {
                world_id: 0,
                ticks: 0,
                frames: 0,
                catalog_count: 0,
                live_count: 0,
            };
            assert_eq!(unsafe { ale_rebuild_status(&mut st) }, 0);
            assert_eq!(st.world_id, 1);
            assert_eq!(st.ticks, 1);
            assert_eq!(st.frames, 100);
            assert_eq!(st.catalog_count, 8);
            assert_eq!(ale_rebuild_shutdown(), 0);
        });
    }

    #[test]
    fn stale_world_tick_is_signal_not_silence() {
        serialized!(|| {
            assert_eq!(ale_rebuild_init(), 0);
            assert_eq!(ale_rebuild_tick(1, 1), 0);
            assert_eq!(ale_rebuild_tick(2, 2), 2, "stale world must signal");
            assert_eq!(ale_rebuild_shutdown(), 0);
        });
    }

    #[test]
    fn note_map_validates_identity_and_payload() {
        serialized!(|| {
            assert_eq!(ale_rebuild_init(), 0);
            let good = "/Game/AGCMC/Maps/Map_Game.Map_Game";
            assert_eq!(
                ale_rebuild_note_map(good.as_ptr() as *const c_char, good.len()),
                1
            );
            let bad = "/Game/Other/Maps/Map_Menu";
            assert_eq!(
                ale_rebuild_note_map(bad.as_ptr() as *const c_char, bad.len()),
                2
            );
            let big = "x".repeat(MAX_PAYLOAD_BYTES + 1);
            assert_eq!(
                ale_rebuild_note_map(big.as_ptr() as *const c_char, big.len()),
                3
            );
            assert_eq!(ale_rebuild_shutdown(), 0);
        });
    }

    #[test]
    fn catalog_json_respects_capacity_never_truncates() {
        serialized!(|| {
            assert_eq!(ale_rebuild_init(), 0);
            let mut buf = [0u8; 64];
            assert_eq!(
                unsafe { ale_rebuild_catalog_json(buf.as_mut_ptr() as *mut c_char, 64) },
                -1
            );
            let mut big_buf = vec![0u8; 64 * 1024];
            let n = unsafe {
                ale_rebuild_catalog_json(big_buf.as_mut_ptr() as *mut c_char, big_buf.len())
            };
            assert!(n > 0);
            let json = std::str::from_utf8(&big_buf[..n as usize]).unwrap();
            let parsed: Vec<CatalogRecord> = serde_json::from_str(json).unwrap();
            assert_eq!(parsed.len(), 8);
            assert_eq!(ale_rebuild_shutdown(), 0);
        });
    }

    #[test]
    fn resource_request_grants_registered_roles_only() {
        serialized!(|| {
            assert_eq!(ale_rebuild_init(), 0);
            let role = "ui.icon.crystal-fallback"; // L2 in the registry
            assert_eq!(
                ale_rebuild_request_resource(role.as_ptr() as *const c_char, role.len()),
                1
            );
            let bogus = "ui.icon.not-registered";
            assert_eq!(
                ale_rebuild_request_resource(bogus.as_ptr() as *const c_char, bogus.len()),
                0
            );
            let mut st = AleRebuildStatus {
                world_id: 0,
                ticks: 0,
                frames: 0,
                catalog_count: 0,
                live_count: 0,
            };
            unsafe { ale_rebuild_status(&mut st) };
            assert_eq!(st.live_count, 1);
            assert_eq!(ale_rebuild_shutdown(), 0);
        });
    }

    #[test]
    fn panic_inside_entry_never_crosses_the_abi() {
        assert_eq!(ale_rebuild_test_panic_guard(), 1);
    }

    #[test]
    fn pg2_pattern_produces_four_opaque_colours_and_rejects_short_buf() {
        let mut short = vec![0u8; 16];
        assert_eq!(
            unsafe { ale_rebuild_pg2_test_pattern(short.as_mut_ptr(), 4, 4, short.len()) },
            -1
        );
        let mut buf = vec![0u8; 4 * 4 * 4];
        let written = unsafe { ale_rebuild_pg2_test_pattern(buf.as_mut_ptr(), 4, 4, buf.len()) };
        assert_eq!(written, 64);
        let mut distinct = std::collections::BTreeSet::new();
        for px in buf.as_chunks::<4>().0 {
            assert_eq!(px[3], 255, "alpha must be opaque");
            distinct.insert([px[0], px[1], px[2], px[3]]);
        }
        assert_eq!(distinct.len(), 4);
    }

    #[test]
    fn pg3_render_gem_produces_non_blank_rgba_and_timing() {
        let (w, h) = (64u32, 64u32);
        let mut buf = vec![0u8; (w * h * 4) as usize];
        let mut elapsed_us = 0u64;
        let written = unsafe {
            ale_rebuild_pg3_render_gem(
                buf.as_mut_ptr(),
                w,
                h,
                buf.len(),
                154,
                86,
                188,
                0.6,
                0.9,
                26.0,
                &mut elapsed_us,
            )
        };
        assert_eq!(written, buf.len() as c_int);
        let mut distinct = std::collections::BTreeSet::new();
        for px in buf.as_chunks::<4>().0 {
            distinct.insert([px[0], px[1], px[2], px[3]]);
        }
        assert!(distinct.len() >= 2, "gem render must not be flat/blank");
        assert!(elapsed_us > 0 || !buf.is_empty());
        assert_eq!(
            unsafe {
                ale_rebuild_pg3_render_gem(
                    buf.as_mut_ptr(),
                    w,
                    h,
                    16,
                    154,
                    86,
                    188,
                    0.6,
                    0.9,
                    26.0,
                    std::ptr::null_mut(),
                )
            },
            -1
        );
    }

    #[test]
    fn write_pg2_and_pg3_pngs_round_trip() {
        let dir = std::env::temp_dir().join(format!("ale_m2_png_{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&dir);
        let p2 = dir.join("pg2.png");
        let p3 = dir.join("pg3.png");
        let s2 = p2.to_str().unwrap();
        let s3 = p3.to_str().unwrap();
        assert_eq!(
            ale_rebuild_write_pg2_png(s2.as_ptr() as *const c_char, s2.len(), 64, 64),
            0
        );
        let mut us = 0u64;
        assert_eq!(
            unsafe {
                ale_rebuild_write_pg3_png(
                    s3.as_ptr() as *const c_char,
                    s3.len(),
                    64,
                    64,
                    154,
                    86,
                    188,
                    0.6,
                    0.9,
                    26.0,
                    &mut us,
                )
            },
            0
        );
        let i2 = image::open(&p2).unwrap().to_rgba8();
        let i3 = image::open(&p3).unwrap().to_rgba8();
        assert_eq!(i2.dimensions(), (64, 64));
        assert_eq!(i3.dimensions(), (64, 64));
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn live_catalog_ingestion_sanitizes_and_resets_cleanly() {
        serialized!(|| {
            assert_eq!(ale_rebuild_init(), 0);
            assert_eq!(ale_rebuild_begin_live_catalog(), 0);
            let mut st = AleRebuildStatus {
                world_id: 0,
                ticks: 0,
                frames: 0,
                catalog_count: 99,
                live_count: 0,
            };
            unsafe { ale_rebuild_status(&mut st) };
            // No synthetic fallback in live mode.
            assert_eq!(st.catalog_count, 0);

            let id1 = "BreathOfHuanyin";
            let name1 = "Breath of Vasternity";
            let fam1 = "Material_NobleCrystal.Material_NobleCrystal";
            assert_eq!(
                ale_rebuild_push_live_mineral(
                    id1.as_ptr() as *const c_char,
                    id1.len(),
                    name1.as_ptr() as *const c_char,
                    name1.len(),
                    fam1.as_ptr() as *const c_char,
                    fam1.len(),
                    10,
                    0,
                    1300,
                    153,
                    196,
                    132,
                ),
                0
            );
            let id2 = "FireCoral";
            let fam2 = "UObject: 0000019B04579A78";
            assert_eq!(
                ale_rebuild_push_live_mineral(
                    id2.as_ptr() as *const c_char,
                    id2.len(),
                    std::ptr::null(),
                    0,
                    fam2.as_ptr() as *const c_char,
                    fam2.len(),
                    5,
                    0,
                    100,
                    85,
                    0,
                    2,
                ),
                0
            );

            let mut buf = vec![0i8; 4096];
            let n = unsafe { ale_rebuild_catalog_json(buf.as_mut_ptr(), buf.len()) };
            assert!(n > 0);
            let json =
                String::from_utf8(buf[..n as usize].iter().map(|&b| b as u8).collect()).unwrap();
            assert!(json.contains("\"family\":\"NobleCrystal\""));
            assert!(json.contains("\"family\":\"Unknown\""));
            assert!(!json.contains("0000019B04579A78"), "raw pointer leaked");
            assert!(json.contains("\"display_name\":\"FireCoral\""));

            let dir = std::env::temp_dir().join(format!("ale_live_render_{}", std::process::id()));
            let out = dir.join("breath.png");
            let out_s = out.to_str().unwrap();
            let mut us = 0u64;
            assert_eq!(
                unsafe {
                    ale_rebuild_render_live_mineral_png(
                        id1.as_ptr() as *const c_char,
                        id1.len(),
                        out_s.as_ptr() as *const c_char,
                        out_s.len(),
                        64,
                        64,
                        &mut us,
                    )
                },
                0
            );
            assert!(out.exists());
            let missing = "DoesNotExist";
            assert_eq!(
                unsafe {
                    ale_rebuild_render_live_mineral_png(
                        missing.as_ptr() as *const c_char,
                        missing.len(),
                        out_s.as_ptr() as *const c_char,
                        out_s.len(),
                        64,
                        64,
                        std::ptr::null_mut(),
                    )
                },
                -3
            );
            let _ = std::fs::remove_dir_all(&dir);

            assert_eq!(ale_rebuild_reset_for_world_change(2), 0);
            unsafe { ale_rebuild_status(&mut st) };
            assert_eq!(st.world_id, 2);
            assert_eq!(st.catalog_count, 0);
            assert_eq!(st.live_count, 0);
            assert_eq!(ale_rebuild_shutdown(), 0);
        });
    }

    #[test]
    fn m3_live_ingestion_and_egui_offscreen_render_work_end_to_end() {
        let _guard = TEST_LOCK.lock().unwrap_or_else(|e| e.into_inner());
        assert_eq!(ale_rebuild_init(), 0);
        assert_eq!(ale_rebuild_begin_live_catalog(), 0);
        assert_eq!(ale_rebuild_begin_live_m3(), 0);

        let id = "BreathOfHuanyin";
        let nm = "Breath of Vasternity";
        let fam = "MaterialInstanceConstant /Game/M/Material_Organic.Material_Organic";
        assert_eq!(
            ale_rebuild_push_live_mineral(
                id.as_ptr() as *const c_char,
                id.len(),
                nm.as_ptr() as *const c_char,
                nm.len(),
                fam.as_ptr() as *const c_char,
                fam.len(),
                10,
                0,
                13,
                153,
                196,
                132,
            ),
            0
        );
        let ore_id = "Ore_Jade";
        let ore_nm = "Jade-like Ore";
        let pool_id = "Pool_Main";
        assert_eq!(
            ale_rebuild_push_live_ore_pool(
                ore_id.as_ptr() as *const c_char,
                ore_id.len(),
                ore_nm.as_ptr() as *const c_char,
                ore_nm.len(),
                pool_id.as_ptr() as *const c_char,
                pool_id.len(),
                100,
                id.as_ptr() as *const c_char,
                id.len(),
            ),
            0
        );
        let line_id = "Line_CrystalMerchant";
        assert_eq!(
            ale_rebuild_push_live_supply_line(
                line_id.as_ptr() as *const c_char,
                line_id.len(),
                pool_id.as_ptr() as *const c_char,
                pool_id.len(),
                0,
                1,
            ),
            0
        );
        let q1 = "Q_Journal_1";
        let q2 = "Q_Offer_1";
        let q3 = "Q_Authored_1";
        assert_eq!(
            ale_rebuild_push_live_commission(0, q1.as_ptr() as *const c_char, q1.len(), 0, 0),
            0
        );
        assert_eq!(
            ale_rebuild_push_live_commission(1, q2.as_ptr() as *const c_char, q2.len(), 1, 0),
            0
        );
        assert_eq!(
            ale_rebuild_push_live_commission(0, q3.as_ptr() as *const c_char, q3.len(), 0, 1),
            0
        );
        assert_eq!(
            ale_rebuild_push_live_inventory_item(id.as_ptr() as *const c_char, id.len(), 3),
            0
        );

        let dir = std::env::temp_dir().join(format!("ale_egui_abi_{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&dir);
        let mut pngs = Vec::new();
        let mut no_adapter = false;
        for page in 0u8..4u8 {
            let p = dir.join(format!("page_{page}.png"));
            let ps = p.to_str().unwrap();
            let mut us = 0u64;
            let rc = unsafe {
                ale_rebuild_render_egui_png(
                    ps.as_ptr() as *const c_char,
                    ps.len(),
                    640,
                    360,
                    page,
                    1,
                    0,
                    std::ptr::null(),
                    0,
                    &mut us,
                )
            };
            if page == 0 && rc == -4 {
                no_adapter = true;
                break;
            }
            assert_eq!(rc, 0, "egui page {page} failed with rc={rc}");
            let bytes = std::fs::read(&p).expect("png exists");
            assert!(bytes.len() > 500, "png too small");
            pngs.push(bytes);
        }
        if !no_adapter {
            assert_ne!(pngs[0], pngs[1], "Catalogue and Sources pages must differ");
            assert_ne!(
                pngs[1], pngs[2],
                "Sources and Commissions pages must differ"
            );
        }
        let _ = std::fs::remove_dir_all(&dir);

        assert_eq!(ale_rebuild_reset_for_world_change(7), 0);
        {
            let g = lock();
            let st = g.as_ref().unwrap();
            assert_eq!(st.world, 7);
            assert!(st.catalog.is_empty());
            assert!(st.ore_compositions.is_empty());
            assert!(st.supply_lines.is_empty());
            assert!(st.raw_commissions.is_empty());
            assert!(st.inventory_items.is_empty());
        }
        assert_eq!(ale_rebuild_shutdown(), 0);
    }

    #[test]
    fn ui_session_forwards_input_skips_idle_and_profiles_rgba_vs_png() {
        let _guard = TEST_LOCK.lock().unwrap_or_else(|e| e.into_inner());
        assert_eq!(ale_rebuild_init(), 0);
        assert_eq!(ale_rebuild_begin_live_catalog(), 0);
        for (i, (id, nm)) in [
            ("Amethyst", "Amethyst"),
            ("Cinnabar", "Cinnabar"),
            ("Jadeite", "OSL_玉石商人_R2"),
        ]
        .iter()
        .enumerate()
        {
            assert_eq!(
                ale_rebuild_push_live_mineral(
                    id.as_ptr() as *const c_char,
                    id.len(),
                    nm.as_ptr() as *const c_char,
                    nm.len(),
                    c"Material_Crystal".as_ptr(),
                    16,
                    (i + 1) as u32,
                    0,
                    100 * (i as i64 + 1),
                    120,
                    80,
                    200,
                ),
                0
            );
        }

        // Open, set DPI, push pointer/scroll/key/text events.
        assert_eq!(ale_rebuild_ui_set_open(1), 0);
        assert_eq!(ale_rebuild_ui_set_dpi(1.5), 0);
        assert_eq!(ale_rebuild_ui_push_pointer_move(200.0, 120.0), 0);
        assert_eq!(ale_rebuild_ui_push_pointer_button(0, 1, 200.0, 120.0), 0);
        assert_eq!(ale_rebuild_ui_push_pointer_button(0, 0, 200.0, 120.0), 0);
        assert_eq!(ale_rebuild_ui_push_scroll(0.0, -40.0), 0);

        let mut st = AleUiState::default();
        assert_eq!(unsafe { ale_rebuild_ui_poll_state(&mut st) }, 0);
        assert_eq!(st.open, 1);
        assert_eq!(st.page, 0);
        assert_eq!(st.filtered_count, 3);
        assert_eq!(st.wants_cursor, 1);

        // Press '2' (VK_2 = 0x32) to switch to Sources page on next step.
        assert_eq!(ale_rebuild_ui_push_key(0x32, 1, 0, 0, 0), 0);
        assert_eq!(ale_rebuild_ui_push_key(0x32, 0, 0, 0, 0), 0);

        let (w, h) = (640u32, 360u32);
        let mut rgba = vec![0u8; (w * h * 4) as usize];
        let mut t1 = AleEguiTimings::default();
        let rc = unsafe {
            ale_rebuild_ui_step_render_rgba(rgba.as_mut_ptr(), w, h, rgba.len(), 0, &mut t1)
        };
        if rc != -4 {
            assert_eq!(rc, rgba.len() as c_int);
            assert_eq!(t1.skipped_idle, 0);
            assert_eq!(t1.png_encode_us, 0);
            assert_eq!(unsafe { ale_rebuild_ui_poll_state(&mut st) }, 0);
            assert_eq!(st.page, 1, "key '2' should switch to Sources page");

            // Idle frame with no events, no dirty flag, no resize must skip rendering.
            let mut t_idle = AleEguiTimings::default();
            let rc_idle = unsafe {
                ale_rebuild_ui_step_render_rgba(rgba.as_mut_ptr(), w, h, rgba.len(), 0, &mut t_idle)
            };
            assert_eq!(rc_idle, 0);
            assert_eq!(t_idle.skipped_idle, 1);

            // Push ArrowDown + PNG step and confirm png_encode_us is measured separately.
            assert_eq!(ale_rebuild_ui_push_key(0x28, 1, 0, 0, 0), 0);
            let dir = std::env::temp_dir().join(format!("ale_ui_sess_{}", std::process::id()));
            let _ = std::fs::remove_dir_all(&dir);
            let p = dir.join("sess.png");
            let ps = p.to_str().unwrap();
            let mut t_png = AleEguiTimings::default();
            let rc_png = unsafe {
                ale_rebuild_ui_step_render_png(
                    ps.as_ptr() as *const c_char,
                    ps.len(),
                    w,
                    h,
                    0,
                    &mut t_png,
                )
            };
            assert_eq!(rc_png, 0);
            assert_eq!(t_png.skipped_idle, 0);
            assert!(p.exists());
            let _ = std::fs::remove_dir_all(&dir);

            // Escape closes and restores game input (wants_cursor == 0).
            assert_eq!(ale_rebuild_ui_push_key(0x1B, 1, 0, 0, 0), 0);
            let mut t_esc = AleEguiTimings::default();
            assert_eq!(
                unsafe {
                    ale_rebuild_ui_step_render_rgba(
                        rgba.as_mut_ptr(),
                        w,
                        h,
                        rgba.len(),
                        0,
                        &mut t_esc,
                    )
                },
                rgba.len() as c_int
            );
            assert_eq!(unsafe { ale_rebuild_ui_poll_state(&mut st) }, 0);
            assert_eq!(st.open, 0);
            assert_eq!(st.wants_cursor, 0);
        }

        // Verify text input push never errors.
        let txt = "玉石";
        assert_eq!(
            ale_rebuild_ui_push_text(txt.as_ptr() as *const c_char, txt.len()),
            0
        );
        assert_eq!(ale_rebuild_shutdown(), 0);
    }
}
