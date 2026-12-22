# AleNativePoc — native C++ UE4SS proof of concept

PoC for the actor-destruction surfaces that are inert through UE4SS Lua bindings
(issue #50; feasibility record: `docs/phase-1e-native-cpp-feasibility.md`, merged
`b647e53`). Implements experiments 1–2 of the documented sequence:

1. **Skeleton** — `CppUserModBase` + log + `StaticFindObject` probe in
   `on_unreal_init`: proves toolchain, ABI, proxy loading, Shipping compatibility.
2. **Destruction test** — resolve a named target actor natively (path written by
   the harness into `destroy-target.txt`), invoke `Destroy`, poll after a settle
   window, then run **100 spawn/destroy cycles counting world actors**. Success =
   orphan delta stays flat (closes the destruction gap of issue #47).

Live previews stay gated OFF in production (`ef9190a`) until gemstone visibility
is proven AND cumulative actor growth is eliminated — this PoC exists to remove
that blocker.

## Dependency status (verified 2026-12-22)

| Piece | State |
|---|---|
| MSVC toolchain (VS 18 Community, MSVC 14.51) + CMake ≥ 3.22 | available locally |
| RE-UE4SS source (v4.0.x line, UE 5.7 support) | cloneable |
| **UEPseudo** (`deps/first/Unreal` submodule) | **BLOCKED — private/Epic-gated; anonymous HTTPS clone returns "Repository not found"** |
| patternsleuth submodule | public, clones fine |
| Game SDK headers for GCMC classes | generated on the runner via the UE4SS SDK generator (v4.0.0 backend compiled in); engine base types come from UEPseudo |

To unblock: fetch RE-UE4SS with `git submodule update --init --recursive` using an
Epic-linked GitHub account (or use an existing dev checkout on the homelab runner).

## Build

```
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
   captures logs into run artifacts like every other native probe.

For the destruction test, the harness (or a manual step) writes the target actor's
full name to `ue4ss/Mods/AleNativePoc/destroy-target.txt` before launching; the mod
reads candidate relative paths and logs which resolved. Without the file, the
destruction test is recorded as skipped (outcome code -2) and the churn runs
standalone — a recorded skip, never a silent pass.

## Unverified surfaces (settled at first compile/run, each logged with its reason)

- `[ASSUMPTION]` UEPseudo header layout: engine types expected at
  `<Unreal/Engine/Actor.h>` / `<Unreal/Engine/World.h>` (inferred from bundled
  mods' `<Unreal/CoreUObject/UObject/Class.hpp>` mirroring convention).
- `[ASSUMPTION]` `UWorld::GetActorCount()` availability in the pseudo headers.
- `[ASSUMPTION]` base-class `SpawnActor<AActor>` works without game SDK headers;
  failure logs its reason and aborts churn rather than guessing a verdict.
- `Destroy` invocation mechanics (vtable vs name resolution) — the exact question
  experiment 2 exists to answer; flag semantics (0x8000 begin / 0x10000 finish)
  mirror the Lua harness and are re-polled per build.
- `on_update` tick pacing (frames-per-second on this build) — cycle timings are
  frame-counted and logged, so pacing drift is visible in the evidence, not hidden.

No production `Scripts/` changes ship with this PoC.