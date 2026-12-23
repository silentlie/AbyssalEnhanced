# 07 — Offline game simulation (Phase 1H §10)

A deterministic simulated engine that uses the SAME application interfaces as
production, so lifecycle logic, accounting and UI are verified thousands of times
without launching Unreal Engine. Status: DESIGN — interface shape finalises with
architecture selection (09); the domain model, scenario catalogue and determinism
requirements below are architecture-stable.

## 1. Why simulation-first is a hard requirement

The Phase 1G defects (§3 of the kickoff directive) were all classes of bug a simulator
catches in milliseconds: frame-vs-callback counting, retention ordering, observation
timestamp skew, missed-window misclassification, misleading verdicts. Native execution
costs ~2 h per experiment; simulation costs milliseconds per scenario. The pipeline rule
(06 §1): nothing reaches L4 native testing unless L1–L2 offline verification is green.

## 2. Domain model (stable — from 06 §4 semantic types)

- `FrameCount` vs `CallbackCount` — distinct newtypes; mixing them is a compile error
  (defect #1 made unrepresentable).
- `DurationMs`, scheduled-vs-actual timestamps — monotonic clock abstraction injected
  into the engine (virtual clock in simulation, `steady_clock` in production).
- `ActorId` / `ComponentId` / `WorldId` — opaque IDs; the simulator holds a virtual
  actor registry keyed by these; production holds real engine handles behind the same
  interface.
- `LifecycleState`: `Created | Active | ReleaseRequested | PendingDestruction |
  RemovedFromWorld | Reclaimed | Unobservable` — transitions enforced by functions;
  invalid transitions are errors, never silent (regression scenario #7).
- `MineralId`, `Money` (integer minor units), `LicenceLevel`, `ResourceHandle` —
  catalogue/progression domain types shared by production and simulation.

## 3. Simulated engine capabilities (§10 list)

The simulator implements the production engine-interface trait with a virtual backend:

- Representative gemstone data + inventory + progression + licence/reputation states
  (seeded from the resource registry design in 02; representative fixtures only — no
  proprietary assets).
- Actor creation/destruction with CONFIGURABLE deferred-destruction and GC schedules:
  immediate, N-frame delay, random delay, never-collect (stale-reference stress).
- Invalid references (destroyed-but-held IDs resolving to `Unobservable`), missing
  resources (registry entries that fail to resolve at runtime), world transitions
  (tear-down + rebuild of the virtual world mid-session).
- Variable frame rates (including 0 fps stalls), dropped callbacks, delayed callbacks,
  window resizing events, input event injection, error injection at every engine-call
  boundary (the production adapter's error paths are exercised, not guessed).

## 4. Determinism and replay

- Seeded RNG for all randomized schedules; same seed ⇒ identical scenario trace.
- Virtual clock (no wall-clock reads inside domain logic); integer time units where
  the domain allows.
- Every scenario run emits a structured trace log; failures are reproducible by seed.
- No thread scheduling nondeterminism in domain code: single-threaded core, explicit
  message queue for anything cross-thread (production adapter maps the queue onto the
  game-thread scheduler).

## 5. Same UI offline (§10 mandate)

The production UI implementation renders offline through the same code path: the GUI
layer takes a rendering-backend trait; production binds it to the engine's presentation
surface, the simulator binds it to an offscreen/headless backend that emits screenshots
and pixel assertions. NO separate test-only UI implementation is maintained (§10
explicit requirement). Screenshot checks assert non-empty content regions — the
"empty image regions / false-positive visual comparison" failure mode (regression #9)
is caught by asserting pixels differ from a blank reference, not by file existence.

## 6. Regression scenario catalogue (the nine, from 06 §7)

1. Frame count vs callback count — OBSERVE-style counter must distinguish them; a
   callback-driven "frame" milestone must not be reported as frames.
2. Delayed-destruction accounting — destroy requested ≠ destroyed; four-way tally
   (destroyed/pending/surviving/unobservable) with deferred GC schedules.
3. Incorrect retention ordering — references acquired after destruction must not be
   allowed to masquerade as pre-destruction retention (D-defect regression).
4. Incorrect observation timestamps — window offsets measured from the true request
   instant; stamp skew beyond tolerance fails the scenario.
5. Incorrect missed-window classification — cumulative-count bug regression: windows
   fired on time must not be labelled missed.
6. Stale object references — destroyed actor IDs re-used after destruction resolve to
   Unobservable, never to a live-looking proxy.
7. Invalid lifecycle transitions — every illegal state jump errors at the type level.
8. Misleading CI verdicts — verdict-gate logic: diagnostic results cannot certify
   acceptance; acceptance entries require PASS-ZERO-ORPHAN equivalence.
9. Empty image regions — screenshot assertions reject blank/uniform regions.

## 7. Interface contract tests (§9 L2)

Production adapter and simulated backend implement ONE trait spec; contract tests run
the same scenario suite against both, asserting identical observable outcomes (IDs,
tallies, state sequences). Divergence between the two implementations is a contract
violation and fails CI before any native execution.

## 8. Provisional pending architecture selection (09)

- Exact engine-interface trait shape (depends on A–E choice; e.g. Architecture A's
  C++ adapter surface vs Architecture D's standalone data layer).
- Which rendering backend the offline UI binds to (egui software renderer vs Slint
  software backend vs headless custom) — decided by 04.
- Fixture data seeding source: resource registry (02) representative entries only.

## 9. Status

Design complete for the stable parts. Implementation lands with the §12 prototypes;
the simulation harness is the FIRST code artefact built (it gates everything else per
06 §1).