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

use rebuild_core::{fixtures, CatalogRecord, MAX_PAYLOAD_BYTES};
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

#[derive(Clone)]
struct BridgeState {
    world: u32,
    map: String,
    ticks: u64,
    frames: u64,
    catalog: Vec<CatalogRecord>,
    /// Owned-resource accounting: handles granted to the engine side.
    live: Vec<String>,
}

fn state() -> &'static Mutex<Option<BridgeState>> {
    static STATE: OnceLock<Mutex<Option<BridgeState>>> = OnceLock::new();
    STATE.get_or_init(|| Mutex::new(None))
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
            catalog: fixtures::representative_catalogue(),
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
}
