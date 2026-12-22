# AleNativePoc — native C++ UE4SS proof of concept

PoC for the actor-destruction surfaces that are inert through UE4SS Lua bindings
(issue #50; feasibility record: `docs/phase-1e-native-cpp-feasibility.md`, merged
`b647e53`). Implements experiments 1–2 of the documented sequence:

1. **Skeleton** — `CppUserModBase` + log + `StaticFindObject` reflection probe +
   world bootstrap via the production-proven UEHelpers route, executed inside the
   first game-thread step: proves toolchain, ABI, proxy loading, Shipping
   compatibility.
2. **Destruction test** — spawn ONE **mod-owned** test actor, invoke
   `K2_DestroyActor` (the only destroy surface UEPseudo exposes), verify after a
   settle window (deferred destruction / GC accounted for) via unconditional
   flag read-backs, then run **100 consecutive mod-owned spawn/destroy cycles**.
   The authoritative orphan metric is the mod-owned live counter
   (`spawnedTotal - destroyedConfirmed`); success = zero cumulative growth
   (closes the destruction gap of issue #47).

Destruction is restricted to actors this mod spawned (tracked handles only) — no
name-based resolution or destruction of arbitrary world actors. Unavailable
measurements are rejected with a recorded reason, never fabricated; dependent
phases abort instead of guessing verdicts. A fresh baseline is recorded
immediately before the lifecycle loop.

Live previews stay gated OFF in production (`ef9190a`) until gemstone visibility
is proven AND cumulative actor growth is eliminated — this PoC exists to remove
that blocker.

## Game-thread architecture (verified from UE4SS source, not guessed)

- `on_update` fires from UE4SS's **event-loop thread** (`UE4SSProgram.cpp:1264`
  `fire_update` inside `process_events`, ~5 ms sleep) — NOT the game thread.
  SpawnActor/K2_DestroyActor must not run there; the mod leaves `on_update`
  deliberately empty.
- `ExecuteInGameThreadAfterFrames(frames, callback)` is a **Lua-exposed global**
  per Lua mod state (`LuaMod.cpp:4670+`: overload contract
  `(integer frames, LuaFunction callback) -> integer handle`, guarded by
  `is_engine_tick_hook_available()`); the mod invokes it through
  `LuaMadeSimple::Lua::execute_string` (`LuaMadeSimple.hpp:504`).
- `on_lua_start` hands the mod the Lua states (`CppUserModBase.hpp`);
  `register_function` (`LuaMadeSimple.hpp:513`) installs the native step
  callable from Lua. The mod registers `__ale_native_poc_step` +
  `__ale_native_poc_report_world` on the first Lua mod start event (the
  production AbyssalEnhanced mod is always enabled in this game) and chains
  frame-delayed steps; every engine touch happens inside the native step ON THE
  GAME THREAD.
- **World bootstrap**: no `GWorld` global exists in UEPseudo. The mod mirrors
  the production route (`ale_preview_host.lua:245-253`): a Lua snippet resolves
  `UEHelpers` (global or `require('UEHelpers')` — bundled shared mod,
  `UEHelpers.lua:96`: `PlayerController:GetWorld()` with `GameInstance:GetWorld()`
  fallback), captures the world's full name, and hands it back through the
  registered callback; C++ re-resolves via `StaticFindObject<UWorld*>` so no
  stale proxy is held across steps (`OK:`/`ERR:` payload prefixes separate
  outcomes without heuristics).

## Verified API surface (UEPseudo @ `6f8683f`, pinned by RE-UE4SS v4.0.0/`30afe5ff`)

All paths below were read from the actual checked-out headers — none is a guess:

- Headers are flat PascalCase `.hpp` directly under `include/Unreal/`
  (`AActor.hpp`, `World.hpp`, `UObject.hpp`, `UnrealFlags.hpp`, `Transform.hpp`).
- `class AActor* SpawnActor(UClass*, FTransform const*)` (+ FVector/FRotator
  overload) — `World.hpp`; default-constructed `FTransform` is identity
  (`Transform.hpp:75-76`). No template form, no spawn-parameters argument.
- **No plain `Destroy()` member exists** on UEPseudo's `AActor` — the only
  destroy surface is `K2_DestroyActor() -> void` (`AActor.hpp:56`). Lua-harness
  evidence says it is callable-but-inert through Lua proxies; this experiment
  adjudicates whether the direct C++ call differs.
- `HasAnyFlags(EObjectFlags)` exists (`UObject.hpp:267`); `RF_BeginDestroyed=0x8000`,
  `RF_FinishDestroyed=0x10000` (`UnrealFlags.hpp:59-81`). **`IsValid` is absent**
  from UEPseudo's UObject — recorded as a capability gap, never guessed.
- **No `UWorld::GetActorCount`** and no complete actor collection: the only actor
  accessors are `GetNetworkActorsBase()` (network-replicated actors only —
  explicitly non-authoritative secondary evidence) and metadata getters. World
  scans are avoided entirely (harness evidence: ForEachUObject scans crash the F1
  native viewport on this build). The mod-owned live counter carries the verdict.
- `StaticFindObject<UClass*>(UClass*, UObject*, const CharType*, bool)`
  (`UObjectGlobals.hpp:224`); `TArray::Num()` (`Array.hpp:1214`).

## Dependency status (verified 2026-12-22; runner diagnostics runs 51000157608 / 51001702264)

| Piece | State |
|---|---|
| MSVC toolchain (VS 18 Community, MSVC 14.51.36231) + CMake 3.29.2 | available on the dev machine; configure proven (NMake Makefiles, Release) |
| RE-UE4SS source at **v4.0.0 = `30afe5ff`** | fetched locally; configure banner confirms `UE4SS Version: 4.0.0.0.0 (30afe5ff)` — exact match with the runner's installed UE4SS (ABI compatible by construction) |
| **UEPseudo** (`deps/first/Unreal`) | fetched locally at the v4.0.0 pin `6f8683f` (PDBs-595) using the Epic-linked account's HTTPS credentials; anonymous clones fail "Repository not found". **Still blocked on the CI runner**: `ci-runner` has no `.ssh` dir, no agent, no keys; HTTPS fallback fails without GCM-stored credentials |
| Runner toolchain | **missing**: cmake, vswhere, Windows SDK all NOT FOUND (diagnostics evidence) — installing build tools on the runner needs owner action |
| Installed UE4SS on runner | **v4.0.0, Git SHA #30afe5ff** (UE4SS.log banner) — the build pin matches exactly |
| patternsleuth submodule | public; clones fine (SSH URLs need an insteadOf rewrite — see Build) |
| iconfontcppheaders (imgui FetchContent dep) | public HTTPS clone works, but the generated gitupdate script's submodule step fails against the bundled git 2.56.1 ("cannot be used without a working tree") even on a valid fresh clone — worked around with `FETCHCONTENT_SOURCE_DIR_ICONFONTCPPHEADERS` pointing at the already-cloned tree |
| Game SDK headers for GCMC classes | generated on the runner via the UE4SS SDK generator (v4.0.0 backend compiled in); engine base types come from UEPseudo |

## Build (proven locally 2026-12-22)

```bat
:: 1. RE-UE4SS at v4.0.0 with recursive submodules. Submodule URLs are SSH;
::    rewrite them to HTTPS via inherited GIT_CONFIG_* env vars (a plain
::    -c/url.insteadOf does NOT propagate to submodule clone processes):
cd RE-UE4SS
git checkout v4.0.0
set GIT_TERMINAL_PROMPT=0
set GIT_CONFIG_COUNT=1
set GIT_CONFIG_KEY_0=url.https://github.com/.insteadOf
set GIT_CONFIG_VALUE_0=git@github.com:
git submodule update --init --recursive

:: 2. Configure inside the MSVC environment (no cl/nmake in PATH otherwise).
::    The iconfontcppheaders override skips the broken populate step (see table).
call "C:\Program Files\Microsoft Visual Studio\18\Community\VC\Auxiliary\Build\vcvars64.bat"
cmake -S native/cpp-poc -B build -G "NMake Makefiles" -DCMAKE_BUILD_TYPE=Release ^
  -DUE4SS_SOURCE=C:/path/to/RE-UE4SS ^
  -DFETCHCONTENT_SOURCE_DIR_ICONFONTCPPHEADERS=C:/path/to/build/_deps/iconfontcppheaders-src

:: 3. Build only the PoC target (+ transitive UE4SS deps):
cmake --build build --target AleNativePoc
```

If `UE4SS_SOURCE` is unset, `native/cpp-poc/RE-UE4SS` is used. The configure step
fails with guidance when the tree (or its submodules) are missing. Note: the
monorepo's VS-style `Game__Shipping__Win64` configuration does not apply under
NMake (single-config generator); Release is used and the runtime UE4SS.dll on the
runner provides the Shipping ABI — same source revision, so exports match.

## Deploy (manual for the PoC; CI integration comes after the first green run)

1. Copy the built DLL as `main.dll` into
   `<game>/Binaries/Win64/ue4ss/Mods/AleNativePoc/dlls/`.
2. Enable it in `mods.txt` (`AleNativePoc : 1`).
3. Launch the game with the **crash dumper enabled** — UE4SS issue #1450 reports
   a Shipping-build access violation under heavy UObject create/destroy churn
   (different engine version/game than ours, same workload shape).
4. Evidence lands in `UE4SS.log` as `[AleNativePoc]:` lines; the homelab harness
   captures logs into run artifacts like every other native probe. Harness
   save-restoration and process cleanup are untouched by this mod.

## Open items (settled at first compile/run, each logged with its reason)

- Compile-time: `lua.get<std::string>` payload extraction, `STR`/`FString` macro
  availability, `GetNetworkActorsBase().Num()` — first build adjudicates.
- Runtime: EngineTick hook availability on this Shipping build
  (`is_engine_tick_hook_available()` guards `ExecuteInGameThreadAfterFrames`;
  `UE4SSRuntime::IsEngineTickAvailable()` records the state).
- Re-entrant step queuing (`execute_string` from inside a tick callback): queued
  under UE4SS's `m_thread_actions_mutex`; the first run settles it empirically.
- Whether `K2_DestroyActor` behaves differently as a direct C++ UFunction call
  than through Lua proxies — the exact question experiment 2 exists to answer;
  raw read-backs are recorded unconditionally at immediate and settled points.
- Cycle timings are engine-frame-counted, so WARP pacing drift is visible in the
  evidence, not hidden.

No production `Scripts/` changes ship with this PoC.
