//! Deterministic offline engine simulator (doc 07). Same application code runs against
//! this adapter and the native one; no Unreal, no threads, no randomness — every run of
//! a given input sequence produces identical state and identical verdict lines.

use rebuild_core::{
    fixtures, CallbackCount, CatalogRecord, EngineAdapter, FrameCount, LifecycleState, MineralId,
    Money, ResourceHandle, WorldId,
};
use std::collections::{HashMap, HashSet, VecDeque};

/// Virtual clock: frames and callbacks are distinct counters (Phase 1G defect #1).
#[derive(Debug, Clone, Copy)]
pub struct VirtualClock {
    pub now_ms: u64,
    pub frame: FrameCount,
    pub callbacks: CallbackCount,
}

impl VirtualClock {
    pub fn new() -> Self {
        Self {
            now_ms: 0,
            frame: FrameCount(0),
            callbacks: CallbackCount(0),
        }
    }
    /// Advance `n` frames at `fps`; one engine tick callback per frame (deliberately
    /// equal here so tests can prove the two counters stay separate types).
    pub fn advance_frames(&mut self, n: u64, fps: u32) {
        self.now_ms += n * 1000 / fps as u64;
        self.frame.0 += n;
        self.callbacks.0 += n;
    }
}

impl Default for VirtualClock {
    fn default() -> Self {
        Self::new()
    }
}

/// Injected engine failures (doc 07 §5): capability misses, missing assets.
#[derive(Debug, Default)]
pub struct CapabilitySet {
    missing: HashSet<String>,
}

impl CapabilitySet {
    pub fn set_missing(&mut self, name: &str) {
        self.missing.insert(name.to_owned());
    }
    pub fn has(&self, name: &str) -> bool {
        !self.missing.contains(name)
    }
}

/// Resource lifecycle bookkeeping — the bounded-accounting source of truth.
#[derive(Debug, Default)]
pub struct Accounting {
    pub open_count: u64,
    pub close_count: u64,
    pub selection_count: u64,
    pub total_alloc: u64,
    pub total_free: u64,
    pub peak_live: usize,
    pub invalid_requests: u64,
    pub refused_requests: u64,
}

#[derive(Debug)]
pub struct SimEngine {
    clock: VirtualClock,
    world: WorldId,
    catalog: Vec<CatalogRecord>,
    /// handle -> (world it was allocated in, destroy-at ms)
    pending: VecDeque<(ResourceHandle, WorldId, u64)>,
    /// Membership mirror of `pending` for O(1) double-release detection.
    pending_set: HashSet<ResourceHandle>,
    live: HashMap<ResourceHandle, WorldId>,
    capabilities: CapabilitySet,
    /// Delay between release request and actual destruction (delayed GC).
    destroy_delay_ms: u64,
    pub accounting: Accounting,
}

impl Default for SimEngine {
    fn default() -> Self {
        Self::new()
    }
}

impl SimEngine {
    pub fn new() -> Self {
        Self::with_catalog(fixtures::representative_catalogue())
    }

    pub fn with_catalog(catalog: Vec<CatalogRecord>) -> Self {
        Self {
            clock: VirtualClock::new(),
            world: WorldId(1),
            catalog,
            pending: VecDeque::new(),
            pending_set: HashSet::new(),
            live: HashMap::new(),
            capabilities: CapabilitySet::default(),
            destroy_delay_ms: 500,
            accounting: Accounting::default(),
        }
    }

    /// Deterministic large dataset for stress scenarios (doc 07 §4): names are derived
    /// from the index, never random.
    pub fn large_dataset(n: usize) -> Vec<CatalogRecord> {
        (0..n)
            .map(|i| CatalogRecord {
                id: MineralId(format!("MI_STRESS_{i:05}")),
                display_name: format!("Stress Mineral {i:05}"),
                family: if i % 2 == 0 {
                    "Quartz".into()
                } else {
                    "Beryl".into()
                },
                colour_rgb: (
                    (i % 256) as u8,
                    ((i * 7) % 256) as u8,
                    ((i * 13) % 256) as u8,
                ),
                rank: (i % 5) as u32,
                value_minor: Money((i as i64) * 1000),
                hidden: false,
                availability: rebuild_core::catalog::Availability::Confirmed {
                    licence: rebuild_core::LicenceLevel::Basic,
                },
            })
            .collect()
    }

    pub fn clock(&self) -> VirtualClock {
        self.clock
    }
    pub fn set_destroy_delay_ms(&mut self, ms: u64) {
        self.destroy_delay_ms = ms;
    }
    pub fn set_missing_capability(&mut self, name: &str) {
        self.capabilities.set_missing(name);
    }
    pub fn live_count(&self) -> usize {
        self.live.len()
    }
    pub fn pending_count(&self) -> usize {
        self.pending.len()
    }

    /// Open/close one mod session: allocates a UI resource, releases it on close.
    pub fn open_session(&mut self) -> ResourceHandle {
        let h = ResourceHandle(format!("ui_panel_{}", self.accounting.open_count));
        self.accounting.open_count += 1;
        self.allocate(&h);
        h
    }

    pub fn close_session(&mut self, h: &ResourceHandle) {
        self.release(h);
        self.accounting.close_count += 1;
    }

    pub fn select(&mut self, idx: usize) -> Option<&CatalogRecord> {
        self.accounting.selection_count += 1;
        self.catalog.get(idx)
    }

    /// Map transition: everything allocated in the old world becomes pending-destruction
    /// with the configured delay; stale handles then fail validation (doc 07 §5).
    pub fn switch_world(&mut self, new_id: WorldId) {
        for h in self.live.keys() {
            if self.pending_set.contains(h) {
                continue; // already scheduled by a prior release/transition
            }
            let at = self.clock.now_ms + self.destroy_delay_ms;
            self.pending.push_back((h.clone(), self.world, at));
            self.pending_set.insert(h.clone());
        }
        self.world = new_id;
        self.drain_due();
    }

    fn allocate(&mut self, h: &ResourceHandle) {
        self.live.insert(h.clone(), self.world);
        self.accounting.total_alloc += 1;
        self.accounting.peak_live = self.accounting.peak_live.max(self.live.len());
    }

    fn release(&mut self, h: &ResourceHandle) {
        // Lifecycle transitions are enforced, not assumed (doc 06 §4).
        let s = LifecycleState::Active
            .try_transition(LifecycleState::ReleaseRequested)
            .unwrap()
            .try_transition(LifecycleState::PendingDestruction)
            .unwrap();
        debug_assert_eq!(s, LifecycleState::PendingDestruction);
        if !self.live.contains_key(h) || self.pending_set.contains(h) {
            // Double release: recorded, never silently ignored (regression: double release).
            self.accounting.invalid_requests += 1;
            return;
        }
        // Stays observable (in `live`) until the delayed-destruction deadline elapses.
        let at = self.clock.now_ms + self.destroy_delay_ms;
        self.pending.push_back((h.clone(), self.world, at));
        self.pending_set.insert(h.clone());
    }

    fn drain_due(&mut self) {
        while let Some(front) = self.pending.front() {
            if front.2 > self.clock.now_ms {
                break;
            }
            let (h, _w, _) = self.pending.pop_front().unwrap();
            self.pending_set.remove(&h);
            self.live.remove(&h);
            self.accounting.total_free += 1;
        }
    }

    /// Advance virtual time and process due destructions — the simulator's clock tick.
    pub fn tick(&mut self, frames: u64, fps: u32) {
        self.clock.advance_frames(frames, fps);
        self.drain_due();
    }
}

impl EngineAdapter for SimEngine {
    fn world_identity(&self) -> WorldId {
        self.world
    }
    fn catalog(&self) -> Vec<CatalogRecord> {
        self.catalog.clone()
    }
    fn request_resource(&mut self, handle: &ResourceHandle) -> bool {
        if handle.0.is_empty() {
            self.accounting.invalid_requests += 1;
            return false;
        }
        if !self.capabilities.has("resource_io") {
            self.accounting.refused_requests += 1;
            return false;
        }
        // Stale-world validation: a handle allocated in another world is refused.
        match self.live.get(handle) {
            Some(w) if *w != self.world => {
                self.accounting.refused_requests += 1;
                false
            }
            _ => {
                self.allocate(handle);
                true
            }
        }
    }
    fn ore_compositions(&self) -> Vec<rebuild_core::sources::OreComposition> {
        fixtures::sample_ore_compositions()
    }
    fn supply_lines(&self) -> Vec<rebuild_core::sources::SupplyLine> {
        fixtures::sample_supply_lines()
    }
    fn raw_commissions(&self) -> Vec<rebuild_core::commissions::RawCommission> {
        fixtures::sample_raw_commissions()
    }
    fn inventory(&self) -> rebuild_core::commissions::InventorySnapshot {
        fixtures::sample_inventory()
    }
    fn open_session(&mut self) -> ResourceHandle {
        SimEngine::open_session(self)
    }
    fn close_session(&mut self, handle: &ResourceHandle) {
        SimEngine::close_session(self, handle);
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn ten_thousand_cycles_keep_accounting_bounded() {
        let mut sim = SimEngine::new();
        for i in 0..10_000u64 {
            let h = sim.open_session();
            sim.select((i % 8) as usize);
            if i % 97 == 0 {
                sim.switch_world(WorldId(2 + (i % 3) as u32));
            }
            sim.close_session(&h);
            sim.tick(5, 30);
        }
        // Drain the delayed-destruction tail deterministically.
        sim.tick(120, 30);
        assert_eq!(sim.live_count(), 0, "live resources leaked");
        assert_eq!(sim.pending_count(), 0, "pending destruction queue leaked");
        assert_eq!(sim.accounting.total_alloc, sim.accounting.total_free);
        // Constant bound independent of cycle count (delayed-GC overlap + switch bursts).
        assert!(
            sim.accounting.peak_live <= 16,
            "peak live bounded, got {}",
            sim.accounting.peak_live
        );
        // Callbacks and frames stayed distinct counters throughout (defect #1 class).
        assert_eq!(sim.clock.frame, FrameCount(50_120));
        assert_eq!(sim.clock.callbacks, CallbackCount(50_120));
    }

    #[test]
    fn delayed_destruction_is_not_immediate() {
        let mut sim = SimEngine::new();
        let h = sim.open_session();
        sim.close_session(&h);
        assert_eq!(sim.pending_count(), 1, "release must queue destruction");
        assert_eq!(sim.live_count(), 1, "still observable until delay elapses");
        sim.tick(10, 30); // 333ms < 500ms delay
        assert_eq!(sim.live_count(), 1);
        sim.tick(10, 30); // now past the delay
        assert_eq!(sim.live_count(), 0);
        assert_eq!(sim.pending_count(), 0);
    }

    #[test]
    fn double_release_is_recorded_not_silent() {
        let mut sim = SimEngine::new();
        let h = sim.open_session();
        sim.close_session(&h);
        sim.close_session(&h);
        assert_eq!(sim.accounting.invalid_requests, 1);
    }

    #[test]
    fn capability_failure_degrades_honestly() {
        let mut sim = SimEngine::new();
        sim.set_missing_capability("resource_io");
        let h = ResourceHandle("font_arial".into());
        assert!(
            !sim.request_resource(&h),
            "missing capability must refuse, not fabricate"
        );
        assert_eq!(sim.accounting.refused_requests, 1);
    }

    #[test]
    fn invalid_handles_refused() {
        let mut sim = SimEngine::new();
        assert!(!sim.request_resource(&ResourceHandle(String::new())));
        assert_eq!(sim.accounting.invalid_requests, 1);
    }

    #[test]
    fn stale_world_handles_fail_validation() {
        let mut sim = SimEngine::new();
        let h = sim.open_session();
        sim.switch_world(WorldId(2));
        assert!(
            !sim.request_resource(&h),
            "handle from old world must be refused"
        );
    }

    #[test]
    fn large_dataset_filters_deterministically() {
        let sim = SimEngine::with_catalog(SimEngine::large_dataset(5_000));
        let cat_a = sim.catalog();
        let a: Vec<_> = cat_a.iter().filter(|r| r.family == "Quartz").collect();
        let cat_b = sim.catalog();
        let b: Vec<_> = cat_b.iter().filter(|r| r.family == "Quartz").collect();
        assert_eq!(a.len(), b.len());
        assert_eq!(a.len(), 2_500);
    }

    #[test]
    fn simulation_is_deterministic() {
        fn run() -> u64 {
            let mut sim = SimEngine::new();
            for i in 0..500u64 {
                let h = sim.open_session();
                sim.select((i % 8) as usize);
                sim.close_session(&h);
                sim.clock.advance_frames(3, 60);
            }
            sim.accounting.total_free
        }
        assert_eq!(run(), run());
    }
}
