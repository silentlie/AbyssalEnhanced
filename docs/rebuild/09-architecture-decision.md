# 09 — Architecture decision (Phase 1H)

Status: DECISION RECORD. Every ruling cites a primary source: an in-repo doc/commit/run,
or an external claim marked UNVERIFIED where it rests on recorded evidence rather than
new execution. Rulings are falsifiable: each carries the evidence that would overturn it.
This document does not merge anything; PR #52 stays draft until explicit approval.

Inputs: 03-rust-interop-feasibility, 04-gui-framework-evaluation, 08-gemstone-rendering,
06-verification-strategy, 07-offline-simulation, 02-game-resource-inventory, plus two
executed prototypes: `rebuild/gui-proto-egui` (commit `7d4a66b`, offscreen egui harness
green on host) and `rebuild/gem-proto` (commit `470a494`, P-G1 procedural round-brilliant
green: watertight 57-facet solid, sub-millisecond CPU raster, A/B delta above the 2%
floor). Phase 1G run 51331124327 artifacts are still pending; rulings below do not depend
on them and are not revised by their absence.

---

## 1. Rulings

### R1 — Rust↔UE4SS integration: Architecture A (doc 03)

Rust staticlib core + minimal handwritten C++ cppmod adapter; boundary hardened with
cbindgen-generated headers. Deciding evidence: it is the only candidate whose exact
boundary shape is production-proven inside UE4SS 4.0.0 itself (`patternsleuth_bind` Rust
staticlib via Corrosion, called from `UnrealInitializer.cpp:581/622`) and whose full
delivery chain was proven on this game build (Phase 1E PoC chain, MSVC 14.51 + cargo
1.100.1). C fails SEI/RO/MI; D fails in-world visual quality; B rests on an archived
upstream (google/autocxx); E passes the gates but forfeits the Rust-first priority and is
kept as fallback only.

Overturn evidence: a runtime failure of the A boundary under the mandatory gates (§13 of
the directive) that E does not share, or discovery that EngineTick-family callbacks are
unavailable on this Shipping build in a way that blocks A's tick-driven lifecycle.

### R2 — GUI framework: egui track as primary; Slint track NOT executed; UMG fallback contingent

Track 1 (egui 0.38 + egui-wgpu 0.38 + wgpu 30, offscreen blit harness) is executed and
green on host (commit `7d4a66b`): styled catalogue UI rendered headless to PNG, non-blank
check green, vision-verified glyphs/layout/colours. Findings recorded: egui 0.38 default
font set renders tofu headless (explicit `FontDefinitions` fixes it); readback needs
BGRA→RGBA swap for `Bgra8UnormSrgb`; `forget_lifetime()` is the documented hand-off pattern.

Track 2 (Slint software renderer) is **not executed**. Rationale (ponytail): track 1
already proves the blit-into-render-target path that doc 04's two-track plan existed to
validate; Slint adds dependency weight and triple-license attribution obligations (doc 04)
for evidence that would not change any ruling below unless it revealed an egui-specific
failure. Recorded as unresolved with a re-evaluation trigger, not as a rejection.

UMG fallback: contingent only on a §10 ruling that native in-game visual quality demands
it AFTER the P-G3 WARP frame-cost gate (doc 04 §WARP, doc 08 P-G3). Until then the Rust-owned
UI is primary; doc 04's strongest UMG argument (asset-reuse runtime readback) remains
UNVERIFIED and does not by itself flip R2.

Overturn evidence: P-G3 measures egui panel-resolution frames over budget under WARP
(doc 04: wgpu-on-WARP works but pixel-proportional-slow), or the §10 visual-quality gate
is ruled mandatory-native by explicit user direction.

### R3 — Gemstone presentation: avoid SceneCapture2D (doc 08); procedural geometry primary

Doc 08's recommendation stands and is now partially proven: procedural round-brilliant
geometry (P-G1 green — watertight, non-degenerate, 57 facets; A/B tint delta 37.0%/7.9%
above the 2% silhouette floor; CPU raster 0.36–0.45 ms/frame single-threaded at 256×256 /
640×480). Pixels go Rust-side → blit via `UpdateTextureRegions` into a mod-owned
`UTextureRenderTarget2D`; static mineral-tinted icon path stands as fallback until the
live path passes the same acceptance gate the capture path never passed.

The one genuinely unproven link in the recommended chain is the native blit/display slice
(P-G2) and its WARP frame cost (P-G3); both need a runner window and are pending. If P-G2
shows a flat region after a verified native upload, doc 08 §8 directs escalation to
game-side investigation (UMG/Slate or capture pipeline), not more mod code.

Overturn evidence: P-G2 flat-after-verified-upload, or P-G3 frame cost over budget at
panel resolution under WARP; then the static fallback plus a documented §10-style ruling
is the honest outcome (doc 08 §6 chain), not a workaround.

### R4 — Domain core and verification ordering

`rebuild/core` semantic types (FrameCount/CallbackCount distinct newtypes with an audited
bridge, DurationMs, checked Money, enforced LifecycleState transitions) are the foundation;
the six Phase 1G defect classes are unrepresentable at compile time by construction.
Simulation-first (doc 07): nothing reaches L4 native testing unless L1–L2 offline
verification is green. Tooling gaps recorded honestly (doc 06): nextest, cargo-deny,
llvm-cov, miri are MISSING locally; warm-build baselines measured, not claimed.

### R5 — Resource reuse discipline carries over unchanged

Doc 02's T1–T4 hierarchy, string-path-only constraint and forbidden actions (§5 no
redistribution, no save/binary modification, no hijacking `RT_ShowItem`) are binding on
every crate in this branch. The registry (`rebuild/resource-registry.json`) lint invariants
remain the gate for any resource reference added later.

---

## 2. Crate graph (minimal, dependency-light)

```
rebuild/core        domain types + lifecycle (no deps beyond std)
rebuild/gem-proto   procedural geometry + CPU raster (dep: image, PNG only)
rebuild/gui-proto-egui  offscreen UI harness (deps: egui, egui-wgpu, wgpu, image)
native/cpp-adapter  handwritten C++ cppmod: FFI surface to core (cbindgen headers)
xtask               verification commands (doc 06 §xtask)
```

No crate depends on another except through `core` types; the C++ adapter is the only
non-Rust production surface and stays minimal by ruling R1.

## 3. What is NOT decided here

- Visual direction (doc 05, child sa-0-c45769f1 running) — styling/aesthetics only; does
  not reopen R1–R5.
- Phase 1G artifact adjudication (run 51331124327 pending) — legacy evidence; rebuild
  rulings above do not consume it.
- P-G2/P-G3 native gates — pending runner window; recorded as open, not waived.
- Track 2 (Slint) — unresolved with re-evaluation trigger per R2.

## 4. Open questions carried forward

From doc 03: minimal adapter surface size; EngineTick availability on this Shipping build;
bindgen-vs-UEPseudo spike (UNVERIFIED, inference only).
From doc 04: §10 ruling trigger conditions; WARP panel-resolution cost (P-G3).
From doc 08: P-G2 blit fidelity under WARP; pleochroma-as-dep vs owned math (owned math
chosen by P-G1 execution; dep comparison not re-run).

## 5. Skipped / not checked (ponytail note)

No new builds or game runs beyond the two prototypes already executed and committed;
runtime claims for Architecture A rest on recorded PoC/CI evidence re-read from the
branch, not re-tested. Slint track deliberately not attempted (R2 rationale). Doc 05 not
yet landed; no claim in this document depends on it. Phase 1G defect adjudication table in
00-status remains PENDING artifact retrieval.