# 06 — Verification strategy (Phase 1H §9)

Primary motivation: coding agents must detect mistakes BEFORE expensive native game
execution. Layered automated verification, strongest checks first, cheapest first.

Status: STRATEGY SKELETON + MEASURED BASELINES. Tooling scaffolding (xtask, semantic
types, simulation harness) lands with the §12 prototypes once architecture selection
(09) narrows the stack. Every number below is measured on this machine, not claimed.

## 1. Layered pipeline

| Layer | Checks | Budget target (provisional, §9) |
|---|---|---|
| L1 fast | fmt, `cargo check`, clippy `-D warnings`, unit tests | quick verify < 30 s |
| L2 offline full | contract tests, deterministic simulated-engine tests (§10), config + resource-registry validation, proptest suites | full verify < 120 s |
| L3 native build | `cargo xtask build-native` (cross-compile adapter + app for Game__Shipping__Win64) | not budgeted yet |
| L4 native test | `cargo xtask test-native` on the runner (WARP), gated behind L1–L2 green | not budgeted yet |

Targets are PROVISIONAL until benchmarked against the real dependency graph (§9:
"benchmark these targets rather than claiming them without evidence").

## 2. Measured warm-build baselines (2026-12-23, this machine)

Toolchain: cargo/rustc/clippy **1.100.1** stable-x86_64-pc-windows-msvc; nightly MSVC
toolchain present. Minimal two-function crate with one unit test, warm (incremental)
builds:

- `cargo check`: **100 ms**
- `cargo build`: **438 ms**
- `cargo test`: **2,215 ms** (includes test-harness compilation)
- `cargo clippy`: **488 ms**

Interpretation: the <30 s quick / <120 s full targets have large headroom even after
adding a realistic dependency graph and hundreds of tests; re-benchmark at prototype
time with the real crate layout and record the numbers here. Methodology: time the
second-and-later (warm) invocation; cold builds are not the iteration path.

**Re-benchmark (2026-12-24, M1 workspace: core+sim+bridge+gui+gem-proto+xtask, 59
tests, warm):** `cargo xtask verify --quick` = **4,722 ms** (budget 30,000); full
`cargo xtask verify` = **5,583 ms** (budget 120,000) including sim S1–S7, two preview
renders, asset validation and cbindgen freshness. The dominant stage is the first
preview render after a gui-crate change (~18 s cold release link); steady-state warm
iterations stay in single-digit seconds. Budgets are enforced by xtask itself
(`[xtask] full total … ms (budget …)`), so an over-budget run fails the gate.

## 3. Tool inventory (measured availability)

| Tool | Status | Action |
|---|---|---|
| rustfmt / cargo fmt | present | use as-is |
| clippy | present (component) | `-D warnings` gate |
| cargo nextest | **MISSING** | `cargo install cargo-nextest` at prototype time |
| cargo-deny | **MISSING** | `cargo install cargo-deny` (license/bans/advisories) |
| cargo-llvm-cov | **MISSING** | `cargo install cargo-llvm-cov` |
| miri | **MISSING** (nightly component absent) | `rustup component add miri --toolchain nightly`; FFI-heavy code only |
| proptest | crate dep | add to dev-dependencies |
| clang-tidy | not checked yet | for unavoidable C++ adapter code (§9) |
| PowerShell ScriptAnalyzer | not checked yet | for CI scripts (§9) |

## 4. Semantic types (compile-time confusion prevention, §9)

Newtype wrappers — distinct types, no accidental interchange, `Debug/Clone/PartialEq/
Serialize` derived, zero-cost (transparent):

- `FrameCount(u64)` vs `CallbackCount(u64)` — the Phase 1G defect #1 (frame counter
  counted callbacks) is exactly this class of bug; the type system must make it
  unrepresentable.
- `DurationMs(u64)` monotonic durations; `Timestamp` for scheduled-vs-actual logging.
- `ActorId(i32)` / `ComponentId(i32)` / `WorldId` — engine handles are opaque IDs,
  never raw pointers in application code.
- `ResourceHandle` — registry-backed; resolves to asset path at runtime only.
- `Money(i64 minor units)` — game currency; no float money anywhere.
- `MineralId(String)` — catalogue keys (`MI_<gem>` convention from the legacy mod).
- `LicenceLevel`, `ReputationScore` — progression domain types.
- `LifecycleState` enum: `Created | Active | ReleaseRequested | PendingDestruction |
  RemovedFromWorld | Reclaimed | Unobservable` (§9 list verbatim) — transitions are
  enforced by functions on the enum, invalid transitions are compile errors or
  `Result`s, never silent.

## 5. Unsafe policy (§9)

- `unsafe` restricted to audited interoperability modules (the C ABI adapter boundary).
- No unmanaged Unreal pointers escape into normal application code; the adapter's
  public surface is owned/sanitized types (IDs, slices, strings).
- Every `unsafe` block carries a one-line safety comment; clippy `deny(unsafe_op_in_
  unsafe_functions)` plus a review checklist in CI.

## 6. xtask command set (§9, provisional)

```
cargo xtask verify --quick    # L1
cargo xtask verify --full     # L2
cargo xtask simulate          # deterministic simulated-engine scenarios (§10)
cargo xtask screenshots       # offline rendered screenshots (GUI prototype path)
cargo xtask build-native      # L3 cross-compile
cargo xtask test-native       # L4 runner-gated native tests
```

Scaffold lands with the prototypes; xtask is a plain Rust bin crate (no new framework
dependency — matches §2 minimal-dependencies).

## 7. Regression tests for known Phase 1G defects (§10 mandate)

The simulation harness MUST include these regression scenarios (each maps to a
confirmed legacy defect or discovered failure mode):

1. Frame count vs callback count (defect #1 — OBSERVE counter semantics).
2. Delayed-destruction accounting (destroy requested ≠ destroyed; four-way tally).
3. Incorrect retention ordering (defect #3 — references acquired after destruction).
4. Incorrect observation timestamps (defect #4 — final-destroy stamp skew).
5. Incorrect missed-window classification (defect #5 — cumulative-count bug).
6. Stale object references (cross-verb capture proxies from Phase 1C history).
7. Invalid lifecycle transitions (LifecycleState enum enforcement).
8. Misleading CI verdicts (verdict-gate logic: diagnostic vs acceptance separation).
9. Empty image regions / false-positive visual comparisons (screenshot checks must
   assert non-empty content, not just file existence).

## 8. Open items

- Install nextest/deny/llvm-cov/miri at prototype time; record versions here.
- Benchmark quick/full targets against the real crate graph; update §2 with numbers.
- clang-tidy + ScriptAnalyzer availability check for CI script hygiene.