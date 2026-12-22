# AleNativePoc — native C++ UE4SS proof of concept

PoC for the actor-destruction surfaces that are inert through UE4SS Lua bindings
(issue #50; feasibility record: `docs/phase-1e-native-cpp-feasibility.md`, merged
`b647e53`). Implements experiments 1–2 of the documented sequence:

1. **Skeleton** — `CppUserModBase` + log + `StaticFindObject` reflection probe,
   executed inside the first game-thread step: proves toolchain, ABI, proxy
   loading, Shipping compatibility.
2. **Destruction test** — spawn ONE **mod-owned** test actor, invoke native
   `Destroy`, verify after a settle window (deferred destruction / GC accounted
   for), then run **100 consecutive mod-owned spawn/destroy cycles counting world
   actors**. Success = zero cumulative mod-owned orphan growth (closes the
   destruction gap of issue #47).

Destruction is restricted to actors this mod spawned (tracked handles only) — no
name-based resolution or destruction of arbitrary world actors. Invalid or
unavailable actor-count measurements are rejected with a recorded reason; dependent
phases abort instead of fabricating verdicts. A fresh baseline is measured
immediately before the lifecycle loop.

Live previews stay gated OFF in production (`ef9190a`) until gemstone visibility
is proven AND cumulative actor growth is eliminated — this PoC exists to remove
that blocker.

## Game-thread architecture (verified from UE4SS source, not guessed)

- `on_update` fires from UE4SS's **event-loop thread** (`UE4SSProgram.cpp`
  `process_events`, ~5 ms sleep) — NOT the game thread. SpawnActor/Destroy must
  not run there; the mod leaves `on_update` deliberately empty.
- `ExecuteInGameThreadAfterFrames(frames, callback)` is registered per Lua mod
  state (`LuaMod.cpp:4676`) and queues the callback on the game thread via the
  engine-tick hook; `LuaMadeSimple::Lua::execute_string` (`LuaMadeSimple.hpp:503`)
  runs it.
- `on_lua_start` hands the mod the Lua states (`CppUserModBase.hpp`);
  `register_function` (`LuaMadeSimple.hpp:513`) installs the native step callable
  from Lua. The mod registers `__ale_native_poc_step` on the first Lua mod start
  event (the production AbyssalEnhanced mod is always enabled in this game) and
  chains frame-delayed steps; every engine touch happens inside the native step
  ON THE GAME THREAD.

## Dependency status (verified 2026-12-22, runner diagnostics runs 51000157608 / 51001702264)

| Piece | State |
|---|---|
| MSVC toolchain (VS 18 Community, MSVC 14.51) + CMake ≥ 3.22 | available on the dev machine |
| RE-UE4SS source (v4.0.x line, UE 5.7 support) | cloneable |
| **UEPseudo** (`deps/first/Unreal` submodule) | accessible from the dev machine with the Epic-linked account (anonymous clones fail "Repository not found"; pinned revision `4efbf90…` confirmed via ls-remote). **Blocked on the CI runner**: `ci-runner` has no `.ssh` directory, no agent, no keys (diagnostics evidence); HTTPS fallback fails without GCM-stored credentials |
| Runner toolchain | **missing**: cmake, vswhere, Windows SDK all NOT FOUND (diagnostics evidence) — installing build tools on the runner needs owner action |
| Installed UE4SS on runner | **v4.0.0, Git SHA #30afe5ff** (UE4SS.log banner) — the PoC must be built against this exact revision for DLL compatibility |
| patternsleuth submodule | public, clones fine |
| Game SDK headers for GCMC classes | generated on the runner via the UE4SS SDK generator (v4.0.0 backend compiled in); engine base types come from UEPseudo |

## Build

```
# RE-UE4SS checked out at v4.0.0 (30afe5ff) with recursive submodules:
git -c url."https://github.com/".insteadOf=git@github.com: clone --recursive https://github.com/UE4SS-RE/RE-UE4SS.git
cd RE-UE4SS && git checkout 30afe5ff && git submodule update --init --recursive

cmake -S native/cpp-poc -B build -DUE4SS_SOURCE=/path/to/RE-UE4SS
cmake --build build --config Game__Shipping__Win64
```

If `UE4SS_SOURCE` is unset, `native/cpp-poc/RE-UE4SS` is used. The configure step
fails with guidance when the tree (or its submodules) are missing.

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

## Unverified surfaces (settled at first compile/run, each logged with its reason)

- `[ASSUMPTION-PSEUDO]` UEPseudo header layout: engine types expected at
  `<Unreal/Engine/Actor.h>` / `<Unreal/Engine/World.h>` (inferred from bundled
  mods' `<Unreal/CoreUObject/UObject/Class.hpp>` mirroring convention).
- `[ASSUMPTION-PSEUDO]` `GWorld` global + `UWorld::GetActorCount()` availability
  in the pseudo headers; negative/unavailable counts are rejected, never guessed.
- `[ASSUMPTION-PSEUDO]` base-class `SpawnActor<AActor>` works without game SDK
  headers; failure logs its reason and aborts the dependent experiment rather
  than guessing a verdict.
- `[ASSUMPTION-PSEUDO]` `IsValid`/`HasAnyFlags` surfaces; flag names per Lua
  harness evidence (RF_BeginDestroyed=0x8000, RF_FinishDestroyed=0x10000).
- Native `Destroy` invocation mechanics (vtable vs name resolution) — the exact
  question experiment 2 exists to answer; raw read-backs are recorded
  unconditionally at immediate and settled points.
- Re-entrant step queuing (`execute_string` from inside a tick callback): queued
  under UE4SS's `m_thread_actions_mutex`; the first run settles it empirically.
- Cycle timings are engine-frame-counted, so WARP pacing drift is visible in the
  evidence, not hidden.

No production `Scripts/` changes ship with this PoC.