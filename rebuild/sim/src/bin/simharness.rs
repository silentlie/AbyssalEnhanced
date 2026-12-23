//! Deterministic simulation harness (doc 07): machine-readable verdicts, fail-fast exit.
//! Every scenario is offline, seeded-free and repeatable; exit code 2 on any FAIL.

use rebuild_core::{EngineAdapter, ResourceHandle, WorldId};
use rebuild_sim::SimEngine;

fn verdict(id: &str, pass: bool, detail: &str) -> bool {
    println!(
        "SIM-VERDICT {id} {} {detail}",
        if pass { "PASS" } else { "FAIL" }
    );
    pass
}

fn main() {
    let mut all = true;

    // S1: 10k open/close/select cycles with transitions — bounded accounting.
    {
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
        sim.tick(120, 30);
        let bounded = sim.live_count() == 0
            && sim.pending_count() == 0
            && sim.accounting.total_alloc == sim.accounting.total_free
            && sim.accounting.peak_live <= 16;
        all &= verdict(
            "S1-bounded-10k",
            bounded,
            &format!(
                "live={} pending={} alloc={} free={} peak={}",
                sim.live_count(),
                sim.pending_count(),
                sim.accounting.total_alloc,
                sim.accounting.total_free,
                sim.accounting.peak_live
            ),
        );
    }

    // S2: delayed GC — released resources stay observable until the deadline.
    {
        let mut sim = SimEngine::new();
        let h = sim.open_session();
        sim.close_session(&h);
        let mid = sim.live_count() == 1 && sim.pending_count() == 1;
        sim.tick(40, 30); // > 500 ms
        all &= verdict(
            "S2-delayed-gc",
            mid && sim.live_count() == 0,
            &format!("mid_live={}", sim.live_count()),
        );
    }

    // S3: stale-world handles refused after transition.
    {
        let mut sim = SimEngine::new();
        let h = sim.open_session();
        sim.switch_world(WorldId(9));
        all &= verdict("S3-stale-world", !sim.request_resource(&h), "refused=true");
    }

    // S4: capability failure degrades honestly (no fabrication, no panic).
    {
        let mut sim = SimEngine::new();
        sim.set_missing_capability("resource_io");
        all &= verdict(
            "S4-capability-failure",
            !sim.request_resource(&ResourceHandle("font".into())),
            "refused=true",
        );
    }

    // S5: invalid handles refused and counted.
    {
        let mut sim = SimEngine::new();
        let bad = sim.request_resource(&ResourceHandle(String::new()));
        all &= verdict("S5-invalid-handle", !bad, "refused=true");
    }

    // S6: double release recorded, never silent.
    {
        let mut sim = SimEngine::new();
        let h = sim.open_session();
        sim.close_session(&h);
        sim.close_session(&h);
        all &= verdict(
            "S6-double-release",
            sim.accounting.invalid_requests == 1,
            &format!("invalid={}", sim.accounting.invalid_requests),
        );
    }

    // S7: determinism — identical runs produce identical accounting.
    {
        fn run_once() -> u64 {
            let mut sim = SimEngine::new();
            for i in 0..300u64 {
                let h = sim.open_session();
                sim.select((i % 8) as usize);
                sim.close_session(&h);
                sim.tick(2, 60);
            }
            sim.accounting.total_free
        }
        all &= verdict("S7-determinism", run_once() == run_once(), "two-runs-equal");
    }

    if !all {
        std::process::exit(2);
    }
}
