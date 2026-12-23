# 03 — Rust ↔ UE4SS interop feasibility (Phase 1H §6)

Status: INVESTIGATION RECORD. Every external claim cites a primary source (upstream
repo, official docs, or crates.io); every in-repo claim cites a file/commit readable on
the checked-out branches. Items that could not be verified are marked **UNVERIFIED**
and collected in §9 (Open questions) with the evidence that would resolve them.
No results are invented; unavailable measurements are recorded as unavailable.

Target stack (from `docs/rebuild/00-status.md` and the homelab workflows):
Abyssal Lapidary (project GCMC), **UE 5.7.4 Shipping** (`GCMC-Win64-Shipping.exe`,
runner label `ue574`), **UE4SS 4.0.0** (superproject pin `30afe5ff`; runner's installed
UE4SS reports `v4.0.0 - Git SHA #30afe5ff` per the Phase 1E README), Windows x64,
self-hosted CI with WARP software rendering. Deployment model: one DLL copied to
`ue4ss\Mods\<ModName>\dlls\main.dll`, enabled in `mods.txt`, loaded by UE4SS as a cppmod
— no source distribution, no Epic launcher integration.

---

## 1. Executive summary

**Recommendation: Architecture A** — a Rust core compiled as a `staticlib` behind a
minimal, handwritten C++ UE4SS adapter (cppmod), with the boundary surface hardened by
`cbindgen`-generated headers (the cheap, maintained half of Architecture B).

The deciding evidence is in this repo, not on the internet:

1. **UE4SS itself already ships exactly this shape.** The `patternsleuth_bind` crate
   (`deps/first/patternsleuth_bind`, `crate-type = ["staticlib"]`) is a Rust library
   linked into `UE4SS.dll` via Corrosion, and UE4SS's C++ calls into it across a
   handwritten `extern "C"` surface (`ps_scan`) at init time
   (`deps/first/Unreal/src/UnrealInitializer.cpp:581,622`). This is production-proven
   Rust↔C++ interop inside the exact UE4SS version we deploy against.
2. **Our own Phase 1E PoC proved the full chain on this game build**: a cppmod DLL
   built with MSVC 14.51 + CMake 3.29.2 + rustc/cargo 1.100.1 (stable), linking
   UE4SS (which embeds the Rust staticlib), loading in-game under Shipping/WARP, and
   running world bootstrap + actor spawn/destroy experiments
   (`native/cpp-poc/README.md` on `phase-1e/cpp-poc`, build proven at commit `7f877be`,
   `BUILD_EXIT=0`).
3. **No maintained Rust↔UE4SS integration crate exists.** Surveyed candidates (§5)
   are either engine-source plugins (rusteal — incompatible with a shipped title
   without source access), self-declared AI-generated code with no verifiable
   maintenance (ueforge/modforge), or dormant experiments (unreal_rs). The boundary
   must be ours; the question is only how thin and how generated.

Architecture C (direct Rust↔UE4SS without a C++ adapter) is not maintainable: the
only `extern "C"` surface UE4SS exposes to mods is `start_mod`/`uninstall_mod`
(verified in `UE4SS/src/Mod/CppMod.cpp:52-53`); everything else is C++-mangled API.
Architecture D (standalone overlay) fails the product's seamless-in-game-integration
requirement and the visual-quality gate for in-world presentation. Architecture E
(modern C++ baseline) passes every gate today — the PoC proves it — but forfeits the
rebuild's core priorities (Rust-first, compile-time ownership guarantees); it is
retained as fallback and as a source of proven patterns (`accounting.h`, SDK
`LayoutAsserts`).

---

## 2. In-repo proof points (primary evidence, verified locally)

All paths below were read on `phase-1e/cpp-poc` (via `git show`) and in the local
scratch tree `C:\Users\The-Silent-Lie\AppData\Local\hermes\cache\scratch\ue4ss-build`
(a checkout of RE-UE4SS; `UE4SS/generated_src/version.cache` reads `4.0.0.0.0` —
locally confirmed; the `30afe5ff` SHA pin is attested by the Phase 1E README's
configure banner, not independently re-verified in the scratch tree, which carries no
`.git`).

### 2.1 The Rust staticlib precedent: `patternsleuth_bind`

- `deps/first/patternsleuth_bind/Cargo.toml`: `crate-type = ["staticlib"]`,
  edition 2021; depends on the `patternsleuth` workspace crate, whose root
  `Cargo.toml` sets `edition = "2024"` → the dependency graph requires rustc ≥ 1.85
  (README: "proven with stable 1.100.1"). `patternsleuth/rust-toolchain.toml` pins
  nightly, but per the README Corrosion does not honour it outside the submodule
  directory, so the proven build used **stable**.
- C ABI surface (`deps/first/patternsleuth_bind/src/lib.rs`):
  `#[no_mangle] pub extern "C" fn ps_scan(ctx: &PsCtx, results: &mut PsScanResults) -> bool`
  with `#[repr(C)]` structs (`PsCtx`, `PsScanConfig`, `PsScanResults`, `PsEngineVersion`)
  and a log callback typed `extern "C" fn(*const u16)` (UTF-16, NUL-terminated —
  `lib.rs` `LogLevel::log` encodes via `encode_utf16().chain([0])`). Resolved engine
  addresses are returned as bare `u64`s in `PsScanResults`; no ownership crosses the
  boundary.
- C++ side (`deps/first/Unreal/src/UnrealInitializer.cpp:578-582`): declares
  `extern "C" { bool ps_scan(PsCtx& ctx, PsScanResults& results); }` and calls it in a
  retry loop with a timeout, passing five logging closures converted to raw fn
  pointers.
- Build wiring (`deps/third/corrosion/CMakeLists.txt`): Corrosion is fetched from
  **`UE4SS-RE/corrosion`** (a fork of corrosion-rs/corrosion) pinned at
  `GIT_TAG 52844733e14f095c947577627e367ee5f6458af7`, with an in-source TODO to
  return to upstream once an issue is fixed; `corrosion_import_crate(MANIFEST_PATH
  .../patternsleuth_bind/Cargo.toml)`. `UE4SS/CMakeLists.txt:157` links
  `patternsleuth_bind` into the `UE4SS` target PUBLIC — i.e. the Rust code is baked
  into `UE4SS.dll`, and every cppmod inherits it through its `UE4SS` link.

**What this proves:** a Rust staticlib with a handwritten `extern "C"` + `repr(C)`
boundary compiles, links, and runs inside the UE4SS 4.0.0 chain on this machine —
with one documented MSVC gotcha (§7.16: Rust std's `WaitOnAddress`/`WakeByAddress*`
references needed `mincore.lib` from Windows SDK 10.0.26100.0, LNK1120 ×3 without
it).

### 2.2 The cppmod chain PoC (`phase-1e/cpp-poc:native/cpp-poc`)

- `CMakeLists.txt`: `add_subdirectory(${UE4SS_SOURCE})` + `add_library(AleNativePoc
  SHARED src/dllmain.cpp)` + `target_link_libraries(AleNativePoc PRIVATE UE4SS)`.
  Configured with explicit triplet `Game__Shipping__Win64` (required — otherwise
  `Build.hpp` raises C1189, README), NMake Makefiles, MSVC environment.
- `src/dllmain.cpp`: exports `start_mod`/`uninstall_mod` via
  `#define MOD_EXPORT __declspec(dllexport)`; `on_update` deliberately empty because
  it fires on UE4SS's event-loop thread, not the game thread (header comment;
  corroborated by `UE4SS/src/UE4SSProgram.cpp:1263` `fire_update` inside
  `process_events`). Engine work is chained through `ExecuteInGameThreadAfterFrames`
  invoked via `LuaMadeSimple::Lua::execute_string`, with native steps registered by
  `register_function` — every engine touch happens on the game thread.
- `src/accounting.h`: pure value-type lifecycle records keyed by captured full name;
  **no raw `AActor*` held across a settle window**; five-state classification
  (`Spawned/DestroyedVerified/PendingDestruction/Surviving/Unobservable`); explicitly
  "Independently offline-testable (tests/accounting_test.cpp)". This is the ownership
  pattern Architecture A would port to Rust.
- Toolchain proven 2026-12-22 (commit `7f877be`, `BUILD_EXIT=0`): MSVC 14.51.36231
  (VS 18 Community), CMake 3.29.2, rustc/cargo 1.100.1 stable, Windows SDK
  10.0.26100.0; `UE4SS.dll` links under `/LTCG /WHOLEARCHIVE`; `AleNativePoc.dll`
  produced as PE32+ x86-64 (README "Verified result").
- What was proven at runtime: DLL load/init, reflection probe (`StaticFindObject`),
  world bootstrap via the UEHelpers route, single-actor spawn + `K2_DestroyActor`,
  and 100-cycle churn with mod-owned accounting (README experiments 1–2; baseline run
  `51276202063` PASS-ZERO-ORPHAN in Map_Game per `00-status.md`). **UNVERIFIED for
  this build:** whether native `K2_DestroyActor` differs from the Lua-proxy path —
  that adjudication lives in Phase 1G run `51331124327` (in progress at kickoff;
  artifacts not yet retrieved).

### 2.3 UEPseudo headers (scratch tree, present and inspected)

The scratch tree contains `deps/first/Unreal` (UEPseudo) with flat PascalCase headers
directly under `include/Unreal/`. Verified in place:

- `AActor.hpp`: `K2_DestroyActor() -> void` is the only destroy surface (no plain
  `Destroy()` member); `VTableLayoutMap` exists; `BeginPlay/EndPlay/TickInternal`
  static `Function` members.
- `World.hpp:21-22`: `SpawnActor(UClass*, FVector const*, FRotator const*)` and
  `SpawnActor(UClass*, FTransform const*)`. No template form, no spawn-params arg.
- `UObject.hpp`: `HasAnyFlags(EObjectFlags)` (:267), `GetName()/GetFullName()` return
  `StringType` (:237/:336). **`IsValid` is absent** — grep over the header confirms
  no `IsValid` member (matches README's recorded capability gap).
- `UObjectGlobals.hpp:224`: `StaticFindObject<UClass*>(UClass*, UObject*, const
  CharType*, bool)`.
- `Hooks/Hooks.hpp` (UEPseudo hook API, `RC_UE_API`, reachable from cppmods through
  the `UE4SS` link): `RegisterEngineTickPreCallback/PostCallback` (:251-252),
  `RegisterProcessEventPre/PostCallback`, `RegisterStaticConstructObject*Callback`,
  `BeginPlay/EndPlay/AActorTick/GameViewportClientTick/LoadMap` callbacks, all
  returning `GlobalCallbackId` for unregistration; `InvokeProcessEventWithoutDetour`
  with documented throw-on-unavailable semantics.
- `UE4SSRuntime.hpp`: `IsEngineTickAvailable()`, `IsProcessEventAvailable()`,
  `IsFUObjectHashTablesAvailable()` — runtime guards for AOB-scan success.

### 2.4 UE4SS mod lifecycle (scratch tree, `UE4SS/src/Mod/CppMod.cpp`)

- Load: `LoadLibraryExW(path, NULL, LOAD_LIBRARY_SEARCH_DLL_LOAD_DIR |
  LOAD_LIBRARY_SEARCH_DEFAULT_DIRS)` (:42) after `AddDllDirectory` on the mod's
  `dlls/` folder (:41) — sibling DLLs in `dlls/` resolve (relevant to a cdylib
  companion, §7.15); `GetProcAddress` for `start_mod`/`uninstall_mod` (:52-53);
  missing exports → `FreeLibrary` + mod marked uninstalled.
- Start: `m_start_mod_func()` wrapped in `try/catch(std::exception& e)` (:67-90) —
  the engine-side exception boundary a Rust adapter must respect (§7.6/§7.7).
- Unload: `uninstall_mod(mod)` then `FreeLibrary` + `RemoveDllDirectory` in
  `~CppMod` (:231-238).
- `CppUserModBase.hpp`: virtual lifecycle (`on_update`, `on_unreal_init`,
  `on_ui_init`, `on_program_start`, `on_lua_start`/`on_lua_stop` with deprecated
  overloads, `on_cpp_mods_loaded`), `ModIntendedSDKVersion` field, GUI tab support,
  and an explicit warning: *"C++ mods … will break if UE4SS and the mod don't use the
  same C Runtime library version … including … Debug/Release"* — the CRT-compatibility
  constraint (§7.16).
- `UE4SSProgram.hpp`: `queue_event` (event-loop thread work, :276),
  `register_keydown_event` (:300-308), `add_gui_tab`/`remove_gui_tab` (:266-267),
  `get_current_imgui_context` (:268), SDK/USMAP/JMAP generation entry points
  (:258-260).

### 2.5 CI deployment precedent (`phase-1e/cpp-poc:.github/workflows/homelab-poc-runtime.yml`)

DLL + script bundle transferred as private Release assets, **SHA-256 verified before
install** (mismatch aborts), copied to `Mods/AleNativePoc/dlls/main.dll`, `mods.txt`
appended byte-exact (`"<name> : 1"`), backed up and restored in an `if: always()`
step; fresh game process per matrix entry. This is the deployment pipeline any
Architecture A/B artifact must fit unchanged.

---

## 3. Architecture analysis

Gate names are directive §13: **VQ** acceptable visual quality, **SEI** safe engine
integration, **RO** reliable resource ownership, **AOT** practical automated offline
testing, **MI** maintainable interoperability, **VD** viable deployment.

### 3.1 Architecture A — Rust application + minimal handwritten C++ UE4SS adapter

**Mechanism.** A Rust crate (domain logic, catalogue, lifecycle accounting, simulation
core) builds as a `staticlib` with a narrow `extern "C"`/`repr(C)` surface modeled
directly on `patternsleuth_bind`. A thin C++ cppmod (a few hundred lines, shaped like
`AleNativePoc`) implements `CppUserModBase`, exports `start_mod`/`uninstall_mod`, owns
all UE4SS/UEPseudo contact (world bootstrap, hooks, spawn/destroy, capture), and calls
Rust across the boundary with sanitized data: opaque IDs (`ActorId(i32)` per
`06-verification-strategy.md` §4), names as UTF-16 pointers, results as value structs.
Engine handles never cross into Rust as pointers; Rust never dereferences engine
memory. Build options, both proven in-repo shapes: (a) Corrosion-import the Rust crate
inside the RE-UE4SS-source build exactly like `patternsleuth_bind`; (b) build the
staticlib with plain `cargo build --release` and link it in the mod's CMake as an
imported library (the PoC's CMake already proves plain-CMake cppmod builds).

**Proof points.** §2.1 (Rust staticlib inside UE4SS 4.0.0, production path), §2.2
(full chain built and run on this game), §2.4 (lifecycle + exception boundary known),
§2.5 (deployment pipeline exists). The `accounting.h` value-record pattern is a
direct blueprint for the Rust side's ownership model.

**Risks.**
- Handwritten ABI drift: nothing compile-time checks that the C++ declarations match
  the Rust signatures. Mitigation: `cbindgen`-generated header from the Rust side
  (maintained, §5) committed to the repo + a CI check that regeneration is a no-op;
  `repr(C)` + fixed-width integers only (patternsleuth precedent).
- Panic containment mandatory: `extern "C"` boundaries abort on panic unless caught
  (std docs, §7.7); every adapter entry point wraps `catch_unwind` and returns a
  status code.
- CRT/config coupling: the `CppUserModBase.hpp` warning (§7.16); Rust MSVC target
  defaults to dynamic CRT (RFC 1721, §5), matching UE4SS's MSVC build — but Debug vs
  Release mismatch breaks mods, so CI must pin the same runtime config as UE4SS.
- The adapter is C++: it inherits every C++ risk (the reason for E's existence) but
  stays small enough that `06` §5's unsafe policy + clang-tidy can police it.

**Gate mapping.** VQ: pass (UI path unchanged — imgui tab via `add_gui_tab`/
`UE4SS_ENABLE_IMGUI`, or deferred to doc 04; A does not constrain it). SEI: pass —
proven chain (§2.2), exception boundary handled (§7.6). RO: pass — Rust owns domain
data; engine handles are re-resolved opaque IDs, never cached pointers (`accounting.h`
pattern). AOT: pass — the Rust core is testable with zero game process (L1/L2 of
`06` §1); only the thin adapter needs the runner. MI: pass with cbindgen hardening —
surface is small, generated-header-checked, and isolated in one audited module
(`06` §5). VD: pass — single `main.dll` (staticlib folds Rust in), fits the existing
workflow byte-for-byte.

### 3.2 Architecture B — Rust + automatically generated bindings + minimal handwritten interop

**Mechanism.** Same shape as A, but the boundary is tool-generated: `cbindgen` emits
the C++-side header from Rust's `extern "C"` exports; optionally `cxx` bridges richer
types; optionally `autocxx`/`bindgen` generate Rust bindings *from* UEPseudo headers so
Rust calls the engine directly.

**Reality check against primary sources.**
- `cbindgen` 0.29.4 (2026-06-09, mozilla/cbindgen, used by Firefox) — maintained, and
  it solves exactly the A-drift problem for the Rust→C++ direction. **Adopt.**
- `autocxx`: google/autocxx is **ARCHIVED** — repo banner: "Autocxx is no longer
  maintained by Google… consider supporting an actively maintained fork, such as
  Choochmeque/autocxx" (github.com/google/autocxx). The fork's latest release 0.32.0
  published 2026-12-15 — weeks old, 16 stars. Betting the rebuild's engine boundary on
  it is unjustified. **UNVERIFIED:** whether bindgen/autocxx can even consume UEPseudo
  headers — they are C++20-concepts-heavy, template-laden, and use custom macros
  (`UE_BEGIN_NATIVE_FUNCTION_BODY`, `push_macro("ensure")`, observed in
  `Hooks.hpp`/`BPMacros.hpp`); UE4SS maintains its own SDK generator precisely because
  generic tools cannot express UE reflection types (v4.0.0 release notes). No evidence
  bindgen output would be usable; not tested here.
- `cxx` 1.0.206 (2026-12-10, MSRV 1.88) — maintained, but it is *not* a header
  consumer: the bridge signatures are handwritten on both sides (its own docs say the
  C++ section "we need the signatures written out"), and it does not ingest arbitrary
  C++ headers. It adds value only if the A-boundary grows rich shared types; for a
  narrow ID/status-code surface it is overhead over plain `repr(C)`.

**Verdict.** B collapses to "A + cbindgen-generated headers" for the Rust→C++
direction. The auto-generation direction (Rust calling UEPseudo) is not viable with
maintained tooling today. **Recommendation: fold cbindgen into A; reject the
autocxx/bindgen-from-UEPseudo variant.**

**Gate mapping.** Same as A; MI improves (generated header = drift check in CI).
Added risk: dependence on a young autocxx fork if the full variant were chosen —
another reason to reject it.

### 3.3 Architecture C — direct Rust integration with UE4SS where maintainable

**Mechanism.** Rust calls UE4SS/UEPseudo APIs directly via FFI, with no C++ adapter
layer between the Rust app and the engine boundary.

**Why it fails.** UE4SS's C++ API has no stable C ABI: the only `extern "C"` exports
a mod DLL must provide are `start_mod`/`uninstall_mod` (verified
`CppMod.cpp:52-53`); everything else — `CppUserModBase` virtuals, `Output::send`,
UEPseudo's templated `StaticFindObject`, `std::function`-based hook callbacks — is
C++-mangled, template-dependent, exception-using API that Rust cannot link without
 replicating MSVC name mangling and C++ object layout by hand. The one place a pure-Rust
call into UE4SS works today is `patternsleuth_bind`'s `ps_scan` — and note that it
works *because* UE4SS's C++ side declares the matching `extern "C"` prototype; the C++
declaration is the adapter, however small. No maintained crate bridges UE4SS (§5).
"Where maintainable" reduces to: narrow `extern "C"` pockets (which is Architecture
A's boundary by another name) plus per-release hand-maintenance of mangled-symbol
declarations — unmaintainable across UE4SS upgrades (v4.0.0 alone lists breaking
C++ API changes: `FSoftObjectPath`, `FSoftObjectPtr`, `FText` member removals).

**Gate mapping.** SEI: fail (hand-replicated C++ ABI is the opposite of safe engine
integration). RO: fail (Rust would hold raw engine pointers/layouts). AOT: impaired
(Rust coupled to engine ABI cannot be tested offline against real headers). MI: fail.
VD: pass trivially (same DLL shape). **Rejected.**

### 3.4 Architecture D — independent Rust application/overlay, no mandatory UE4SS

**Mechanism.** A standalone Rust process (or injected overlay window) that renders its
own UI and obtains game data out-of-process: save-file parsing, memory reading via
signature scanning (patternsleuth-style), or nothing at all.

**Pros (real).** Zero UE4SS ABI coupling; 100% Rust; fully offline-testable; immune
to UE4SS release churn; simplest possible deployment story for a *tool*.

**Cons (decisive for this product).** The deliverable is an in-game
workshop/catalogue mod (§2 priorities: seamless game integration, extensive
game-resource reuse, in-world gemstone presentation via the existing SceneCapture
pipeline — `docs/phase-1e-native-cpp-feasibility.md` §B/§C). An external process
cannot: touch the live world (spawn/destroy/capture actors), integrate input with the
game's UI, or render into the game's capture pipeline. VQ for in-world presentation
fails by construction. Out-of-process memory reading of a Shipping UE build is fragile
(signatures shift per patch; `UE4SS_Signatures` overrides exist precisely because AOBS
break — observed in `patternsleuth_bind`'s warning strings), and GCMC save-format
parsing would be new reverse engineering (**UNVERIFIED**: whether GCMC saves are even
plaintext-GVAS-parseable; `uesave` 0.7.1 exists for GVAS but no evidence about this
game's saves). Anti-cheat is moot (GCMC single-player/offline, per Phase 1E doc) but
irrelevant to the cons above.

**Gate mapping.** VQ: fail in-world (overlay ≠ in-world capture pipeline). SEI: n/a→
fail (no engine integration to be safe). RO: pass out-of-process (trivially). AOT:
pass (best of all architectures). MI: pass (no FFI). VD: pass (standalone exe).
**Rejected as the mod; viable only as auxiliary tooling** (e.g., an offline catalogue
viewer or save inspector sharing the Rust core with A — which is itself an argument
for A's crate layout: keep the core UE4SS-free so D-style tools can reuse it).

### 3.5 Architecture E — modern C++ with strict static verification (comparative baseline)

**Mechanism.** Everything in C++ like the PoC: UEPseudo + generated SDK headers with
compile-time `LayoutAsserts.hpp` verification (v4.0.0 release notes), clang-tidy,
sanitizers, value-record accounting.

**Assessment.** This is the *proven* path — the PoC built, loaded, and ran on this
exact stack (§2.2), and UE4SS's C++ API is first-class and documented
(docs.ue4ss.com "Creating a C++ mod"). It passes all six gates today. But it forfeits
the rebuild's stated priorities (`00-status.md` §strategic context): Rust-first where
technically practical, compile-time correctness/ownership guarantees (the Phase 1G
defects were largely type-confusion class — `06` §4 semantic types exist to make them
unrepresentable, which C++ cannot do), and the measured fast-iteration baselines
(`06` §2: cargo check 100 ms). C++ in this chain also means heavier builds (full
UE4SS-source configure per change) and no borrow-checker defense at the boundary.

**Gate mapping.** VQ/SEI/RO/AOT/MI/VD: all pass (PoC-proven). **Retained as fallback
if A's boundary proves unstable in prototypes (§12 of the directive), and as a source
of portable patterns**: `accounting.h` lifecycle records, SDK `LayoutAsserts`,
verdict-gate discipline, crash-dumper-always-on policy.

### 3.6 Gate matrix (summary)

| Gate | A | B(=A+cbindgen) | C | D | E |
|---|---|---|---|---|---|
| VQ acceptable visual quality | pass* | pass* | pass* | **fail in-world** | pass |
| SEI safe engine integration | pass | pass | **fail** | fail (n/a) | pass |
| RO reliable resource ownership | pass | pass | **fail** | pass | pass |
| AOT practical automated offline testing | pass | pass | impaired | pass (best) | pass |
| MI maintainable interoperability | pass (needs cbindgen) | pass (strongest) | **fail** | pass | pass |
| VD viable deployment | pass (1 DLL) | pass (1 DLL) | pass | pass (exe) | pass |

\* VQ is constrained by doc 04 (GUI framework, WARP) regardless of architecture; A/B/C/E
do not change that constraint, D changes the product surface itself.

---

## 4. Mandatory-gate notes per architecture (detail for §13)

- **A/B — VQ:** UI stays on the UE4SS imgui path (`CppUserModBase::GUITabs`,
  `UE4SSProgram::add_gui_tab`, `on_ui_init` + `UE4SS_ENABLE_IMGUI` per v4.0.0 release
  notes) or whatever doc 04 selects; the Rust core is UI-agnostic. In-world gemstone
  presentation reuses the proven SceneCapture2D/RT path (Phase 1E §B/§C).
- **A/B — SEI:** engine contact confined to the C++ adapter; exception boundary is
  `CppMod::start_mod`'s try/catch (verified); Rust panics contained via
  `catch_unwind` at every entry (§7.7); game-thread discipline via EngineTick hook or
  the PoC's proven `ExecuteInGameThreadAfterFrames` route (§7.2).
- **A/B — RO:** Rust owns domain state; engine objects referenced only by opaque IDs
  re-resolved per step (`accounting.h` precedent, §2.2); no `UObject*` cached across
  ticks (Phase 1E doc §A rule).
- **A/B — AOT:** L1/L2 of `06` run entirely offline against the Rust core + simulated
  engine (§10 of `07-offline-simulation.md`); L3/L4 need the runner as today. The
  adapter itself is testable only natively — keep it thin so this stays cheap.
- **A/B — MI:** one audited FFI module (`06` §5 unsafe policy), cbindgen-generated
  header with a CI no-drift check, `repr(C)` + fixed-width types only.
- **A/B — VD:** single `main.dll` + `mods.txt` entry; existing SHA-256-gated workflow
  applies unchanged (§2.5).

---

## 5. Technology survey (primary-source citations, maintenance verified)

| Tech | Version / status (verified) | Role here | Verdict for us |
|---|---|---|---|
| Rust `staticlib` / `cdylib` | Cargo Book "Cargo Targets": crate types `staticlib`, `cdylib` documented (doc.rust-lang.org/cargo/reference/cargo-targets.html) | Build shapes for the Rust core | **staticlib** (single-DLL deployment, patternsleuth precedent); cdylib viable via `AddDllDirectory` (§7.15) but adds an artifact |
| `extern "C"` stable C ABI | Rust std docs: `extern "C"` functions auto-catch panics → abort; `"C-unwind"` for exception-crossing (doc.rust-lang.org/std/panic/fn.catch_unwind.html) | The boundary ABI | **Use**, with `catch_unwind` wrappers |
| cbindgen | 0.29.4, published 2026-06-09, mozilla/cbindgen, MPL-2.0, used by Firefox (crates.io/crates/cbindgen; github releases) | Generates C++ header from Rust `extern "C"` exports | **Adopt** (the B half that works) |
| cxx | 1.0.206, published 2026-12-10, MSRV 1.88, dtolnay/cxx (crates.io/crates/cxx; cxx.rs) | Safe Rust↔C++ bridge, handwritten both sides | Optional later; not needed for a narrow ID/status surface |
| bindgen | 0.73.2, published 2026-09-08, rust-lang org (crates.io/crates/bindgen) | C/C++ header → Rust bindings | **Not viable against UEPseudo** (concepts/templates/macros; untested — UNVERIFIED); UE4SS ships its own SDK generator for this reason |
| autocxx | google/autocxx **ARCHIVED** ("no longer maintained by Google", repo banner; issue #1507); fork Choochmeque/autocxx 0.32.0 published 2026-12-15 (crates.io/crates/autocxx) | Header-driven Rust bindings | **Reject** (archived upstream; fork weeks old) |
| Corrosion | corrosion-rs/corrosion v0.6.1 (github releases); **UE4SS uses its own fork** `UE4SS-RE/corrosion` pinned `52844733` with a TODO to return upstream (verified `deps/third/CMakeLists.txt`) | Cargo↔CMake integration | Use the same mechanism UE4SS uses (fork pin), or plain cargo + imported-lib link (§2.2 shape b) |
| MSVC CRT linkage | RFC 1721: `x86_64-pc-windows-msvc` defaults to **dynamic** CRT; `+crt-static` opt-in (rust-lang.github.io/rfcs/1721-crt-static.html; rustc target spec `windows_msvc.rs`: `crt_static_respected: true`) | Runtime compatibility with UE4SS | Dynamic default matches UE4SS's MSVC build; honor the `CppUserModBase.hpp` CRT/config warning (§7.16) |
| rusteal | github.com/viniciusmorgado/rusteal, crates.io 0.9.0 (2026-10-16): "Rust bindings for Unreal Engine 5.8"; README: *"Early Stage… not ready for production use"*; requires engine source + UHT exporter plugin | Rust↔UE game/plugin dev | **Incompatible**: needs engine source access; we ship against a shipped title (Phase 1E doc: engine-side plugin "requires source access… not available") |
| ueforge / modforge | github.com/abix-/modforge (created 2026-05, 1 star): self-described *"Vibecoded. This repository is AI-generated under human direction"*; claims a "UE5 and UE4SS binding layer" in Rust | Rust↔UE4SS mods | **UNVERIFIED / do not depend on**: no evidence of UE4SS 4.0.0 compatibility or maintenance; quality unverifiable from primary sources |
| unreal_rs | github.com/ProjectKML/unreal_rs (created 2024-10, 2 stars, minimal README) | Rust↔UE5 bindings | Dormant experiment; not maintained for our purposes |
| patternsleuth | UE4SS-RE repo; Rust signature scanner **inside** UE4SS; workspace edition 2024, `rust-toolchain.toml` pins nightly (verified scratch tree) | Proof of Rust-in-UE4SS; AOB resolution at runtime | Precedent, not a dependency for us (UE4SS links it itself) |
| uesave / uasset / unreal_asset | crates.io: uesave 0.7.1 (updated 2026-03), uasset 0.6.0 (2025-06), unreal_asset 0.1.16 (2023) | Save/asset parsing in pure Rust | Relevant only to Architecture D tooling and offline tests; GCMC format applicability **UNVERIFIED** |

**Bottom line:** there is no maintained off-the-shelf Rust↔UE4SS bridge. The
maintained pieces that exist (cbindgen, Corrosion, cxx) cover the *boundary mechanics*,
not the engine API. The engine-API half must be handwritten C++ against UEPseudo —
which is precisely Architecture A's adapter, and precisely what UE4SS itself does with
patternsleuth_bind.

---

## 6. Topic-by-topic investigation

Numbering matches the directive §6 list. "Evidence" marks in-repo items verified on
the checked-out trees; external claims carry their citation inline.

### 6.1 Module loading and unloading
UE4SS loads cppmods with `LoadLibraryExW` (search flags include the mod's own `dlls/`
dir, after `AddDllDirectory`), resolves `start_mod`/`uninstall_mod` by name, and
frees the library on `~CppMod` (verified `CppMod.cpp:42,52-53,231-238`). A Rust
staticlib adds no load/unload surface of its own — it is baked into the DLL. v4.0.0
also allows the mod *name* as the main DLL name (release notes #1313) and moved the
install layout to a `ue4ss\` subfolder (release notes) — both already reflected in our
workflow paths (`ue4ss\Mods\<Mod>\dlls\main.dll`, §2.5). Unload semantics:
`uninstall_mod(mod)` is called before `FreeLibrary`; any Rust-side threads/mappings
must be quiesced inside `uninstall_mod` (design requirement for A).

### 6.2 Game-thread scheduling without Lua
Two verified routes exist; the PoC used the second because it was proven first:
1. **UEPseudo hook API** (preferred for the rebuild): `RegisterEngineTickPreCallback/
   PostCallback` (`Hooks.hpp:251-252`, `RC_UE_API`, reachable via the `UE4SS` link),
   guarded at runtime by `UE4SSRuntime::IsEngineTickAvailable()` (verified
   `UE4SSRuntime.hpp`; the flag reflects AOB-scan success — availability on *this*
   Shipping build is an open item recorded in the PoC README, still **UNVERIFIED**
   empirically). Also available: ProcessEvent, BeginPlay/EndPlay, AActorTick,
   GameViewportClientTick, LoadMap callbacks.
2. **Lua-exposed `ExecuteInGameThreadAfterFrames`** invoked through
   `LuaMadeSimple::Lua::execute_string` (PoC route; registration at
   `LuaMod.cpp:4669+`, guarded by `is_engine_tick_hook_available()`, queued under
   `m_thread_actions_mutex`). Works today but keeps a Lua dependency in the loop; the
   rebuild should prefer (1) with (2) as fallback.
`on_update` fires on the event-loop thread (~5 ms sleep in `process_events`,
`UE4SSProgram.cpp:1263`) — never do engine work there (PoC header comment; verified).
`UE4SSProgram::queue_event` (:276) marshals work onto the event-loop thread for
non-engine tasks.

### 6.3 Unreal reflection
No Rust-side reflection exists. The verified surfaces are C++: `StaticFindObject<...>`
(`UObjectGlobals.hpp:224`), `HasAnyFlags` (`UObject.hpp:267`), flag constants
(`RF_BeginDestroyed=0x8000`, `RF_FinishDestroyed=0x10000`, `UnrealFlags.hpp` per PoC
README), and UE4SS's SDK generator, which emits memory-accurate headers for reflected
classes with compile-time (`LayoutAsserts.hpp`) or runtime (`RuntimeSDKTest.hpp`)
verification and opaque stand-ins for unsupported types (v4.0.0 release notes;
generator backend compiled in since v4.0.0). For Architecture A the adapter consumes
reflection in C++ and passes only sanitized results (IDs, names, flags) to Rust.

### 6.4 UObject lifetime management
Verified rules: destruction is latent (GC-deferred; Phase 1E doc §A citing Epic
docs); `IsValid` does not exist on UEPseudo's UObject (§2.3 — capability gap, recorded
never guessed); the authoritative removal evidence is name-table purge or
begin/finish-destroyed flags on a re-resolved object (`accounting.h` `VerifyResult`);
never cache raw `UObject*` across ticks (Phase 1E doc §A). GC elimination settings can
mask destruction success (Phase 1E doc §A, citing Epic KB ePKR) — check before
concluding leak fixes. For Rust: engine objects are referenced only by opaque IDs +
full-name re-resolution; the `LifecycleState` enum of `06` §4 makes invalid transitions
compile errors.

### 6.5 World transitions
The PoC bootstraps the world via the production UEHelpers route (Lua snippet resolves
`PlayerController:GetWorld()` with `GameInstance:GetWorld()` fallback, captures the
world's full name, C++ re-resolves via `StaticFindObject<UWorld*>` — PoC README, no
stale proxy held across steps). A `LoadMap` hook callback exists in UEPseudo
(`Hooks.hpp` deprecated-signatures region, verified present) for detecting transitions.
Design for A: treat every world reference as per-step re-resolved; world identity
gating already exists in the CI workflow ("world-identity gating", workflow header).
**UNVERIFIED:** transition behavior under this game's travel flow — resolvable by a
runner experiment mirroring the PoC's bootstrap with a map travel.

### 6.6 Engine exception boundaries
`CppMod::start_mod` wraps the mod construction in `try/catch(std::exception&)`
(verified `CppMod.cpp:67-90`); hook APIs document throw-on-unavailable semantics
(`InvokeProcessEventWithoutDetour`, `Hooks.hpp`). Consequence for Rust: C++ exceptions
must never unwind *into* Rust frames — the boundary stays `extern "C"` (no unwind), and
Rust→C++ calls that may throw are wrapped in C++ try/catch inside the adapter. Per std
docs, unwinding a foreign (C++) exception into Rust via `"C-unwind"` has *unspecified*
behavior (abort or opaque `Err`) — so `"C-unwind"` is not a safety net here; keep
`extern "C"` and catch in C++.

### 6.7 Rust panic containment
Std docs (verified): an `extern "C"` function that panics is automatically caught and
**aborts the process**; `catch_unwind` gives graceful handling but "is not guaranteed
to catch all panics" (abort-style panics escape). Policy for A: every exported Rust
fn and every callback the adapter installs wraps `catch_unwind<AssertUnwindSafe>` and
returns a status code + logged reason (evidence culture: "recorded, not a silent
failure", PoC); domain logic returns `Result` everywhere (§2 priorities). The
patternsleuth precedent confirms the shape: `ps_scan` maps internal errors to `false`
+ warnings rather than panicking across the boundary (verified `lib.rs`).

### 6.8 Thread safety
Verified threading facts: event-loop thread vs game thread distinction (§6.2);
Lua-state operations serialized under `LuaMod::m_thread_actions_mutex` (verified
`LuaMod.cpp` multiple sites); re-entrant step queuing from inside a tick callback is
guarded by that mutex (PoC README open item — "settled empirically" on first run).
For Rust: engine-touching code runs only inside game-thread callbacks; the Rust core
itself may be multi-threaded (domain work, IO) but communicates with the adapter
through queued value messages, never shared mutable engine state. `Send`/`Sync`
boundaries audited in the one FFI module (`06` §5).

### 6.9 Callback lifetime
Patterns verified in-repo: Rust log callbacks are bare `extern "C" fn(*const u16)`
fn pointers — no captures (`patternsleuth_bind/src/lib.rs:43`); the PoC notes
"LuaFunction is a raw function pointer (no captures allowed)" (`dllmain.cpp` PoCState);
UE4SS hook callbacks return `GlobalCallbackId` for explicit unregistration
(`Hooks.hpp`). Rules for A: callbacks are fn pointers or `repr(C)` data-carrying
structs; never store Rust closures with captures across the boundary; unregister hooks
in `uninstall_mod` before the DLL is freed (§6.1). UE4SS v4.0.0 fixed a dangling-string
use-after-free class in its intern pool (#1271, release notes) — a reminder that
callback-held strings need explicit lifetime rules; our boundary copies strings by
value (UTF-16 buffers owned by the caller for the call's duration).

### 6.10 ABI versioning
Verified constraints: mods must be built against the same UE4SS version they run on
(PoC README "ABI pinning"; `ModIntendedSDKVersion` field exists in
`CppUserModBase.hpp`); v4.0.0 lists breaking C++ API changes (`FSoftObjectPath`,
`FSoftObjectPtr`, `FText` member removals, `FTransform` ctor change) — every UE4SS
upgrade forces a rebuild + review cycle. Our Rust boundary is insulated from this by
construction: `repr(C)` + fixed-width integers + status codes carry no C++ layout
assumptions (patternsleuth precedent). The C++ adapter absorbs UE4SS churn; the Rust
core does not change when UE4SS does.

### 6.11 Ownership across FFI
The verified patternsleuth contract: C++ passes `&PsCtx`/`&mut PsScanResults` (both
sides agree on layout via `repr(C)`); Rust writes plain `u64` addresses into the
results struct; **nothing is allocated by one side and freed by the other**. Rules for
A (matching `06` §5): C++ owns engine memory; Rust owns domain memory; transfers are
value copies or IDs; any future heap transfer gets explicit paired alloc/free exports
(never cross-runtime free — CRT coupling, §7.16). `accounting.h`'s "value records, no
pointers across windows" is the in-repo precedent to port.

### 6.12 Resource and string conversion
Verified: UE-side strings are `StringType` (wchar on Windows; `STR(x)` = `L##x`,
`StringType.hpp:24` per PoC README); `FString` has **no** fmt wchar formatter (C2079
evidence, PoC README) so log args pass `const wchar_t*`/`std::wstring`; Rust side uses
`*const u16` UTF-16 NUL-terminated buffers (`patternsleuth_bind` encodes with
`encode_utf16().chain([0])`, verified). Convention for A: UTF-16 everywhere across the
boundary (matches UE `TCHAR` on Windows); Rust converts at its edge (`String` ↔
`Vec<u16>`), C++ never parses Rust-internal encodings. Registered-callback argument
reads are stack-position based (`is_string()`/`get_string() -> std::string_view`,
`LuaMadeSimple.hpp`; no indexed `get<T>` — C2039 evidence, PoC README) if the Lua
route is used.

### 6.13 Input handling
Verified API: `UE4SSProgram::register_keydown_event(Input::Key, callback, ...)`
(`UE4SSProgram.hpp:300-308`) and the v4.0.0-added `CppUserModBase::register_keydown_
event` (fixes hot-reload duplication, release notes #446); `get_all_input_events`;
`deps/first/Input` module exists in-tree. For A: the adapter registers key events and
forwards plain key/modifier data to Rust via the FFI surface; Rust decides actions.
Gamepad/viewport input beyond keydown is **UNVERIFIED** — resolvable by reading
`deps/first/Input` headers if the UI needs it (doc 04 territory).

### 6.14 Graphics integration
The proven in-world path is UE4SS-side: SceneCapture2D rigs + render targets via
UEPseudo/generated SDK structs (Phase 1E doc §B/§C: `USceneCaptureComponent::
ShowOnlyActors`, `PRM_USE_SHOW_ONLY_LIST`, `UTextureRenderTarget2D::ClearColor` as a
plain writable `UPROPERTY`; pixel-level writes via `UpdateTexture2D` alpha override);
the PoC's E4 experiment mirrors the production capture lifecycle. CI renders under
WARP (`d3d10warp.dll` asserted loaded in `homelab-native-smoke.yml`; `-AllowSoftware-
Rendering -d3d11` launch args) — all graphics work must stay WARP-compatible
(`00-status.md`: WARP is the critical constraint). Rust-side graphics (a standalone
renderer for D, or a Rust GUI for doc 04) is out of scope here and constrained by the
same WARP fact; UE4SS's own imgui context is available via `on_ui_init` +
`UE4SS_ENABLE_IMGUI` and `get_current_imgui_context()` (verified
`UE4SSProgram.hpp:268`).

### 6.15 Deployment simplicity
Single-artifact deployment is proven: one `main.dll` (+ optional sibling DLLs resolved
via `AddDllDirectory`/`LOAD_LIBRARY_SEARCH_DLL_LOAD_DIR`, verified `CppMod.cpp:41-42`)
copied to `ue4ss\Mods\<Mod>\dlls\`, one `mods.txt` line; the existing workflow adds
SHA-256 gating, backup/restore, and fresh-process-per-entry (§2.5). staticlib keeps it
at one file; cdylib would add a second artifact that must ship alongside and match
ABI — avoid unless a dependency forces dynamic linking. No Epic launcher, no source
distribution, no installer logic beyond the workflow.

### 6.16 Compatibility across game updates and MSVC/runtime
- **Game/UE4SS updates:** UE4SS 4.0.0 explicitly "Added support for UE Version 5.7"
  (release notes, published 2026-11-12) — our stack is covered by the pinned version.
  Engine-function resolution is AOB/pattern-based at runtime (patternsleuth; override
  files via `UE4SS_Signatures/<name>` — verified in its warning strings), so patch-day
  signature drift is handled by UE4SS + override files, not by us; but the **mod
  rebuilds per UE4SS release** (ABI pinning, §6.10) and breaking C++ API changes are
  enumerated per release (v4.0.0 notes) — budget a review cycle per upgrade.
- **MSVC ABI/runtime:** Rust MSVC target defaults to dynamic CRT (RFC 1721 + target
  spec, §5); UE4SS builds with MSVC (our proven toolchain: MSVC 14.51.36231). The
  `CppUserModBase.hpp` warning requires matching CRT *version* and Debug/Release
  config between UE4SS and the mod — CI must pin one config. Known link gotcha (proven
  workaround, PoC README): Rust std references `WaitOnAddress`/`WakeByAddress*`
  (Win8.1+ sync APIs) that the default SDK lib set does not export → LNK1120 ×3; fixed
  by copying `mincore.lib` from Windows SDK 10.0.26100.0 `um/x64` to a space-free path
  and passing it as a linker flag. The rebuild's build script must replicate this.
  `/LTCG /WHOLEARCHIVE` is used for the UE4SS.dll link (README) — irrelevant to the
  mod DLL itself but part of the proven build recipe.

---

## 7. Recommendation (with evidence)

**Adopt Architecture A** (Rust `staticlib` core + minimal handwritten C++ cppmod
adapter), **hardened with cbindgen-generated headers** (the only maintained,
problem-solving half of B). Evidence chain:

1. The exact boundary shape (Rust staticlib, `extern "C"` + `repr(C)`, fn-pointer
   callbacks, u64 addresses, status-code returns) is already production-proven inside
   UE4SS 4.0.0 by `patternsleuth_bind` (§2.1) — we are not inventing an interop model.
2. The exact delivery chain (cargo/rustc 1.100.1 stable → Corrosion/CMake → MSVC
   14.51 → cppmod DLL → `mods.txt` → in-game load under Shipping/WARP on GCMC 5.7.4)
   is already proven end-to-end by the Phase 1E PoC at commit `7f877be` (§2.2), with
   one documented, worked-around MSVC link gotcha (§6.16).
3. Every alternative fails a mandatory gate or a stated priority: C fails SEI/RO/MI
   (§3.3); D fails VQ-in-world and the product's integration requirement (§3.4); E
   passes gates but forfeits Rust-first/compile-time-correctness priorities that the
   rebuild exists to achieve (§3.5); full B depends on an archived upstream and a
   weeks-old fork (§3.2, §5).
4. The ownership/lifecycle discipline the rebuild needs (value records, no cached
   engine pointers, five-state lifecycle, offline-testable accounting) has a direct
   in-repo precedent in `accounting.h` (§2.2) that ports to Rust semantic types
   (`06` §4) without redesign.

**Prototype sequence for §12 (smallest first, each independently falsifiable):**
1. Cargo staticlib crate + cbindgen header + C++ adapter exporting `start_mod`/
   `uninstall_mod`, logging through the boundary — proves build wiring (Corrosion or
   imported-lib) and panic containment on this toolchain. Reuse the PoC's proven
   configure recipe (triplet, MSVC env, `mincore.lib`).
2. Adapter resolves world via the UEHelpers route and calls a Rust function that
   returns a sanitized world-identity record — proves the data-flow direction
   (engine→Rust) and string conversion (§6.12).
3. Rust-owned lifecycle accounting (port of `accounting.h`) driven by spawn/destroy
   experiments already designed in the PoC — proves RO and AOT against the existing
   harness; runs natively only where the engine is touched.
Stop at the first failure and record the reason (PoC evidence culture).

**Fallback:** if prototype 1–2 destabilizes, E is a fully proven path (§3.5) — the
PoC code and its CI workflow remain valid, and A's Rust core can still be reused
behind a larger C++ surface.

---

## 8. What was skipped / not checked (ponytail note)

- Did **not** run any builds or game processes; all runtime claims rest on recorded
  PoC/CI evidence, re-read from the branch, not re-executed.
- Did **not** test bindgen/autocxx/cxx against UEPseudo headers (marked UNVERIFIED);
  the rejection of the auto-generation direction rests on archived-upstream status and
  header complexity observed in-tree, not on a failed experiment.
- Did **not** verify ueforge/modforge functionality beyond its self-description.

## 9. Open questions (with resolving evidence)

| # | Question | Resolving evidence |
|---|---|---|
| 1 | Does native `K2_DestroyActor` differ from the Lua-proxy path on this build? | Phase 1G run `51331124327` artifacts (in progress at kickoff; retrieve + tag per `00-status.md`) |
| 2 | Is the EngineTick hook available on this Shipping build (`IsEngineTickAvailable`)? | PoC README open item; one runner run records `UE4SSRuntime::IsEngineTickAvailable()` state |
| 3 | Can bindgen/autocxx consume UEPseudo headers at all? | A spike: run bindgen over `deps/first/Unreal/include/Unreal/*.hpp`; expected failure mode = concepts/templates/macros (untested) |
| 4 | Does ueforge actually work against UE4SS 4.0.0? | Clone + build attempt; currently zero primary evidence beyond its README claims |
| 5 | Are GCMC saves parseable for D-style tooling (uesave/GVAS)? | Inspect a save file's magic/structure; no game content committed (§5/§15 of directive) |
| 6 | World-travel behavior for re-resolution strategy (§6.5) | Runner experiment: bootstrap → travel → re-resolve, mirroring PoC E1 |
| 7 | Exact Corrosion fork issue blocking the return to upstream corrosion | `UE4SS-RE/corrosion` repo issues + the TODO in `deps/third/CMakeLists.txt` |
| 8 | Scratch-tree SHA equals `30afe5ff`? | version.cache confirms `4.0.0.0.0` locally; SHA attested by PoC README configure banner only — re-verify when a git checkout is available |

## 10. Sources

In-repo (read via `git show phase-1e/cpp-poc:…` / scratch tree, verified 2026-12-24):
`native/cpp-poc/{README.md,CMakeLists.txt,src/dllmain.cpp,src/accounting.h}`;
`docs/phase-1e-native-cpp-feasibility.md` (merged at `b647e53`);
`.github/workflows/homelab-poc-runtime.yml`, `homelab-native-smoke.yml`;
scratch `ue4ss-build`: `UE4SS/src/Mod/CppMod.cpp`, `UE4SS/include/Mod/CppUserModBase.hpp`,
`UE4SS/include/UE4SSProgram.hpp`, `UE4SS/include/UE4SSRuntime.hpp`,
`UE4SS/src/Mod/LuaMod.cpp`, `UE4SS/src/UE4SSProgram.cpp`, `UE4SS/CMakeLists.txt`,
`deps/third/CMakeLists.txt`, `deps/third/corrosion/CMakeLists.txt`,
`deps/first/patternsleuth_bind/{Cargo.toml,src/lib.rs,CMakeLists.txt}`,
`deps/first/patternsleuth/{Cargo.toml,rust-toolchain.toml}`,
`deps/first/Unreal/src/UnrealInitializer.cpp`,
`deps/first/Unreal/include/Unreal/{AActor,World,UObject,UObjectGlobals,UnrealFlags}.hpp`,
`deps/first/Unreal/include/Unreal/Hooks/Hooks.hpp`.

External (primary):
- UE4SS v4.0.0 release notes — https://github.com/UE4SS-RE/RE-UE4SS/releases/tag/v4.0.0
  (published 2026-11-12; UE 5.7 support; SDK generator + LayoutAsserts; breaking C++
  API changes; #1313 mod-name DLL; #446 keydown fix; #1271 intern-pool UAF fix)
- UE4SS C++ mod guides — https://docs.ue4ss.com/guides/creating-a-c%2B%2B-mod.html ,
  https://docs.ue4ss.com/guides/installing-a-c%2B%2B-mod.html
- cbindgen 0.29.4 — https://crates.io/crates/cbindgen , https://github.com/mozilla/cbindgen/releases
- cxx 1.0.206 — https://crates.io/crates/cxx , https://cxx.rs
- bindgen 0.73.2 — https://crates.io/crates/bindgen , https://github.com/rust-lang/rust-bindgen/releases
- autocxx archived — https://github.com/google/autocxx (banner: "no longer maintained
  by Google", issue #1507); fork — https://github.com/Choochmeque/autocxx ,
  https://crates.io/crates/autocxx (0.32.0, 2026-12-15)
- Corrosion — https://github.com/corrosion-rs/corrosion/releases (v0.6.1);
  UE4SS fork pin verified in `deps/third/CMakeLists.txt` (`UE4SS-RE/corrosion`,
  `52844733…`, TODO comment)
- Rust crate types — https://doc.rust-lang.org/cargo/reference/cargo-targets.html
- Panic/FFI semantics — https://doc.rust-lang.org/std/panic/fn.catch_unwind.html
- CRT linkage — https://rust-lang.github.io/rfcs/1721-crt-static.html ; rustc target
  spec `windows_msvc.rs` (dynamic CRT default, `crt_static_respected`)
- rusteal — https://github.com/viniciusmorgado/rusteal ("not ready for production
  use"; engine-source plugin model), https://crates.io/crates/rusteal (0.9.0)
- modforge/ueforge — https://github.com/abix-/modforge (self-described AI-generated)
- unreal_rs — https://github.com/ProjectKML/unreal_rs
- uesave/uasset/unreal_asset — https://crates.io/crates/uesave ,
  https://crates.io/crates/uasset , https://crates.io/crates/unreal_asset

Cross-references: `docs/rebuild/00-status.md` (this doc's status row),
`06-verification-strategy.md` (§4 semantic types, §5 unsafe policy),
`07-offline-simulation.md` (AOT gate), Phase 1E feasibility record (merged `b647e53`).