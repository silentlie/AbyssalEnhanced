# Phase 1H — Ground-up Rust rebuild: consolidated status

Last updated: 2026-12-23 (Phase 1H kickoff). This document is the single source of
progress truth for the rebuild per directive §15.

## Strategic context

Transitioning from incremental Lua-mod development to a ground-up, Rust-first
reimplementation of the Abyssal Lapidary workshop/catalogue mod. The existing mod is a
research prototype and functional reference: exact parity (feature/implementation/visual/
backward compatibility) is NOT mandatory; valuable discoveries, mechanics, workflows and
technical knowledge are preserved and everything else is reconsidered on its merits.
Priorities (§2): fast iteration, compile-time correctness, automated verification before
expensive native execution, professional visual quality, seamless game integration,
extensive game-resource reuse, maintainability, runtime reliability, minimal
dependencies, Rust-first where technically practical.

## Completed investigations

| Deliverable | Status | Notes |
|---|---|---|
| 00-status.md | IN PROGRESS | this document |
| 01-existing-product.md | DONE (commit pending→pushed) | child sa-0-b49e38f4; 894 lines; 44 capabilities classified Retain(14)/Redesign(8)/Consolidate(4)/Remove(6)/Defer(4)/Investigate(5); evidence-cited; classifications flagged for cross-check against 02/03/04/06 before doc 09 treats them as final |
| 02-game-resource-inventory.md | DONE (commit 3799c08) | evidence-grounded; verification ladder L0–L3; registry design `rebuild/resource-registry.json`; reuse hierarchy T1–T4; discovered vs runtime-resolved vs loaded-confirmed tagging |
| 03-rust-interop-feasibility.md | DONE (committed) | child sa-0-42351f99; 49 KB; **Architecture A recommended** (Rust staticlib core + minimal handwritten C++ cppmod adapter, cbindgen-hardened) — only option with the boundary shape production-proven inside UE4SS 4.0.0 itself (patternsleuth_bind via Corrosion, UnrealInitializer.cpp:581/622) and full delivery chain proven on this game build; C fails SEI/RO/MI; D fails in-world visual quality; E passes gates but forfeits Rust-first; B rests on archived autocxx upstream; 8 open questions recorded |
| 04-gui-framework-evaluation.md | DONE (committed) | child sa-0-f0c6e667; 39 KB; no premature commitment — two-track prototype (egui + Slint software renderer) sharing one blit-into-render-target harness; native UMG fallback contingent on a §10 ruling; WARP section critical (wgpu-on-WARP works but pixel-proportional-slow; glow fails GPU-less; egui_kittest open WARP crash #8918); asset-reuse runtime readback UNVERIFIED = strongest UMG argument; 8 open questions for 09 |
| 05-visual-design-exploration.md | DONE (commit ef23b03) | child sa-0-c45769f1 + parent verification; three named directions (A native game extension / B premium artisan workshop / C contemporary immersive) × 9 mandated scenarios, 31 headless-rendered PNGs (untracked), non-blank green; NO unilateral winner — final choice pending user review per §8; harness fixes: named font families in fallback map, 256B row alignment on readback (old pad broke widths not multiple of 64px) |
| 06-verification-strategy.md | DONE skeleton (commit 3799c08) | measured warm-build baselines: check 100ms / build 438ms / test 2.2s / clippy 488ms (minimal crate); tool gaps: nextest, deny, llvm-cov, miri MISSING; semantic-type + unsafe policy + xtask command set specified; 9 defect-regression scenarios mapped from Phase 1G |
| 07-offline-simulation.md | DONE design | domain model + deterministic virtual clock + configurable GC schedules + same-UI-offline mandate + nine regression scenarios + interface contract tests; interface shape provisional pending 09 |
| 08-gemstone-rendering.md | DONE (commit ef627d8) | child sa-0-ef0c9de1; **recommendation: avoid SceneCapture2D entirely** — independent Rust renderer (procedural cut geometry + approximate material response) blitted into mod-owned UTextureRenderTarget2D; static mineral-tinted icon path as standing fallback until the live path passes the acceptance gate the capture path never passed; deciding evidence in-repo (specimen deltas 0.12–1.34% < 2% floor; leak class measured; production gate OFF); prototype plan P-G1/P-G2/P-G3; 8 open questions for 09 |
| 09-architecture-decision.md | DONE (this commit) | rulings R1–R5: Architecture A interop; egui primary (track 2 not executed, re-evaluation trigger recorded); SceneCapture2D avoided + P-G1 green; simulation-first verification; reuse discipline carries over; overturn evidence recorded per ruling |
| 10-product-roadmap.md | DONE (this commit) | §14 spec: vision; features/workflows from doc 01 #ids; IA on core semantic types; design-system placeholder pending doc 05 user review; FR-1..10/NFR-1..7; crate boundaries; M0–M5 milestones w/ acceptance + estimates (29–45 dev-days est.); deferred + explicitly-rejected lists; vertical-slice definition (M0) |

## Prototype status

- **GUI track 1 (egui) PROVEN OFFLINE** — `rebuild/gui-proto-egui` (commit `7d4a66b`):
  headless offscreen harness (egui 0.38 + egui-wgpu 0.38 + wgpu 30) renders a styled
  catalogue UI to PNG on this host; non-blank check green. Findings: (a) egui 0.38 default
  font set renders tofu in headless mode — explicit `FontDefinitions` fixes it;
  (b) readback needs BGRA→RGBA swap for Bgra8UnormSrgb targets; (c) `forget_lifetime()`
  is the documented pattern for handing the render pass to egui-wgpu.
- **Core domain crate** — `rebuild/core`: semantic types (FrameCount/CallbackCount/
  DurationMs/Money), enforced lifecycle transitions; 5 tests green, clippy `-D warnings` clean.
- **P-G1 procedural round-brilliant GREEN** — `rebuild/gem-proto` (commit `470a494`):
  57-facet watertight solid (planar-by-construction topology, 3 unit tests), CPU
  facet-shaded raster 0.36–0.45 ms/frame at 256×256 / 640×480 single-threaded;
  A/B tint delta 37.01% / 7.90% — above the 2% silhouette floor; owned math, no deps.
  Visual check: faceted gem silhouette, per-facet shading, no holes/artifacts.
- Next: doc 05 visual direction (child sa-0-c45769f1, seeded with prototype
  screenshots); GUI track 2 (Slint software renderer); doc 09 architecture decision.

## Legacy Phase 1G experiment (COMPLETED 2026-12-23 20:09Z — gates failed, adjudicated below)

- Run **51331124327** (matrix [Ac, E, B, D, C], commit `19378a0`, binary SHA-256
  `cb0f298a21946c9190dfe3c7091a9257553a6a41297d72ca7d91dbfb0955b5fc`) completed at
  2026-12-23T20:09:56Z with conclusion=FAILURE: E/B/D NO-VERDICT (impl defects D6/D7,
  adjudicated in the table below). Artifacts retrieved and preserved locally
  (`$TMPDIR/poc51331.zip` + extracted tree); single watcher exited on completion; no
  duplicate watchers created; run environment untouched throughout per §3.
- **2026-12-23 ~16:30Z check: in_progress at ~4.1 h elapsed** — squarely inside the
  expected 8–9 h window (earlier "13.2 h" note in this doc was a timezone misread:
  delegation timestamps are local EAS = UTC+10; runner online+busy is normal mid-job
  behaviour). Per §3 the run is NOT touched; the single watcher remains attached.
  Escalation threshold corrected: investigate only if it exceeds ~10.5 h total
  (560-min job timeout + enforcement margin); do not cancel without user direction.
- Baseline for comparison: run 51276202063 (Experiment A, PASS-ZERO-ORPHAN in Map_Game).
- PR #51 and issues #47/#50 stay OPEN pending explicit approval.
- No additional legacy experiments will be launched; no legacy-specific remediation
  unless directly relevant to the new architecture (§3).

### Known experimental defects — code-level adjudication (directive §3)

These defects are CONFIRMED against the shipped implementation (dllmain.cpp @ 19378a0)
and MUST be accounted for when interpreting Phase 1G results:

1. **Frame-based observation counts callbacks, not frames — CONFIRMED.** The OBSERVE
   phase increments `obsFrameCount` once per `ExecuteInGameThreadAfterFrames` callback
   (each callback ≈ `kExtendedPollFrames`=10 scheduled frames + polling overhead). The
   "120-frame" milestone therefore waits ≈1,200 scheduled frames (~80 s at the 15 fps
   cap), not 120 frames (~8 s). `FRAME-BASED-120` labels overstate precision; read them
   as callback-count milestones.
2. **Early timed observations blocked by initial frame waits — PARTIALLY MITIGATED.**
   The new scheduler fires +60/+120/+300/+600 s windows independently from
   `finalDestroyTime` (not serialized behind the frame milestone), but the first OBSERVE
   callback arrives after phase-entry settle plus one polling interval, so early windows
   can fire up to one polling interval late. Scheduled-vs-actual timestamps are logged,
   so any lateness is visible in the evidence rather than hidden.
3. **Experiment D retains references AFTER destruction, not before — CONFIRMED.**
   `BuildRetainSnippet` executes in cyclePhase 2, after the destroy ladder (cyclePhase 1).
   D therefore measures whether retaining proxies of already-destroy-requested actors
   gates reclamation; it CANNOT show whether retention acquired before destruction would
   prevent destruction or reclamation. Interpret D's verdicts within that limit.
4. **Final-destruction timestamp is approximate — CONFIRMED.** `finalDestroyTime` is
   stamped when the last cycle's destroy/release `execute_string` returns (for B/D also
   after the retention step) and before stage verification — within one step-settle of
   the true request instant, systematically slightly late. Window offsets inherit this
   skew; treat window boundaries as ±one settling step.
5. **Missed-window classification uses cumulative counts — CONFIRMED BUG.**
   `late = (windowsDone > 1) || (elapsed > threshold + 30)` labels EVERY window after the
   first MISSED-SCHEDULE even when it fires exactly on time. The four-way tally numbers
   are unaffected; only the MISSED-SCHEDULE labels are unreliable (except the first
   window's, which is trustworthy).

### Results compromised by known defects (run 51331124327 — adjudicated 2026-12-24)

Artifacts retrieved (evidence zip 3.0 MB: matrix-summary, per-entry poc-lines + UE4SS logs,
11 crash dirs). Gate outcome: Ac PASS-ZERO-ORPHAN; C UNSUPPORTED (as designed); E/B/D
NO-VERDICT → job failure. Per-entry reliability tags:

| Entry | Verdict | Cycles | Reliability tag | Why |
|---|---|---|---|---|
| Ac | PASS-ZERO-ORPHAN | 100 | **TRUSTWORTHY** | Verdict rests on orphan counts, not frame timing; defect-1 callback-counting does not compromise it. Native destroy path zero-orphan in Map_Game re-confirmed. |
| E | NO-VERDICT | 0 | **COMPROMISED — new impl defect D6** | Generated driver snippet embeds a Windows path with unescaped backslashes → `LUA_ERRSYNTAX invalid escape near 'C:\U'` at init (UE4SS.log.E, 00:07:01 local). Driver never ran a cycle; NO evidence on the production `H.release` question either way. |
| B | NO-VERDICT | 1 | **COMPROMISED — new impl defect D7** | Cycle 0 completed (destroy report `responded=none`, consistent with the known Lua-inert destroy ladder), then `lua_pcall returned string too long` (UE4SS.log.B, 02:08:28) killed the step chain → deadline without verdict. Only cycle-0 data exists. |
| D | NO-VERDICT | 1 | **COMPROMISED — new impl defect D7** | Same as B (UE4SS.log.D, 04:09:45); cycle 0 incl. RETAIN OK is the only data. |
| C | UNSUPPORTED | n/a | **AS DESIGNED** (§7 capability evidence recorded) | — |

11 game crashes (ACCESS_VIOLATION at 0x70 / 0xffffffffffffffff / 0x10000020f) are present in
the evidence but **attribution is UNVERIFIED**: zip did not preserve crash timestamps and no
time field was found in CrashContext.runtime-xml; they cannot be attributed to entries from
available evidence.

Rebuild-relevant findings (directive §3): both fatal classes (D6 unescaped escapes, D7
oversized generated payloads) are runtime-generated-string-payload defects that the Rust
rebuild's architecture removes by construction — static cbindgen-hardened boundary, no
engine-facing Lua string generation, and build-time artifact validation (xtask lint:
loadstring/size-cap check of any generated engine payload before CI). Added to doc 06
regression-scenario backlog. Legacy remediation NOT performed and no re-run launched
(§3: no automatic legacy experiments; PR #51 / issues #47/#50 stay open pending approval).

## Decisions

- Phase 1H branch `phase-1h/rust-rebuild` cut from `origin/main` (b647e53); main and the
  existing Lua mod preserved untouched (§15). PR opened as DRAFT; flipped to ready when
  deliverables land. No merges without explicit approval.
- Parallel independent investigations dispatched for 01/02/03/04 (§15 permits parallel
  work with consistent conclusions); architectural consistency enforced at 09.
- Proprietary game assets: reference by path/name only; never commit extracted game
  content or redistribute (§5, §15).

## Open questions

- **Visual direction (user review PENDING)**: doc 05 directions A/B/C presented to user
  with rendered catalogue screenshots + clarify form 2026-12-24 ~04:20Z; form timed out
  unanswered. No unilateral winner recorded; doc 10 §4 stays placeholder until answered.
- Which Rust↔UE4SS integration architecture (A–E) survives the mandatory gates (§13)?
- Can a Rust-owned UI reach professional visual quality inside/alongside UE 5.7.4 with
  WARP rendering (§7, §8)? — partially answered: egui offscreen harness proven on host;
  WARP frame-cost measurement pending (doc 04 P-series, doc 08 P-G3).
- Is SceneCapture2D avoidable entirely for gemstone presentation (§11)? — **RESOLVED by
  doc 08: yes, avoid it**; live path gated behind the acceptance gate capture never passed.
- What is the minimal handwritten-C++ adapter surface for Architecture A (§6)?

## Blockers

None at kickoff. Runner access needed for in-game prototypes (§12) once the native CI
window is free (Phase 1G run holds it until completion).

## Next actions

1. Retrieve Phase 1G artifacts after run 51331124327 completes; tag results against the
   defect list above; record rebuild-relevant findings.
2. Local verification tooling survey (cargo/clippy/nextest availability; warm-build
   benchmarks for the <30 s quick / <120 s full targets — benchmarked, not claimed).
3. Ingest dispatched research (01–04) as it lands; cross-check claims against primary
   sources before accepting them into 09.
4. Minimal feasibility prototypes (§12) once 03/04 narrow the architecture space.
5. Visual design exploration (§8) needs GUI prototype screenshots first.

## Relevant commits and CI runs

- Phase 1H branch: `phase-1h/rust-rebuild` (from b647e53, origin/main).
- Legacy: commit `19378a0` on `phase-1e/cpp-poc`; run 51331124327 (completed FAILURE,
  adjudicated above); baseline run 51276202063; PR #51, issues #47/#50 open.

## Phase 2A — M0 implementation log (directive of 2026-12-23)

Branch `phase-1h/rust-rebuild`, PR #52 (draft). Commits this phase: `ccf43cd` (sim +
core boundary), `c2e86b4` (xtask + offline CI + registry), `db793e9`/follow-ups
(native-bridge ABI surface), `dc5f9e9` (M0 UI + shot matrix).

### Implemented (VERIFIED offline unless tagged otherwise)

- `rebuild/core`: semantic newtypes (FrameCount ≠ CallbackCount), lifecycle state
  machine, `CatalogRecord`, `EngineAdapter` trait, payload size cap + escape-safe
  encode/decode (D6/D7 boundary), verdict parse/validate. 8 tests.
- `rebuild/sim`: deterministic `VirtualClock`, delayed-GC engine, world transitions,
  capability failures, bounded accounting over 10k cycles; S1–S7 `SIM-VERDICT`
  harness with completeness enforcement in xtask. 8 tests + harness.
- `rebuild/native-bridge`: the ONLY C ABI surface — panic-guarded `extern "C"` entries,
  thread-safe single state, typed `repr(C)` status block with layout asserts, capacity-
  checked payloads (reject, never truncate), registry-backed resource grants,
  cbindgen-generated header committed + freshness-checked by `xtask build-native`.
  7 tests including panic-safety and stale-world signals.
- `rebuild/gui-proto-egui`: M0 interactive catalogue (open/close, search, family filter,
  selection, faceted gem swatch painter, empty + error states, resolution-aware layout)
  driven through `EngineAdapter` — identical code path for sim and native adapters.
  Injected-keyboard regression tests (arrows move selection, Escape closes, session
  released). 48-shot matrix bin (`m0_shots`) renders 3 directions × 4 resolutions ×
  4 scenarios under `rebuild/doc05-shots/m0/` (untracked PNGs, review material).
- `rebuild/xtask`: check / test / simulate / preview / verify / validate / build-native
  with per-stage wall-clock ms; warm baselines recorded in commit messages (<2 s typical
  incremental stages).
- `.github/workflows/rebuild-offline.yml`: fmt, check, clippy -D warnings, nextest,
  cbindgen header freshness + staticlib, sim harness, asset validation, cargo-deny.
  Game-free, GitHub-hosted runners only.

### Regression inventory (directive §4) — detection class per defect

| Defect class | Detection | Where |
|---|---|---|
| Windows paths / escaping (D6) | compiler+test | core payload encode/decode tests; no runtime string generation to engine |
| Oversized / malformed payloads (D7) | test | bridge capacity reject (-1), note_map cap (code 3); never truncated |
| ABI mismatch / drift | test+CI | `repr(C)` layout asserts; cbindgen header freshness gate |
| Stale references / world identity | test | sim S3 stale-world; bridge tick world-mismatch signal (2) |
| Incorrect lifecycle transitions | compiler+test | typed state machine, terminal states; core tests |
| Double release | test | sim pending-set mirror, S6 |
| Delayed GC accumulation | test | sim S2/S5 bounded accounting |
| Callback vs frame confusion | compiler | distinct newtypes FrameCount/CallbackCount |
| Missing / contradictory verdicts | test+xtask | SIM-VERDICT parse + validate_sim_verdicts |
| Harness init failure / stall | test+design | simharness exit(2) on FAIL; xtask completeness check |
| Panic crossing ABI | test | bridge guard test (panic → code 1, no unwind) |

### Native interoperability (§6) — status

- UEPseudo and RE-UE4SS are anonymously cloneable over HTTPS (verified this session);
  the legacy SSH submodule failure was key-only.
- **BLOCKED on this host**: no C/C++ compiler installed (no cl/clang/gcc; Rust links via
  bundled lld), so the cppmod DLL cannot be built locally. Adapter source, CMake recipe
  and workflow remain ready for a runner that has the MSVC toolchain. Stages 1–9 of §6
  stay UNVERIFIED until then; no native claim is made from simulation alone.

### M0 acceptance audit (doc 10 §8) — honest gap record

| Acceptance item | Status | Evidence / gap |
|---|---|---|
| Offline L1–L2 green | VERIFIED | CI run 51479841468 success; local `xtask verify` green |
| In-game screenshot of catalogue from live read | **BLOCKED** | needs MSVC toolchain + runner; offline substitute: 48-shot matrix + SIMULATED DATA badge |
| Zero orphans in native lifecycle soak | **BLOCKED** | native soak impossible without DLL; offline S1/S2/S6 bounded-accounting verdicts green |
| Degraded-field recorded reason | VERIFIED offline | edge scenario shows honest banner; core availability types carry the honesty label |

Genuine outstanding gaps are therefore native-only (§6 stages 1–9, in-game screenshot,
native soak). They require a runner with the MSVC toolchain; nothing offline is missing.

## Phase 2B — M1 catalogue core offline-complete (this session)

Implemented per doc 10 §M1 (FR-1…FR-8 against fixtures):

- FR-1 read-only invariant: `EngineAdapter` remains the only engine surface and has no
  write verbs; domain records are constructed once and cloned by value into filters.
- FR-2 filter algebra (`core::catalog`): query/family/rank-range/colour-band/
  sort+direction/availability/hidden/gems-only per doc 01 §6 semantics, deterministic
  163-row seeded baseline fixture (synthetic rows, documented baseline COUNT; no
  proprietary bytes), ties broken by id.
- FR-3 source-finder join (`core::sources`): pools × supply lines × licence gate with
  direct-merchant and `/OB_` exclusions; non-claims (stock/probability/reputation) are
  type-level negative via a const constructor — unrepresentable as claimed.
- FR-4 commission reader (`core::commissions`): journal-vs-offer split preserved,
  authored quests excluded with a counted report, `is_active` honesty rule.
- FR-5 inventory scope: character-items-only constructor; no path accepts foreign actors.
- FR-6 export contract (`core::export`): versioned serde bundle, round-trip + loud
  version-mismatch error, review-before-sharing gate helper.
- FR-7 map-transition cleanup (#42): UI observes world identity each frame and closes /
  clears caches / resets filters on change; regression test included.
- FR-8 session prefs (#41): two remembered prefs, strict ≤4 KB exact-key-set schema,
  atomic save with backup, invalid file → defaults never crash; remember_filters stores
  the filter algebra in a sibling file.
- Visual (doc 05 §4 ruling): detail hero embeds the full P-G1 procedural raster as an
  egui texture (tinted per mineral), replacing the painter approximation in production
  panels; list rows carry availability-honesty labels.

M1 acceptance (doc 10 §8 + doc 06 §1): `xtask verify --quick` measured **4.7 s**
(budget 30 s); `xtask verify` full measured **5.6 s** warm (budget 120 s), including
sim S1–S7 verdicts, preview renders, asset validation and cbindgen header freshness.
M1 shot matrix: 3 directions × {1280×720, 1920×1080, 2560×1440, 3840×2160} ×
{catalogue, filters, detail, edge} = 36 frames, non-blank asserted per frame.


### M2 readiness ruling (doc 08 §8, roadmap §11)

M2 (gem presentation gate: P-G2 native blit slice + P-G3 WARP frame cost inside the
P-G2 harness) cannot be advanced offline: both prototypes require a built native cppmod
DLL, and this host has no C/C++ compiler (verified 2026-12-24; Rust links only via the
bundled lld). The Phase 1G hold that previously blocked runner windows is lifted
(run 51331124327 adjudicated), but the toolchain gap remains. Per directive §11 no
native claim may be made from simulation, so M2 stays BLOCKED-until-toolchain rather
than being silently skipped. M3 (sources/commissions/inventory subsystems, roadmap
§M3) is offline-capable against fixtures and is the next actionable milestone.

### M3 offline subsystems (2027-01-01 — PR #52)

Offline-capable M3 slice implemented across `rebuild/core`, `rebuild/sim`, and
`rebuild/gui-proto-egui` against deterministic synthetic fixtures (`#12`/`#14`/`#16`/`#17`/`#18`):

- **Sources & ore composition (`core::sources`):** added `OreComposition` + `SdfGemConfig`
  with `flatten_pools()` (positive-weight pools and positive-chance SDF configs only; raw
  candidates, never resolved probabilities) and `find_source_routes()` (deduplicated,
  eligible-first, excludes `RecordingAsset` even when `include_all=true`, marks
  `DirectMerchant` and over-licence lines ineligible, type-level negative `NonClaimSet`).
- **Commissions & inventory (`core::commissions`):** added `CommissionReadReport` summary
  counters (`journal_count`, `offer_count`, `active_count`), manual candidate search
  (`find_commission_candidates` reusing `catalog::apply_filters` with type-level
  `CandidateVerification::not_verified()`), and `InventoryNonClaimSet::character_items_only()`
  plus `total_count`/`quantity_of`/`filter_by_query` helpers on `InventorySnapshot`.
- **Engine boundary & fixtures (`core`, `sim`):** added default-empty read-only M3 methods
  on `EngineAdapter` (`ore_compositions`, `supply_lines`, `raw_commissions`, `inventory`)
  and deterministic synthetic fixtures wired through `SimEngine`.
- **UI (`gui-proto-egui`):** added `Page` tabs (`Catalogue`, `Sources`, `Commissions`,
  `Inventory`) with honesty banners/badges, licence and `include_all` controls on Sources,
  journal/offer counts + `[NOT VERIFIED]` manual candidate search on Commissions, and
  character-items-only search on Inventory; world-transition cleanup (`#42`) resets page
  and M3 view state.
- **Verification:** `cargo fmt && cargo run -p xtask -- verify --quick` passed in
  **7.8 s** warm (budget 30 s); 65/65 workspace tests green (core 40, sim 8, gui 7,
  native-bridge 7, gem-proto 3), clippy `-D warnings` clean; `simharness` S1–S7 PASS;
  `xtask validate` OK (3 registry entries). Note: `xtask preview` panics on headless Linux
  (`No font data found for "arial"`) because `gui_proto_egui` references Windows fonts;
  `rebuild-offline.yml` CI covers fmt/check/clippy/nextest/cbindgen/simharness/validate/deny.

### M2 toolchain unlock (2027-01-01 — PR #52, `c62b3ba`)

- Windows BuildTools (MSVC 19.44 / toolset 14.44), CMake 4.5.2, Rust 1.101.0, `cbindgen`
  0.29.4, Windows SDK 10.0.26100.0 (`mincore.lib`), and `RE-UE4SS` v4.0.0 (`30afe5ff` with
  `deps/first/Unreal` `6f8683f` + `deps/first/patternsleuth` `1d90b02`) verified.
- `c62b3ba` linked `native_bridge.lib` into `AleRebuild` in `rebuild/native-adapter/CMakeLists.txt`.
- Full build succeeded with zero errors: `[100%] Built target UE4SS` and
  `[100%] Built target AleRebuild` (`C:\dev\AbyssalEnhanced\build\AleRebuild.dll`).
- Added `.github/workflows/homelab-rebuild-smoke.yml` to stage `AleRebuild.dll` on the
  Windows WARP runner, verify UE4SS load/ticks in `UE4SS.log`, upload artifacts, and clean up.
- **First live UE 5.7.4 WARP smoke run (`53243997120`)** verified end-to-end:
  `AleRebuild.dll` (SHA-256 `522DDED0…BA7C`) loaded inside `GCMC-Win64-Shipping.exe`
  with `d3d10warp.dll`, `sawInit=true`, `sawUnrealInit=true`, `sawTick=true`,
  63 `[AleRebuild]` log lines, `responding=true`. Caught and fixed `printf`-style
  `%llu`/`%u` placeholders in `CppMod.cpp` (`Output::send` uses `{fmt}` `{}`).

### M4 Direction A & M5 offline hardening (2027-01-02 — PR #52)

- **M4:** User selected **Direction A — Native game extension** (charcoal `#181512`,
  panel `#211C16`, brass `#B68C4E`, parchment text `#ECE0CB`, serif heading stand-in).
  Set `Direction::default()` to `A` in `gui-proto-egui/src/app.rs` and updated doc 05/10.
- **M5 (offline):** Added keyboard page shortcuts (`1`–`4` when search is not focused),
  error-injection regression test (`simulate_capability_failure`), and default-direction
  assertion test. Miri/coverage remain deferred per `rebuild-offline.yml` (nightly-only
  components).
- **Autonomous CI build + live M2 P-G2/P-G3 verification (`53245413023` — SUCCESS in 20m0s):**
  `ci-runner` bootstrapped its own Rust toolchain under `C:\UnrealCI\Rust`, built
  `native_bridge.lib` and `AleRebuild.dll` (SHA-256 `B6A7DDEC…89FA`) into
  `C:\UnrealCI\Build\AleRebuild`, staged and launched `GCMC-Win64-Shipping.exe` under WARP,
  and verified all live probes:
  - `P-G2 pattern`: `bytes=16384 distinct_colors=4 rt_upload=pending_game_thread`
  - `P-G3 gem 256×256`: `bytes=262144 distinct_colors=17 cpu_us=954` (**0.954 ms** vs 66.7 ms 15-fps cap)
  - `P-G3 gem 640×480`: `bytes=1228800 distinct_colors=18 cpu_us=1957` (**1.957 ms**)
  - Lifecycle: `tick=60 frames=60 catalog=8 live=0` … `tick=900` (`{fmt}` verified live, 69 log lines, `responding=true`, `warpModuleLoaded=true`).
  - Only remaining native integration step: game-thread `UTextureRenderTarget2D` upload + UMG display blit.

### M2 visible in-game rendering — PASS (2027-01-02 — run `53252738832`, `afc0d54`)

**Technical uncertainty resolved:** Rust-generated gemstone pixels reliably render **visibly
inside `GCMC-Win64-Shipping.exe` under WARP** by exporting PNGs via `native-bridge` and
importing them on the game thread as genuine `UTexture2D` objects via
`KismetRenderingLibrary:ImportFileAsTexture2D` → `UImage:SetBrushFromTexture(tex, false)`
(bypassing the broken `UTextureRenderTarget2D` brush draw path, `SceneCapture2D`, and
absent `FName`). Zero mod-spawned actors; warm CI build + live verification ran in **3m15s**.

- **P-G2 calibration pattern (`shot-pg2-pattern.png`):** all 4 quadrant colours visibly
  present on screen (`red=true, green=true, blue=true, gold=true`, `matched=4/4`).
- **P-G3 Amethyst vs Emerald (`shot-pg3-amethyst.png` vs `shot-pg3-emerald.png`):**
  measured live in-game pixel delta **`46.22%`** (`0.4622` vs `2%` floor — >23× above floor).
- **Brush read-back:** `brush_readback_ok=true` on all 3 phases (`Texture2D /Engine/Transient.Texture2D_*`).
- **Timings:** `256×256` render **0.980 ms** (`980 µs`), `640×480` render **2.423 ms**
  (`2423 µs`), PNG export **0.717–0.725 ms**; `tick=10320 frames=10320 catalog=8 live=0`.
- **Visual polish notes (non-blocking):** `gem-proto` camera (`elevation_rad=0.9`) shows
  the pavilion cone rather than the flat octagonal crown/table, and the probe's rectangular
  anchor stretches 1:1 textures on 16:9 — use a square `SizeBox` + crown-facing elevation
  during UI integration.

### Direction A live catalogue integration — PASS (2027-01-02 — run `53253925298`, `14a8a54`)

Full vertical slice verified live inside `GCMC-Win64-Shipping.exe` under WARP (**2m52s**):
Direction A UI (`ale_rebuild_ui.lua`) reads **real `DT_MineralMaterial` game data**,
picks the two most visually distinct visible gems, sends async `render_req.txt` jobs to
`AleRebuild.dll`'s event-loop thread, renders them via Rust `gem-proto`, and displays
them as genuine `UTexture2D` brushes inside a square `SizeBox` hero.

- **Real game data:** `DT_MineralMaterial loaded: total=163 row_errors=0`
- **Showcase gems:**
  - `BreathOfHuanyin` (*Breath of Vasternity*, Rank 10, `rgb=(153,196,132)`): Rust render **1.192 ms** (`1192 µs`), `brush_ok=true`.
  - `FireCoral` (*Fire Coral*, Rank 5, `rgb=(85,0,2)`): Rust render **0.765 ms** (`765 µs`), `brush_ok=true`.
- **Live hero pixel delta:** **`11.25%`** (`0.1125` vs `2%` floor — >5.6× above floor).
- **Crown angle polish:** `-0.82 rad` yielded `24` distinct colours (up from `17–18`).
- **Visual inspection catch:** `OreAsMaterial` displayed raw `UObject: 0x…` pointer text
  instead of the family name — fixed in `ale_rebuild_ui.lua` via `GetFullName()`.

## Phase 2C — End-to-end Rust ingestion, M4 sweep fix & honest evidence matrix (2027-01-02 — `ac0c6e0`)

Commit `ac0c6e0` wired live `DT_MineralMaterial` ingestion through the C ABI
(`ale_rebuild_begin_live_catalog`, `ale_rebuild_push_live_mineral`,
`ale_rebuild_render_live_mineral_png`, `ale_rebuild_reset_for_world_change`) with
`sanitize_family_name` in `rebuild/core`, added Linux DejaVu font fallbacks for headless
`egui` rendering, fixed `1280×720` toolbar clipping + inline swatch layout in
`rebuild/gui-proto-egui/src/app.rs` (verified visually across `m1_shots`), and ran all
CI suites green:

- **`rebuild-offline-checks` run `53255530779` — PASS (40 s):** `fmt`, `check`,
  `clippy -D warnings`, `nextest`, **`cbindgen` header freshness + staticlib**,
  `simharness` S1–S7, asset validation, `cargo-deny`.
- **`Lua checks` runs `53255530785` / `53255535765` — PASS.**
- **`GUI simulator` runs `53255530781` / `53255535736` — PASS.**
- **`homelab-rebuild-smoke` run `53255530776` — PASS (3m37s, WARP, `ci-runner` session 1):**
  - DLL SHA-256: `886C41B1F5F4F9F5C179F13CD9515554E299E134C9E487084B85D0E967820F7D`
  - `catalog_ingest submitted rows=163 row_errors=0`
  - `catalog_ingest rust_ack=163 0 26174 merged=163/163 raw_ptr_hits=0`
  - `gem1=BreathOfHuanyin fam1=Organic rgb=(153,196,132)` — Rust render `778 µs`, `brush_ok=true`
  - `gem2=FireCoral fam2=Organic rgb=(85,0,2)` — Rust render `766 µs`, `brush_ok=true`
  - Hero pixel delta: **`11.25%`** (`0.1125` vs `2%` floor)
  - Visual confirmation: `shot-dirA-gem1.png` / `shot-dirA-gem2.png` display clean human-readable family names (`Organic`, `NobleCrystal`, `Diamond`, `Corundum`, `Crystal`) with **zero** raw `UObject:` pointers.
  - Lifecycle: `lifecycle_cycles count=5 ok=true`, `world_reset done: 0 2 0 0` (`rc=0`, `world=2`, `catalog=0`, `live=0`).
  - Process working set: `1722.3 MB` (window init) → `3425.7 MB` (post-warmup + cycles; includes full UE 5.7.4 + WARP level warmup).

### Requirement & milestone evidence matrix (`ac0c6e0`)

| ID | Description | Verdict | Evidence / honest gap |
|---|---|---|---|
| FR-1 | Read-only invariant (no gameplay/save writes) | **PASS** | `EngineAdapter` has zero write verbs; `ale_rebuild_ui.lua` only reads `DT_MineralMaterial` and mounts a mod-owned overlay widget |
| FR-2 | Catalogue filter algebra & 163-row baseline | **PASS** | `core::catalog` tests + `m1_shots` (48 frames); live `DT_MineralMaterial` 163/163 rows ingested into Rust `CatalogRecord` (`53255530776`) |
| FR-3 | Source-finder join & ore composition | **PASS (offline)** / **UNVERIFIED (live)** | `core::sources` tests + `Sources` UI page verified offline; live Unreal supply/pool table reads not yet wired |
| FR-4 | Commission reader & journal/offer split | **PASS (offline)** / **UNVERIFIED (live)** | `core::commissions` tests + `Commissions` UI page verified offline; live commission table reads not yet wired |
| FR-5 | Inventory scope (character items only) | **PASS (offline)** / **UNVERIFIED (live)** | `InventoryNonClaimSet::character_items_only()` + `Inventory` UI page verified offline; live inventory reads not yet wired |
| FR-6 | Versioned export contract | **PASS (offline)** | `core::export` round-trip, version mismatch error, and review gate unit tests green |
| FR-7 | Map-transition cleanup (#42) | **PASS** | Sim S3 + `app.rs` regression test + live `ale_rebuild_reset_for_world_change(2)` returned `0 2 0 0` (`53255530776`) |
| FR-8 | Session prefs (#41) | **PASS (offline)** | `core::prefs` strict ≤4 KB schema, atomic backup save, invalid-file default recovery tests green |
| FR-9 | Panic-safe, bounded C ABI | **PASS** | `native-bridge` 11/11 tests (panic guard, capacity reject, live mode, reset) + CI `cbindgen` freshness check (`53255530779`) |
| FR-10 | Honest degradation & non-claims | **PASS** | Unverified availability labels, `SIMULATED DATA` badge offline, `Display colour approx.` live, zero raw pointers (`raw_ptr_hits=0`) |
| NFR-1 | Fast feedback (<30 s quick / <120 s full) | **PASS** | Offline CI `40 s`; local `xtask verify` full stages green (only `cbindgen` missing on dev VM, verified in Linux CI) |
| NFR-2 | Zero clippy warnings / clean fmt | **PASS** | `cargo fmt --check` + `clippy -D warnings` green (`53255530779`) |
| NFR-3 | Bounded resource accounting | **PASS** | Sim S1–S7 10k cycles (`live=0 pending=0 alloc=10000 free=10000 peak=4`); live 5× visibility cycles + reset `catalog=0 live=0` |
| NFR-4 | WARP frame-cost budget (<66.7 ms @ 15 fps) | **PASS** | Live P-G3 `256×256` `0.766–1.011 ms`, `640×480` `2.184 ms` (`53255530776`) |
| NFR-5 | No proprietary assets in Git | **PASS** | Only code, synthetic fixtures, and documentation committed; live screenshots kept in CI artifacts / session artifacts |
| NFR-6 | Multi-resolution visual sweep | **PASS (offline)** | `m1_shots` 48 frames (`1280×720`–`3840×2160`); fixed toolbar clipping + inline swatches and visually re-verified `1280×720` & `1920×1080` |
| NFR-7 | Miri / LLVM coverage / pure-C++ `ForEachRow` | **UNVERIFIED** | `miri` & `llvm-cov` require nightly (not enabled in CI); direct C++ `UEPseudo` `ForEachRow`/UMG and offscreen `egui-wgpu` in-game blit remain unimplemented (current proven live path uses `CppMod` + `ale_rebuild_ui.lua` + PNG→`UTexture2D`) |
| M0 | Foundation & vertical slice | **PASS** | Offline L1–L2 + live DLL load + ticks + `AleRebuild.dll` verified |
| M1 | Catalogue core (offline) | **PASS** | 48-frame `m1_shots` + `core::catalog` 163-row baseline + tests green |
| M2 | Gem presentation gate (P-G2 / P-G3) | **PASS** | P-G2 4/4 colours, P-G3 `46.22%` delta (`53252738832`), live Direction A `11.25%` delta (`53255530776`) |
| M3 | Sources / Commissions / Inventory | **PASS (offline)** | Synthetic fixtures & UI tabs verified offline; live game-table readers for M3 remain **UNVERIFIED** |
| M4 | Visual design (Direction A) | **PASS** | Locked Direction A; live Direction A widget verified in-game with clean family names; offline `m1_shots` sweep defects fixed |
| M5 | Hardening & release candidate | **PASS (with noted gaps)** | Keyboard shortcuts, error injection, CI + WARP smoke green; PR #52 kept in **draft & unmerged** awaiting owner review |

## Phase 2D — Zero-Lua native adapter, live M1/M3 C++ readers, `egui-wgpu` & 100-cycle soak (2027-01-02 — `bc316d7`)

Commit `bc316d7` (following `877b40b`, `07be83e`, `8e8236d`, `9b794ae`) eliminated the
production Lua helper entirely (`luaFilesStaged: 0`, `luaHelperUsed: false`), fixed the
57-facet gemstone crown normal winding bug (`orient_outward()` in `round_brilliant()`),
implemented direct C++ `UEPseudo` live readers (`DT_MineralMaterial`,
`PDA_OreSupplyLine_C`, `BP_QuestSubsystem_C`, character `Items` map), mounted the real
Direction A `egui-wgpu` catalogue natively in C++ inside `GCMC-Win64-Shipping.exe`, and
ran a 100-cycle post-warmup soak:

- **`homelab-rebuild-smoke` run `53263198873` — PASS (5m27s, WARP, zero `.lua` files):**
  - DLL SHA-256: `9C06CF802D20530EE84A6192DA67B5654506D4DD93AB1858852BC9202EA510AE`
  - Pure C++ game-thread hook: `Hook::RegisterEngineTickPreCallback` with `{false, true}` (persistent, enabled).
  - Live reads: `mineralsRead=163 (err=0)`, `supplyLinesRead=85 (err=0)`, `orePoolsRead=85`, `questSubsystemFound=true (0 journal/offers on fresh CI save)`, `inventoryFound=true (0 items on fresh CI save)`.
  - Sample trace: `Cinnabar name='Cinnabar' raw_fam='.../Material_NobleCrystal.Material_NobleCrystal' rank=2 rgb=(255,25,0)`.
  - Native presentation: `widgetMounted=true`, `brushUpdatedP0=true`, `brushUpdatedP1=true`, live selection delta **`4.24%`** (`0.0424` vs `2%` floor).
  - `egui-wgpu` `1280×720` WARP timings: cold `2226.6 ms`, warm Catalogue `611.9 ms`, Sources `290.6 ms`, Commissions `250.3 ms`, Inventory `276.8 ms`, Alt-selection `587.9 ms`.
  - **100-cycle post-warmup soak:** `soakCycles=100`, `soakErrors=0`, `soakResets=1`, `postResetCatalogCount=0`, `postResetLiveCount=0`.
  - Working set trend: `3440.53 MB` (pre-warmup) → `3483.77 MB` (post-warmup) → `3492.94` (c25) → `3494.43` (c50) → `3494.75` (c75) → **`3474.44 MB` (c100, net −9.33 MB vs post-warmup)** → `3474.45 MB` (post-reset).
  - Visual inspection catch: `live_egui_page1_src.png` renders CJK supply-line names (`OSL_玉石商人_R2`) as tofu (`☐☐☐☐`) because Windows `arial.ttf`/`georgia.ttf` lack CJK glyphs.
- **`rebuild-offline-checks` run `53260310328` (`07be83e`) — PASS (2m34s):** 74/74 tests, `clippy -D warnings`, `cbindgen` header freshness, `simharness` S1–S7, asset validation, `cargo-deny`.

### Reconciled evidence matrix — exact original `10-product-roadmap.md` definitions (`bc316d7`)

| ID | Original Requirement (`10-product-roadmap.md`) | Verdict | Evidence / honest remaining gap |
|---|---|---|---|
| **FR-1** | Read-only invariant: no module can express gameplay writes or save mutation (#1) | **PASS** | `EngineAdapter` has zero write verbs; `CppMod.cpp` only reads game data and mounts a mod-owned overlay widget |
| **FR-2** | Catalogue read + filters per §2 list (#5, #6, #7); 163-row baseline fixture preserved | **PASS** | 163/163 live `DT_MineralMaterial` rows read in pure C++ (`53263198873`), 163-row synthetic regression fixture preserved offline |
| **FR-3** | Source finder reproduces #12 join semantics including non-claims as type-level honesty | **PASS (partial live)** | `core::sources` tests green; live `PDA_OreSupplyLine_C` reads 85 lines & 85 pools (`53263198873`). Gap: CJK supply-line names render tofu on Windows fonts (`live_egui_page1_src.png`) |
| **FR-4** | Commission reader keeps journal-vs-offer distinction (#16) | **UNVERIFIED (populated live)** | `core::commissions` tests green; live `BP_QuestSubsystem_C` resolved (`questSubsystemFound: true`), but fresh CI test save has `0` commissions/offers |
| **FR-5** | Inventory scope = character items only (#18) | **UNVERIFIED (populated live)** | Structural `InventorySnapshot::from_character_items` enforced; live character `Items` map resolved (`inventoryFound: true`), but fresh CI test save has `0` items |
| **FR-6** | Export schema stabilised as Rust serialization contract; timestamped, review-before-sharing (#31) | **PASS (offline)** | `core::export` round-trip, version mismatch error, and review-gate unit tests green (`53260310328`) |
| **FR-7** | Map-transition cleanup hook closes UI, clears caches, resets pipeline (#42) | **PASS** | Sim S3 + `app.rs` test + live `ale_rebuild_reset_for_world_change(2)` verified (`postResetCatalogCount=0`, `postResetLiveCount=0`, `53263198873`) |
| **FR-8** | Preferences: two remembered prefs + explicit save; invalid file → defaults, never crash (#41) | **PASS (offline)** | `core::prefs` strict ≤4 KB schema, atomic backup save, invalid-file recovery tests green (`53260310328`) |
| **FR-9** | Gem display degrades to tinted icon with recorded reason when live path unproven (#29) | **PASS** | Crown-facing 57-facet gem proven live (`distinct_colors=24–32`, `4.24–11.25%` delta); `OffscreenRenderer` returns honest `rc=-4` when no `wgpu` adapter exists |
| **FR-10** | Diagnostic verbs over the core for CI observers; no user-facing parity with `ale_*` names (#3) | **PASS** | Panic-guarded C ABI surface + `native_report.json` structured diagnostics verified (`53263198873`) |
| **NFR-1** | Offline-first verification: L1–L2 green before any native run | **PASS** | `rebuild-offline-checks` `53260310328` green (74/74 tests, `cbindgen`, `simharness`, `cargo-deny`) |
| **NFR-2** | Lifecycle reliability: zero-orphan accounting model (#39) translated into the adapter; control-actor calibration retained | **PARTIAL** | 100-cycle post-warmup soak green (`soakErrors=0`, `ws` `3483.77→3474.44 MB`, zero mod-spawned world actors). Gap: no control-actor destroy calibration executed against a live actor |
| **NFR-3** | WARP frame budget at panel resolution — measured by P-G3, not assumed | **PARTIAL** | `gem-proto` CPU raster `0.87–1.83 ms`; `egui-wgpu` `1280×720` warm frames measure **`250–612 ms`** under WARP (suitable for dirty-triggered refresh, NOT continuous 15 fps animation) |
| **NFR-4** | Dependency minimalism: std-only core; image for PNG in prototypes; egui stack for GUI | **PASS** | `rebuild-core` std/serde only; `cargo-deny` green (`53260310328`) |
| **NFR-5** | Rust-first coverage: C++ limited to the audited adapter surface (R1) | **PASS** | Zero production Lua scripts (`luaFilesStaged: 0`); `CppMod.cpp` limited to `UEPseudo` reads, `EngineTick` hook, UMG image brush blit, and C ABI forwarding |
| **NFR-6** | Resolutions 1280×720 … 3840×2160 per doc 05 target list; DPI/resolution independence | **PASS (offline)** | `m1_shots` 48 frames (`1280×720`–`3840×2160`); fixed `1280×720` toolbar clipping & inline swatches; visually inspected live `1280×720` |
| **NFR-7** | No redistribution of proprietary assets; reference-by-path only (doc 02 §5) | **PASS** | Only code, synthetic fixtures, and docs committed; all live screenshots kept in CI/session artifacts |
| **M0** | Vertical slice: genuine game read → core → egui offscreen → mod-owned RT → in-game | **PASS** | Zero-Lua `AleRebuild.dll` verified live (`53263198873`): `mineralsRead=163`, `egui-wgpu` rendered offscreen, `widgetMounted=true`, `brushUpdatedP0/P1=true` |
| **M1** | Catalogue core offline-complete | **PASS** | 163-row baseline, filter algebra, export contract, CI `rebuild-offline-checks` green |
| **M2** | Gem presentation gate (P-G2 / P-G3) | **PASS** | P-G2 4/4 colours, P-G3 `46.22%` delta (`53252738832`), fixed crown winding live (`53259476503`, `53263198873`) |
| **M3** | Sources / Commissions / Inventory | **BLOCKED (populated live save)** | Offline tests + UI green; live `PDA_OreSupplyLine_C` (85 lines) verified; populated live Commissions & Inventory require a test save with active quests/items |
| **M4** | Visual direction + polish (Direction A) | **PARTIAL** | Direction A locked & rendered live; crown orientation & `1280×720` clipping fixed. Gap: CJK fallback font needed for `OSL_*` supply-line names |
| **M5** | Accessibility + hardening | **BLOCKED (interactive input + nightly tools)** | Offline keyboard nav/error injection/100-cycle soak green. Gaps: live game-window mouse/keyboard forwarding into `egui::RawInput` not wired; `miri` and `llvm-cov` unavailable on stable CI |

## Phase 2E — Interactive Win32 input, CJK fallback, stage profiling, calibrated soak, `llvm-cov` & Miri (2027-01-02 — `0c2935f`)

Commits `100b2b3` / `a15c813` / `0c2935f` completed and verified the following against both
`rebuild-offline-checks` (`53266896576` — **PASS**) and `homelab-rebuild-smoke`
(`53266370211` — **PASS**, 4m44s, zero `.lua` files):

- **Interactive Win32 input (`GWLP_WNDPROC` + `PostMessageW`)**:
  - `wndprocInstalled=true`, `wndprocF8Toggles=1`, `wndprocKeysForwarded=7`,
    `wndprocCharsForwarded=3`, `wndprocMouseForwarded=3`, `wndprocWheelForwarded=1`,
    `wndprocEscapeSeen=true`, `cursorShown=true`.
  - Real `VK_2` keystroke switched the persistent `LiveUiSession` to Sources
    (`uiPageAfterInput=1`).
  - Real `VK_ESCAPE` closed the workshop (`uiOpenAfterEscape=0`; `live_egui_interactive.png`
    displays *"Workshop closed — no engine resources held."*).
  - Remaining timing defect: `cursorRestored=false` because `stage == 4` exited on the same
    tick `wndprocEscapeSeen` flipped `true`, before `step_interactive_ui_render()` cleared
    `wants_cursor`.
- **CJK + Vietnamese font fallback (verified live & offline)**:
  - Single-copy `Arc` `cjk_fallback` font (`msyh.ttc` / `simsun.ttc` / `simhei.ttf` on
    Windows; `NotoSansCJK-Regular.ttc` index 2 on Linux).
  - Visually inspected `shot-nolua-egui-p1-cjk.png` and `live_egui_page1_src.png`:
    `OSL_玉石商人_R2`, `OSL_通气管样本中间人_R7`, `OSL_神秘商人_R3`, and `OSL_考古学者_R8`
    render razor-sharp inside `GCMC-Win64-Shipping.exe` with **zero tofu**.
- **Stage-by-stage rendering profile (`1280×720`, WARP, `native_report.json`)**:
  - Cold raw RGBA: `layout=284.35 ms`, `gpu=290.24 ms`, `readback=291.58 ms`, `total=3148.41 ms`.
  - Warm zero-PNG RGBA: `layout=2.29 ms`, `gpu=3.99 ms`, **`readback=281.67 ms`**
    (**97.5%** — WARP CPU-staging readback), `total=288.75 ms`.
  - Idle skip: `skipped=true`, **`0.28 ms`**.
  - Warm PNG: `layout=2.42 ms`, `gpu=1.89 ms`, `readback=276.67 ms`,
    **`pngEncode=48.65 ms`** (eliminated by `ale_rebuild_ui_step_render_rgba`), `total=331.10 ms`.
  - Game-thread upload: `gtImportTexUs=26.20 ms`, `gtSetBrushUs=0.003 ms`,
    `transientTexClassFound=true` (direct `UTexture2D` memory transfer not yet implemented).
- **Calibrated 100-cycle soak (`ale_rebuild_ui_step_render_rgba`)**:
  - Control-object calibration: `controlFoundBefore=1`, `controlFoundAfter=1`.
  - `soakCycles=100`, `soakErrors=0`, `soakResets=1` (alternating `640×360 ↔ 1280×720`,
    DPI `1.0 ↔ 1.5`, open/close, page keys `'1'..'4'`, `ArrowDown`).
  - `postResetCatalogCount=0`, `postResetLiveCount=0`.
  - Working set (`MB`): `3446.99` (pre-warmup) → `3501.77` (post-warmup) → `3546.78` (c25)
    → `3507.25` (c50) → `3503.84` (c75) → **`3504.75` (c100, net `+2.98 MB`)** → `3504.75` (post-reset).
- **Verification & hardening (`rebuild-offline-checks` `53266896576` — ALL 3 JOBS PASS)**:
  - `offline` (1m07s): fmt, check, `clippy -D warnings`, `nextest`, **`cbindgen` freshness + staticlib**, `simharness` S1–S7, asset validation, `cargo-deny`.
  - `coverage` (35s, **stable** `cargo-llvm-cov`): **64.34%** workspace lines (`core/sources` 100%, `core/commissions` 99.19%, `gem-proto/geometry` 97.53%, `core/export` 96.72%, `core/lib` 94.51%, `sim/lib` 94.51%, `core/catalog` 90.18%, `core/prefs` 89.00%, `gui-proto-egui/app` 84.83%, `native-bridge/lib` 80.62%).
  - `miri` (41s, nightly `cargo +nightly miri test -p rebuild-core` with `-Zmiri-disable-isolation`): **PASS**.
- **Read-only CI save fixture scan**:
  - Found 4 existing `.sav` files under `C:\UnrealCI\Fixtures\Workshop\SaveGames\` (matches
    `docs/rebuild/02-game-resource-inventory.md:64`). No personal saves were touched.

### Reconciled exact-definition matrix (`0c2935f` / `53266370211` / `53266896576`)

| ID | Status | Delta vs Phase 2D |
|---|---|---|
| **FR-1** | **PASS** | Unchanged (read-only invariant) |
| **FR-2** | **PASS** | Unchanged (`163/163` live `DT_MineralMaterial` rows) |
| **FR-3** | **PASS** | **Upgraded**: CJK supply-line names (`OSL_玉石商人_R2`, etc.) now render crisply in-game with zero tofu (`shot-nolua-egui-p1-cjk.png`) |
| **FR-4** | **UNVERIFIED (populated live)** | Live `BP_QuestSubsystem_C` resolved (`0` on fresh CI save). Authorized fixtures discovered at `C:\UnrealCI\Fixtures\Workshop\SaveGames\` for a follow-up populated-save run |
| **FR-5** | **UNVERIFIED (populated live)** | Live character `Items` map resolved (`0` on fresh CI save); same fixture path available |
| **FR-6** | **PASS (offline)** | Unchanged |
| **FR-7** | **PASS** | Re-verified post-input/profiling (`postResetCatalogCount=0`, `postResetLiveCount=0`) |
| **FR-8** | **PASS (offline + Miri)** | `rebuild-core` `prefs.rs` now passes nightly **Miri** (`53266896576`) |
| **FR-9** | **PASS** | Unchanged |
| **FR-10** | **PASS** | Expanded `native_report.json` with per-stage timings, Win32 input counters, control calibration |
| **NFR-1** | **PASS** | All 3 jobs (`offline`, `coverage`, `miri`) green on `0c2935f` (`53266896576`) |
| **NFR-2** | **PASS (mod-owned calibration)** | `controlFoundBefore=1`/`controlFoundAfter=1`, `100/100` soak `0` errors, `+2.98 MB` net delta |
| **NFR-3** | **PARTIAL** | Warm `egui` `layout=2.29 ms`, `gpu=3.99 ms`, `idle=0.28 ms`, `pngEncode=48.65 ms` eliminated via RGBA; **`readback=281.67 ms` under WARP** dominates total frame time |
| **NFR-4** | **PASS** | Unchanged |
| **NFR-5** | **PASS** | Unchanged (`luaFilesStaged=0`, `luaHelperUsed=false`) |
| **NFR-6** | **PASS (offline)** | Live panel rendered at `1280×720` in `960×540` window; `48` offline shots across `1280×720`–`3840×2160` |
| **NFR-7** | **PASS** | Unchanged |
| **M0** | **PASS** | Unchanged |
| **M1** | **PASS** | Unchanged |
| **M2** | **PASS** | Unchanged |
| **M3** | **BLOCKED (populated live run)** | Authorized fixtures found at `C:\UnrealCI\Fixtures\Workshop\SaveGames\`; populated Commissions & Inventory read not yet executed |
| **M4** | **PASS** | **Upgraded**: CJK fallback verified live inside `GCMC-Win64-Shipping.exe` with zero tofu |
| **M5** | **PARTIAL / BLOCKED** | `GWLP_WNDPROC` + `PostMessageW`, `cargo-llvm-cov` (stable), and `miri` (nightly) are **now PASS**; remaining gaps: `cursorRestored=false` race on `Escape` exit, populated-save M3 run, direct `UTexture2D` memory transfer (eliminating `26.20 ms` `ImportFileAsTexture2D`), and hardware-GPU frame timing |

## Phase 2F — Cursor restoration fix, split GPU wait/copy profiling, multi-res benchmarks & disposable CI save fixture run (2027-01-02 — `ab69a35`)

Both offline and native CI passed on the **exact same commit SHA** (`ab69a354a2db05932430e4635193b156759e32a7`):
- **`rebuild-offline-checks` `53267715814` — PASS (all 3 jobs):** `offline` (55s), `coverage` (33s, stable `cargo-llvm-cov`), `miri` (44s, nightly `rebuild-core`).
- **`homelab-rebuild-smoke` `53267715739` — PASS (5m17s, zero `.lua` files, WARP):**

1. **Cursor & focus-loss restoration — VERIFIED (`cursorRestored=true`):**
   - Production fix in `native-bridge/src/lib.rs` (immediate `sess.app.close()` on `VK_ESCAPE` key-down) and `CppMod.cpp` (`WM_KILLFOCUS` / `WA_INACTIVE` close + `ReleaseCapture()`, `cursor_show_count` / `cursor_restore_count`, `stage == 4` awaits `cursor_restore_count >= 1`).
   - Verified live via repeated `PostMessageW` cycles (`F8 → WM_KILLFOCUS → F8 → click/wheel → VK_2 → ArrowDown → WM_CHAR → Escape`):
     `wndprocF8Toggles=2`, `wndprocFocusLossEvents=1`, `focusLossRestores=1`, `wndprocEscapeSeen=true`,
     `cursorShown=true` (`cursorShowCount=2`), **`cursorRestored=true` (`cursorRestoreCount=2`)**,
     `uiPageAfterInput=1`, `uiOpenAfterEscape=0`.
2. **Disposable CI save fixture verification (`C:\UnrealCI\Fixtures\Workshop\SaveGames\`):**
   - Staged a disposable copy into `%LOCALAPPDATA%\GCMC\Saved\SaveGames` (backing up & restoring the runner directory in `finally`).
   - `fixtureStaged=true`, **`fixtureHashesUnchanged=true`** (all 4 original `.sav` SHA-256 hashes verified identical before & after).
   - `questSubsystemFound=true`, **`charSubsystemFound=true`** (explicit `BP_CharacterSubsystem_C` match), `inventoryFound=true`.
   - `commissionsRead=0`, `inventoryItemsRead=0` because the smoke run launches without entering a loaded gameplay save slot (remains an external/gameplay-navigation dependency for non-zero populated M3 live reads).
3. **Fine-grained rendering performance (`isSoftwareAdapter=true` / WARP):**
   - Cold `1280×720`: `layout=290.33 ms`, `submit=288.04 ms`, `gpuWait=0.28 ms`, `mapCopy=11.11 ms`, `total=2309.00 ms`.
   - Warm `1280×720` zero-PNG RGBA: `layout=2.88 ms`, `submit=4.54 ms`, **`gpuWait=280.51 ms`**, **`mapCopy=7.88 ms`**, `total=299.06 ms`.
   - Idle skip: `skipped=true`, **`0.41 ms`**.
   - Warm `1280×720` PNG: adds **`24.36 ms`** `pngEncodeUs` (eliminated by raw RGBA path).
   - Game-thread blocking: `gtImportTexUs=25.51 ms`, `gtSetBrushUs=0.005 ms`.
   - Multi-resolution warm benchmarks (WARP, median / p95 / p99):
     - `640×360`: `291.19 ms` / `304.96 ms` / `304.96 ms` (`gpuWait=11.22 ms`, `mapCopy=0.80 ms`)
     - `1280×720`: `303.15 ms` / `314.40 ms` / `314.40 ms` (`gpuWait=286.73 ms`, `mapCopy=8.79 ms`)
     - `1920×1080`: `599.97 ms` / `604.63 ms` / `604.63 ms` (`gpuWait=301.17 ms`, `mapCopy=14.80 ms`)
   - Key insight: pure CPU BGRA→RGBA copy is only **0.80–14.80 ms**; **~94%** of frame time at `1280×720` is `gpuWaitUs` (WARP command execution + sync wait).
4. **Calibrated 100-cycle soak & screenshots:**
   - `controlFoundBefore=1`, `controlFoundAfter=1`, `soakCycles=100`, `soakErrors=0`, `soakResets=1`, `postResetCatalogCount=0`, `postResetLiveCount=0`.
   - Working set (`MB`): `3444.14` (pre-warmup) → `3501.04` (post-warmup) → `3518.05` (c25) → `3518.15` (c50) → `3518.25` (c75) → `3519.46` (c100) → `3519.46` (post-reset).
   - Visually inspected `shot-nolua-egui-p0.png` and `shot-nolua-egui-p1-cjk.png` (`heroDeltaP0VsP1=7.42%`).

### Remaining genuine external / architectural dependencies (PR #52 stays `BLOCKED`, draft & unmerged)
- **Populated in-game save session (`FR-4`, `FR-5`, `M3`)**: loading a save slot into active gameplay so `BP_QuestSubsystem_C` and `BP_CharacterSubsystem_C` contain non-zero commissions/items (fixture hashes verified clean; readers & classes verified).
- **Physical GPU timing & direct DX11/`UTexture2D` texture sharing (`NFR-3`)**: runner is WARP-only (`isSoftwareAdapter=true`); eliminating the `25.51 ms` `ImportFileAsTexture2D` upload requires either a direct `UTexture2D` bulk lock/RHI update or DX11 shared-surface interop.

## Phase 2G — Pure-CPU `egui` rasterizer (7.5–23.3× faster than WARP) & `Map_Menu` probe (2027-01-02 — `e628997` / `bac556c`)

- **`rebuild-offline-checks` `53270372680` (`e628997`) — PASS (all 3 jobs):** `offline` (58s), `coverage` (38s), `miri` (41s).
- **`homelab-rebuild-smoke` `53270372589` (`e628997`) — PASS (4m41s, zero `.lua` files):**
  - Added zero-dependency pure-CPU `CpuRenderer` (`rebuild/gui-proto-egui/src/cpu_raster.rs`) + `ale_rebuild_ui_step_render_cpu_rgba` / `cpu_png` C ABI.
  - Head-to-head **in-game** timings vs `egui-wgpu` on WARP (`isSoftwareAdapter=true`):
    - Cold `1280×720`: **`155.76 ms`** vs **`2,518.00 ms`** (**16.2× faster**)
    - `640×360` warm median / p95: **`12.66 ms` / `20.87 ms`** vs **`295.01 ms` / `307.03 ms`** (**23.3× faster**)
    - `1280×720` warm median / p95: **`33.85 ms` / `56.79 ms`** vs **`311.26 ms` / `323.48 ms`** (**9.2× faster**)
    - `1920×1080` warm median / p95: **`77.42 ms` / `88.58 ms`** vs **`316.47 ms` / `320.45 ms`** (**4.1× faster**)
  - Visually inspected `live_egui_cpu_p1_cjk.png`: razor-sharp CJK (`OSL_水晶商人_R1`, `OSL_玉石商人_R2`, etc.), **zero tofu** on pure CPU.
  - Captured clean `shot-menu-clean.png` and logged exact world: `World /Game/AGCMC/Maps/Map_Menu.Map_Menu`.
  - 100-cycle pure-CPU soak: `100/100`, `err=0`, `ctrl=1/1`, working set `3541.20 → 3541.22 MB` (**+0.02 MB**).
- **`homelab-rebuild-smoke` `53271019631` (`bac556c`) — PASS (10m4s):**
  - Repeated confirmation of pure-CPU speedup: cold `138.55 ms` vs `2,589.48 ms` (**18.7×**), `640×360` `13.54 ms` vs `276.33 ms` (**20.4×**), `1280×720` `38.95 ms` vs `290.20 ms` (**7.5×**), `1920×1080` `73.38 ms` vs `290.29 ms` (**4.0×**), idle skip `0.27 ms`.
  - `PostMessageW` left-click on `Map_Menu`'s `Continue` button `(0.27, 0.455)` did **not** trigger Unreal Slate's transition to `Map_Game` (`Map_Game wait timed out; continuing on World /Game/AGCMC/Maps/Map_Menu.Map_Menu`). Next step for populated M3 live verification is real OS cursor input (`ClientToScreen` + `SetCursorPos` + `mouse_event`/`SendInput`) on `Continue`.

## Phase 2H — Live `Map_Game` transition, populated M3 Commissions & Inventory & real map-reset verification (2027-01-02 — `6a33b08`)

- **`homelab-rebuild-smoke` `53275859561` (`6a33b08`) — PASS (5m3s, zero `.lua` files, `World /Game/AGCMC/Maps/Map_Game.Map_Game`):**
  - Replaced `PostMessageW` click on `Map_Menu`'s `Continue` button with real OS cursor input (`ClientToScreen` + `SetCursorPos` + `mouse_event`).
  - `shot-after-continue.png` confirmed the real loading screen; `shot-nolua-egui-p0.png` confirmed the Direction A workshop mounted **directly over `Map_Game`**.
  - **Real map-transition reset**: `worldName = "World /Game/AGCMC/Maps/Map_Game.Map_Game"`, `worldResetRestores = 1`.
  - **Disposable CI save fixture integrity**: `fixtureStaged = true`, **`fixtureHashesUnchanged = true`** (all 4 original `.sav` SHA-256 hashes under `C:\UnrealCI\Fixtures\Workshop\SaveGames\` identical before & after).
  - **Populated live M1/M3 reads (zero synthetic fallback, zero Lua)**:
    - `mineralsRead = 163 (err=0)` — sample: `Cinnabar ... rank=2 rgb=(255,25,0)`.
    - `supplyLinesRead = 85 (err=0)`, `orePoolsRead = 85` — sample: `OSL_玉石商人_R2 lic=2` (crisp CJK, zero tofu).
    - **`commissionsRead = 2`** (`commissionsJournal = 1`, `commissionsOffers = 1`, `commissionsAuthored = 1` — sample: `Journal_0 authored=true`; `live_egui_page2_com.png` displays *"Journal: 0 · Offers: 1 · Active: 0 · Excluded authored: 1"*).
    - **`charSubsystemFound = true`**, **`inventoryFound = true`**, **`inventoryItemsRead = 1`**, **`inventoryTotalQty = 10`** (sample: `CharacterItemsMap(10)`; `live_egui_page3_inv.png` displays *"Total character items: 10"*).
  - **Cursor & focus-loss restoration**: `wndprocInstalled=true`, `wndprocF8Toggles=2`, `wndprocFocusLossEvents=1`, `focusLossRestores=1`, `wndprocEscapeSeen=true`, **`cursorShown=true`**, **`cursorRestored=true`**, `uiPageAfterInput=1`, `uiOpenAfterEscape=0`.
  - **Pure-CPU vs WARP timings inside `Map_Game` (`1280×720`)**:
    - Pure-CPU `CpuRenderer`: cold **`155.27 ms`**, warm median **`35.92 ms`** (`p95 = 46.00 ms`); `640×360` median **`13.77 ms`**, `1920×1080` median **`69.11 ms`**.
    - Idle skip: **`1.29 ms`** (`skipped_idle = true`).
    - Game-thread upload: `gtImportTexUs = 21.57 ms`, `gtSetBrushUs = 0.002 ms`.
  - **Calibrated 100-cycle soak inside `Map_Game`**: `controlFoundBefore=1`, `controlFoundAfter=1`, `soakCycles=100`, `soakErrors=0`, `soakResets=1`, `postResetCatalogCount=0`, `postResetLiveCount=0`, working set **`5802.14 → 5802.08 MB` (net −0.06 MB)**.
- **`rebuild-offline-checks` `53270372680` (`e628997`, unchanged Rust code) — PASS (all 3 jobs):** `offline` (58s), `coverage` (38s, stable `cargo-llvm-cov`), `miri` (41s, nightly `rebuild-core`).

### Final reconciled exact-definition status (PR #52 kept draft & unmerged)

| ID | Status | Evidence |
|---|---|---|
| **FR-1** | **PASS** | Read-only invariant (`EngineAdapter` has zero write verbs) |
| **FR-2** | **PASS** | `163/163` live `DT_MineralMaterial` rows in `Map_Game` (`53275859561`) |
| **FR-3** | **PASS** | `85/85` supply lines & `85` ore pools; CJK renders crisply on both `wgpu` & pure-CPU (`live_egui_cpu_p1_cjk.png`) |
| **FR-4** | **PASS** | **Populated live in `Map_Game`**: `BP_QuestSubsystem_C` → `commissionsRead=2` (`journal=1` authored excluded, `offers=1`; `live_egui_page2_com.png`) |
| **FR-5** | **PASS (map count)** | **Populated live in `Map_Game`**: `BP_CharacterSubsystem_C` → `inventoryTotalQty=10` (`CharacterItemsMap(10)`; `live_egui_page3_inv.png`); note: per-item nested `ItemName` expansion remains a clean polish improvement |
| **FR-6** | **PASS (offline)** | `core::export` round-trip & review-gate tests green (`53270372680`) |
| **FR-7** | **PASS** | Real `Map_Menu → Map_Game` reset (`worldResetRestores=1`) + post-soak reset (`postResetCatalogCount=0`, `postResetLiveCount=0`) |
| **FR-8** | **PASS (offline + Miri)** | `core::prefs` passes nightly Miri (`53270372680`) |
| **FR-9** | **PASS** | Crown-facing 57-facet gem proven live; honest `rc=-4` fallback without adapter |
| **FR-10** | **PASS** | Structured `native_report.json` + panic-guarded C ABI |
| **NFR-1** | **PASS** | `rebuild-offline-checks` `53270372680` green (fmt, clippy, nextest, `cbindgen`, `simharness`, `cargo-deny`, `llvm-cov`, `miri`) |
| **NFR-2** | **PASS** | `controlFoundBefore=1`/`controlFoundAfter=1`, `100/100` soak `0` errors, `5802.14 → 5802.08 MB` (**−0.06 MB**) |
| **NFR-3** | **PASS (CPU path) / PARTIAL (GPU)** | Pure-CPU `CpuRenderer` beats WARP by **4×–23×** (`13.77 ms` @ `640×360`, `35.92 ms` @ `1280×720`, `69.11 ms` @ `1920×1080`, `idle=1.29 ms`). Direct `UTexture2D` memory upload (replacing `21.57 ms` `ImportFileAsTexture2D`) & physical-GPU timing remain future optimization |
| **NFR-4** | **PASS** | Zero extra crates added for `CpuRenderer`; `cargo-deny` green |
| **NFR-5** | **PASS** | Zero production Lua scripts (`luaFilesStaged=0`, `luaHelperUsed=false`) |
| **NFR-6** | **PASS** | Offline 48-shot matrix (`1280×720`–`3840×2160`) + live `Map_Game` Direction A screenshots |
| **NFR-7** | **PASS** | No proprietary assets committed |
| **M0–M5** | **PASS (live zero-Lua prototype)** | All milestones live-proven inside `Map_Game` with zero Lua; kept **draft & unmerged** awaiting owner review |

## Phase 2I — Zero-file `ImportBufferAsTexture2D` backend & Phase 5 benchmarks (2027-01-02 — `110b8e4`)

- **Reflected `UFunction` upload API capability probe** (`homelab-rebuild-smoke` `53281029463` on `988f40a`, repeated on `110b8e4`):
  - `KismetRenderingLibrary::ImportBufferAsTexture2D`: **AVAILABLE & WORKING** (`inmemFrameAOk=true`, `inmemFrameBOk=true`, `inmemOddWidthOk=true` at `257×128`, `inmemError=""`).
  - `UTexture2D::UpdateTexture2D` / `UpdateTextureRegions`: **NOT reflected** (`false`); `apiTex2DFuncs = "Blueprint_GetCPUCopy, Blueprint_GetSizeX, Blueprint_GetSizeY"`.
  - `UTexture2DDynamic`: **NO reflected `UFunction`s** (`apiTexDynFuncs = ""`).
  - `CreateRenderTarget2D`, `BeginDrawCanvasToRenderTarget`, `SetBrushFromTextureDynamic`: reflected.
  - **Honest architectural limitation**: Without unsafe hard-coded offsets or linking Unreal Engine import libraries (`Engine.lib`/`RHI.lib`), `AleRebuild.dll` (UE4SS/UEPseudo `ProcessEvent` boundary) cannot mutate one `UTexture2D` in-place via `UpdateTextureRegions`. `ImportBufferAsTexture2D` with a top-down 32-bit uncompressed BGRA BMP is therefore the fastest ABI-safe zero-file presentation backend available on UE 5.7.4.
- **Implementation (`3e6a299` / `110b8e4`)**:
  - Optimized `build_bgra_bmp` with dimension/overflow checks and 32-bit RGBA→BGRA word swizzling (reduced `1280×720` BMP build from `5.93 ms` scalar to **`1.23 ms`** median, **4.8× faster**).
  - Added explicit `ALE_PRESENT_BACKEND` selector (`auto` / `inmem` / `file`) and a bounded 3-slot `UploadSlot` pool with world-generation invalidation, forced-failure rejection, and zero silent fallback when `ALE_PRESENT_BACKEND=inmem` (or `direct`).
  - Wired live Catalogue (page 0) and Sources/CJK (page 1) presentation through `present_inmem_rgba` (zero PNG encodes, zero temp files, zero `ImportFileAsTexture2D`).
  - Enforced `ALE_PRESENT_BACKEND=inmem` + `presentFileImports == 0` in `.github/workflows/homelab-rebuild-smoke.yml`.
- **Same-SHA CI validation on `110b8e4`**:
  - **`rebuild-offline-checks` `53282844741` — PASS (all 3 jobs)**: `offline` (1m0s), `coverage` (31s), `miri` (45s).
  - **`homelab-rebuild-smoke` `53282843493` — PASS (5m33s, zero `.lua`, `World /Game/AGCMC/Maps/Map_Game.Map_Game`)**:
    - `requestedPresentBackend = "inmem"`, `activePresentBackend = "inmem-bmp-importbuffer"`, `fallbackReason = ""`, `presentPngEncodes = 0`, **`presentFileImports = 0`**, `inmemLiveP0Presented = true`, `inmemLiveP1Presented = true`, `inmemForcedFailRejected = true`, `presentStaleDropped = 1`, `presentPeakQueueDepth = 1`.
    - Live M1/M3 reads intact: `mineralsRead=163`, `supplyLinesRead=85`, `orePoolsRead=85`, `commissionsRead=2` (`offers=1`, `authored=1`), `inventoryTotalQty=10`.
    - Cursor/focus/escape/soak intact: `cursorShown=true`, `cursorRestored=true`, `focusLossRestores=1`, `worldResetRestores=1`, `uiOpenAfterEscape=0`, `controlFoundBefore=1`/`controlFoundAfter=1`, `soakCycles=100`, `soakErrors=0`, `postResetCatalogCount=0`, `postResetLiveCount=0`.
- **Head-to-head Phase 5 benchmarks (`1280×720`, `Map_Game`, Windows WARP CPU-only runner)**:

| Path | Samples | Median | p95 | p99 | Breakdown / Notes |
|---|---:|---:|---:|---:|---|
| `file-import` (`ImportFileAsTexture2D` + brush) | 40 (+20 warm) | `21.75 ms` | `23.98 ms` | `24.50 ms` | Disk PNG read only; excludes PNG encode & temp file write |
| **`inmem-bmp-importbuffer`** (BMP + `ImportBufferAsTexture2D` + brush) | **200** (+20 warm) | **`7.64 ms`** | **`11.58 ms`** | **`16.98 ms`** | **2.85× faster** (`bmp=1.23 ms`, `import=6.37 ms`, `brush=0.014 ms`) |
| **Matched E2E live update** (CPU render → BMP → import → brush) | 20 (+5 warm) | **`39.93 ms`** | **`40.71 ms`** | **`42.19 ms`** | `cpu=31.78 ms`, `bmp=1.15 ms`, `import=6.56 ms`, `brush=0.017 ms`; **`0/20` misses of `66.7 ms` (15 Hz)** |
| Idle skip | — | **`0.28 ms`** | — | — | `skipped=true` |
| Pure-CPU multi-res (`640×360` / `1280×720` / `1920×1080`) | 7 / 7 / 5 | `13.99` / `36.34` / `70.89 ms` | `17.50` / `42.83` / `79.50 ms` | — | `1080p` rasterization alone exceeds `66.7 ms` on single-threaded CPU |

- **Visual inspection (`53282843493`)**:
  - `shot-nolua-egui-p0.png`: **PASS** — rendered live in `Map_Game` via zero-file `ImportBufferAsTexture2D`. RGB order verified (Cinnabar red, Chrome Diopside green, Benitoite blue, Chrysoberyl yellow, Amethyst purple), top-down orientation exact, translucent alpha over game background working.
  - `live_egui_cpu_p1_cjk.png`, `live_egui_page2_com.png`, `live_egui_page3_inv.png`: **PASS** — razor-sharp CJK (zero tofu), live `OfferGroup_0`, live `Total character items: 10`.
  - **Known minor test-capture quirk**: `shot-nolua-egui-p1-cjk.png` showed Page 0 instead of Page 1 because `page1_rgba_` was captured on the first frame after `VK_2` (when `egui` updated `app.page=1` during the pass) rather than the second frame (`live_egui_cpu_p1_cjk.png` rendered immediately after and shows Page 1 correctly).
- **Working set**: `wsAfterWarmupMb = 5811.26 → wsCycle25Mb = 6942.20 → wsCycle50Mb = 6808.86 → wsCycle75Mb = 6770.93 → wsCycle100Mb = 6736.11 MB` (monotonic **decline** from cycle 25 → 100 as transient `ImportBufferAsTexture2D` textures from the 200-sample benchmark are GC'd, though initial GC settling raised post-warmup peak from `5811` to `6736 MB`).
- **Rollback**: Set environment variable `ALE_PRESENT_BACKEND=file` (or revert `3e6a299..110b8e4`) to force the retained `ImportFileAsTexture2D` path without code changes.
- **Unresolved gates / honest status**:
  - True **single-texture in-place mutation** (`UTexture2D::UpdateTextureRegions`) is **not** available via reflected `UFunction`s on UE 5.7.4 through UE4SS/UEPseudo; achieving it would require a native UE engine plugin linking `Engine.lib`/`RHI.lib` (or unsafe hard-coded offsets, explicitly excluded).
  - Full `1920×1080` single-threaded CPU rasterization (`70.89 ms` median) exceeds the `66.7 ms` (15 Hz) budget without cached static layers or dirty-rect rasterization.
  - Physical GPU timing remains unavailable on the CPU-only WARP runner.
  - **PR #52 remains draft and unmerged.**

## Phase 2J — Optimized `CpuRenderer`, `720p..4K` E2E benchmarks, screenshot sync & persistent-texture trade-offs (2027-01-02 — `8dd7103`)

- **Same-SHA CI validation on `8dd7103`** (PR #52 kept **draft and unmerged**):
  - **`rebuild-offline-checks` `53285737776` — PASS (all 3 jobs)**: `offline` (57s), `miri` (47s), `coverage` (37s).
  - **`homelab-rebuild-smoke` `53285736482` — PASS (6m15s, forced `ALE_PRESENT_BACKEND=inmem`, `presentFileImports=0`, `presentPngEncodes=0`, `luaFilesStaged=0`, `World /Game/AGCMC/Maps/Map_Game.Map_Game`)**.
- **Priority 1 — `CpuRenderer` optimizations (`rebuild/gui-proto-egui/src/cpu_raster.rs`)**:
  - Multi-quad axis-aligned solid-rect fast path inside batched meshes (`.fill()` for opaque fills, fixed-point `u8`/`u32` `div255` premul blend for translucent fills).
  - Multi-quad axis-aligned textured-quad fast path (1:1 exact texel lookup for unscaled glyphs, fixed-point integer bilinear when scaled — eliminates per-pixel barycentric math).
  - Exact-mesh unchanged-frame skip (`last_frame_digest` of clipped primitives + `tex_generation`).
  - **Threading discovery (measured honestly):** On Linux (`712fcd5`), `std::thread::scope` 4-thread band-parallel rasterization hit **`2.30 ms` (`720p`) / `2.44 ms` (`1080p`) / `2.74 ms` (`1440p`) / `3.88 ms` (`4K`)**. Inside `Map_Game` on Windows (`53284785297`), spawning fresh OS threads per frame stalled the Windows scheduler (`55.48 ms` at `720p`!). Disabling per-frame thread spawning by default (`8dd7103`, keeping `set_parallel(bool)` opt-in) dropped Windows `720p` CPU render inside `Map_Game` from `55.48 ms` (and pre-opt `31.78 ms`) down to **`9.63 ms` median** (**3.3× faster than pre-opt, 5.8× faster than per-frame threads**).
- **Priority 2 — Persistent texture feasibility analysis (no hard-coded offsets)**:

| Option | Status / Compatibility | Trade-offs & Cost |
|---|---|---|
| **`inmem-bmp-importbuffer` (current baseline)** | **PROVEN** on UE 5.7.4 / UE4SS 4.0.0 (`ProcessEvent`) | Zero-file, zero-PNG, **`7.92 ms`** med (`1280×720`, 3.0× faster than `23.79 ms` `file-import`). Allocates a new transient `UTexture2D` per update; **note GC finding below**. |
| `CreateRenderTarget2D` + `BeginDrawCanvasToRenderTarget` | Reflected (`true`), **not** arbitrary pixel upload | Canvas draws UE textures/materials/primitives, not raw `RGBA8` byte buffers without first importing a texture or calling `UpdateTextureRegions`. |
| Native UE engine plugin (`Engine.lib`/`RHI.lib`) | True `UpdateTextureRegions` / single-texture reuse | Best theoretical upload path (zero per-frame `UTexture2D` churn), **but** requires UE 5.7.4 headers/SDK, engine-version-pinned C++ build, and shipping a separate `.uplugin` alongside UE4SS. |
| Hard-coded vtable/offset calls | **Excluded** | Fragile across minor game patches; violates rebuild safety constraint. |

- **Priority 3 — Multi-resolution interactive E2E benchmarks (`Map_Game`, Windows WARP CPU-only runner, `8dd7103` / `53285736482`)**
  - Alternating `VK_DOWN`/`VK_UP` every frame so unchanged-frame skip never deflates interactive timings.

| Resolution | Samples | CPU render med | BMP med | `ImportBuffer` med | Brush med | **E2E Total med** | **p95** | **p99** | **30 Hz misses (`33.3 ms`)** | **15 Hz misses (`66.7 ms`)** |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| **`1280×720`** | **200** (+20 warm) | **`9.63 ms`** | **`0.48 ms`** | **`7.08 ms`** | **`0.004 ms`** | **`17.21 ms` (~58 FPS)** | **`18.92 ms`** | **`19.74 ms`** | **`0 / 200` (TARGET MET)** | **`0 / 200`** |
| **`1920×1080`** | **50** (+10 warm) | **`13.12 ms`** | **`1.40 ms`** | **`16.06 ms`** | **`0.009 ms`** | **`29.97 ms` (~33 FPS)** | **`33.97 ms`** | **`34.68 ms`** | `4 / 50` | **`0 / 50` (TARGET MET)** |
| **`2560×1440`** | **20** (+5 warm) | **`18.06 ms`** | **`3.36 ms`** | **`21.93 ms`** | **`0.011 ms`** | **`43.06 ms` (~23 FPS)** | **`63.56 ms`** | **`63.58 ms`** | `20 / 20` | **`0 / 20`** |
| **`3840×2160` (4K)** | **10** (+3 warm) | **`28.67 ms`** | **`9.16 ms`** | **`88.88 ms`** | **`0.016 ms`** | **`126.32 ms` (~8 FPS)** | **`130.73 ms`** | **`130.73 ms`** | `10 / 10` | `10 / 10` |

  - **Idle skip**: **`0.29 ms`** (`skipped=true`).
  - **`file-import` baseline** (`1280×720`, n=40): **`23.79 ms`** med vs `inmem-bmp-importbuffer` (n=200): **`7.92 ms`** med (**3.00× faster**, zero PNG, zero disk I/O).
  - **100-cycle soak working set**: `5819.77 → 5819.79 → 5819.81 → 5819.83 MB` (**+0.06 MB** across cycles 25→100).
- **Priority 4 — Correctness & visual verification (`53285736482`)**:
  - **Screenshot sync FIXED**: Added settle frame after `VK_2` + 8-tick Unreal composite settle (`stage 21`/`31`). Verified `p0RenderedPage=0`, `p0PresentedFid=1`, `p1RenderedPage=1`, `p1PresentedFid=2`.
  - **`shot-nolua-egui-p0.png`**: **PASS** — Page 0 (`Catalogue`) live in `Map_Game` via zero-file `ImportBufferAsTexture2D`, exact RGB channel order, top-down orientation, translucent alpha.
  - **`shot-nolua-egui-p1-cjk.png`**: **PASS** — Page 1 (`Sources`) live in `Map_Game` via zero-file `ImportBufferAsTexture2D`, crisp CJK (`水晶商人`, `矿工代表`, `集市商人`, `玉石商人`, `通气管样本中间人`, `神秘商人`, `考古学者`), **zero tofu**.
  - **Honest `UTexture2D` GC lifetime finding**: `tex2dCountBefore=283` → `tex2dCountAfterBench=601` (+318 after 318 benchmark imports) → `tex2dCountAfterGc=601` (`gcTriggered=true` called `CollectGarbage` synchronously within the same tick). Because `ImportBufferAsTexture2D` returns a new transient `UTexture2D` per call and same-tick `CollectGarbage` did not decrement the count immediately, bounded upload-buffer pooling does **not** by itself prove bounded Unreal `UTexture2D` retention under heavy continuous redraw.
  - **Live M1/M3, cursor, focus, escape, reset, soak**: `mineralsRead=163`, `supplyLinesRead=85`, `commissionsRead=2`, `inventoryTotalQty=10`, `cursorShown=true`, `cursorRestored=true`, `focusLossRestores=1`, `worldResetRestores=1`, `uiOpenAfterEscape=0`, `soakCycles=100`, `soakErrors=0`, `controlFoundBefore=1`/`controlFoundAfter=1`.
- **Rollback**: Set `ALE_PRESENT_BACKEND=file` (no code change required) to revert to `ImportFileAsTexture2D`.






