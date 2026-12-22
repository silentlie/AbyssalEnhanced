# Phase 1E — native C++ UE4SS module: feasibility investigation

**Status:** investigation record (no code ships with it). Sources verified against
the live pages on 2026-12-22; every claim below is either sourced, measured by our
own harness, or explicitly marked UNVERIFIED.

Target stack: Abyssal Lapidary (GCMC), **UE 5.7.4 Shipping**, Windows, **UE4SS
4.0.0** (Lua today). The four broken surfaces are measured in
`docs/phase-1d-capture-isolation.md` (PR #46) and tracked for destruction in
issue #47.

## Stack facts (verified)

- UE4SS v4.0.0 (released 2026-11-12) explicitly lists "Added support for UE Version
  5.7" and finalises its C++ API ("Finalize C++ API"; C++ mods load early and gate
  game start until `start_mod` finishes). Source:
  https://github.com/UE4SS-RE/RE-UE4SS/releases
- C++ mods are a documented first-class feature: build a DLL exporting
  `start_mod`/`uninstall_mod`, place at `Mods/<Mod>/dlls/main.dll`, enable in
  `mods.txt`. Docs: https://docs.ue4ss.com/guides/installing-a-c%2B%2B-mod.html ,
  https://docs.ue4ss.com/guides/creating-a-c++-mod.html ,
  https://docs.ue4ss.com/cpp-api.html (status: incomplete, version 4.0.0).
- The SDK generator emits memory-accurate C++ headers for reflected classes with
  compile-time (`LayoutAsserts.hpp`) or runtime (`RuntimeSDKTest.hpp`) verification;
  unsupported types become correctly sized opaque stand-ins instead of aborting the
  dump (v4.0.0 release notes). A `.jmap` dumper also records approximate vtable
  layouts. This is the mechanism by which C++ mods reach real engine objects without
  linking engine code — they run against UEPseudo headers + generated SDK structs and
  resolve functions by name/vtable.
- Toolchain: CMake ≥ 3.22 + Ninja/MSVC, `Game__Shipping__Win64` config, Epic-linked
  GitHub account for the UEPseudo submodule, mod built against the same UE4SS version
  it runs on (ABI pinning).

## A. Actor registration & destruction — feasible, highest-confidence target

- `AActor::Destroy()` marks `RF_PendingKill`, removes from the level, defers memory
  free to GC; destruction is latent (end of tick), so verify flags after a frame or
  two. Sources:
  https://dev.epicgames.com/documentation/en-us/unreal-engine/unreal-engine-actor-lifecycle ,
  https://dev.epicgames.com/documentation/en-us/unreal-engine/API/Runtime/Engine/AActor/Destroy
- Our Lua symptom ("callable but inert, zero destruction flags", measured run
  50653198981) is consistent with Lua operating on proxy/trivial objects rather than
  the real UObject; a native module holds real pointers. **UNVERIFIED for this game**
  until tested — this hypothesis is experiment 1 below.
- Caveats:
  - **GC elimination:** if `gc.GarbageEliminationEnabled=false`, `Destroy()` alone
    will not free actors while strong references exist — null your own references.
    Check this setting before concluding leak-fix success. Source:
    https://dev.epicgames.com/community/learning/knowledge-base/ePKR/unreal-engine-garbage-collector-internals
  - **Shipping-build crash history:** UE4SS issue
    [#1450](https://github.com/UE4SS-RE/RE-UE4SS/issues/1450) reports
    EXCEPTION_ACCESS_VIOLATION inside `UE4SS.dll` during heavy UObject create/destroy
    on a **UE 5.4 Shipping** game (ACE COMBAT 8), reproducible with all Lua mods
    disabled. That is a different engine version and game than ours — risk is real
    but not directly applicable; run experiments under the crash dumper anyway,
    because our 100-cycle preview churn is exactly this workload shape.
  - **Module lifetime:** never cache raw `UObject*` across ticks; re-resolve via
    `StaticFindObject` after `on_unreal_init`.
- The exact mechanism to invoke a non-BlueprintCallable native method like `Destroy`
  from a C++ mod (vtable layout vs name resolution) is **UNVERIFIED**; UE4SS
  maintains `AActor::VTableLayoutMap` and the `.jmap` dumper records approximate
  vtable layouts, suggesting vtable-based calls exist — confirm against v4.0.0
  source before building the experiment.

## B. Scene capture isolation — feasible; cleanest win

- The needed engine surface is public API: `USceneCaptureComponent::ShowOnlyActors`,
  `HiddenActors`, `ShowOnlyComponents`, `PrimitiveRenderMode`
  (`PRM_USE_SHOW_ONLY_LIST`), helpers `ShowOnlyComponent()`/`HideActorComponents()`.
  Source: https://dev.epicgames.com/documentation/en-us/unreal-engine/API/Runtime/Engine/Components/USceneCaptureComponent
- The Lua failure mode (TArray property writes rejected as userdata — measured:
  `write-not-reflected` on all three candidate names) disappears natively: the SDK
  generator emits `ShowOnlyActors` as a real `TArray<TObjectPtr<AActor>>` at its true
  offset; no marshalling layer.
- Community evidence that runtime ShowOnly-list population works when done correctly
  (UE 5.3+), with BP-context lists silently no-op'ing — consistent with our Lua
  symptoms being a binding/marshalling artifact, not an engine limitation:
  https://forums.unrealengine.com/t/show-specific-actors-in-scene-capture-component-2d/622274
- **UNVERIFIED:** capture behaviour under WARP on this game. Our harness already
  captures successfully under WARP (RGB content renders), so the renderer is not the
  blocker — only the isolation flag is.
- Side benefit: a C++ mod owns component lifetime natively and can call `CaptureScene`
  per claim without cross-verb proxy staleness (our Phase 1C finding). Plausible but
  **UNVERIFIED** until tested.

## C. Render-target alpha control — feasible; prefer ownership

- Route 1 (**recommended, smallest code**): the native module creates/holds the
  `UTextureRenderTarget2D` and its capture component; `ClearColor` is a plain public
  `UPROPERTY` (`FLinearColor`) writable through generated SDK structs. Set it at
  creation; alpha never becomes a question. Note `UpdateResourceImmediate(bClear)`
  clears to *green*, not a configurable colour — set `ClearColor` first, then resolve.
  Sources:
  https://dev.epicgames.com/documentation/unreal-engine/API/Runtime/Engine/UTextureRenderTarget2D ,
  https://github.com/UnrealEngine/UnrealEngine/blob/release/Engine/Source/Runtime/Engine/Classes/Engine/TextureRenderTarget2D.h
- Route 2 (pixel-level writes): `UpdateTexture2D` accepts an `AlphaOverride` array
  (deprecated 5.4 in favour of `URenderTarget::UpdateTexture`); render-thread path is
  `FTextureRenderTarget2DResource::UpdateDeferredResource`. RHI-level
  `EnqueueCopyTexture` from a mod is **UNVERIFIED** — no evidence UE4SS exposes
  renderer command enqueue to mods; out of scope unless routes 1–2 fail.
- Our measured Lua no-op on `rt.ClearColor` (silent write-not-reflected;
  distinct=1/zeroFraction=1 after every forcing surface) is consistent with
  property-write marshalling; direct struct-offset writes bypass it (same mechanism
  as B).

## D. Native UMG material binding — binding verifiable; compositing still needs pixel proof

- `SetBrushFromMaterial` and brush read-back become ordinary reflected calls/struct
  reads from C++; the SDK generator gives memory-accurate offsets for `UImage::Brush`
  resources, so the bound `MaterialInstanceConstant` pointer can be confirmed
  deterministically — stronger than today's Lua read-back that raises on
  `SlateBrush.Material` while the resource read-back resolves the MIC.
- **Compositing proof:** no verified native introspection path for Slate paint output
  was found; widget-paint introspection / `SRetainerWidget` offscreen rendering is
  **UNVERIFIED** from a UE4SS mod on 5.7. The deterministic proof remains our
  existing method: capture the screen region containing the widget and measure
  distinct colours. C++ improves the *binding* half of the equation, not the *pixel*
  half. If the screen-region measurement is still flat after a verified binding, the
  fault is in the game's UMG/Slate pipeline or capture path — a finding, not a blocker.
- Bonus: native FName dissolves here (`FName` is a native type), so dynamic material
  parameter writes work without the Lua userdata problem. Note UE4SS main-branch
  source does contain an FName Lua userdata with a call-constructor metamethod
  (https://github.com/UE4SS-RE/RE-UE4SS/blob/main/UE4SS/src/LuaType/LuaFName.cpp) and
  passing raw strings into FName parameters crashes
  (https://github.com/UE4SS-RE/RE-UE4SS/issues/1360) — worth re-checking whether our
  measured "FName absent" is build-specific; irrelevant if we go C++.

## Overall feasibility: yes, with managed risk

- Loading: DLL exporting `start_mod`/`uninstall_mod` at `Mods/<Mod>/dlls/main.dll`,
  enabled in `mods.txt`; UE4SS injects via a `dwmapi.dll` proxy.
- Risks, in priority order:
  1. **Shipping-build instability** under heavy create/destroy churn (#1450 —
     different engine version/game than ours, same workload shape). Run experiments
     with the crash dumper enabled.
  2. **Anti-cheat:** UE4SS maintainers intentionally do not support competitive/
     protected online games (https://github.com/UE4SS-RE/RE-UE4SS/issues/237). GCMC
     is single-player/offline — moot here, but re-confirm before any distribution.
  3. **ABI/version drift** on every UE4SS upgrade: rebuild the mod per release.
  4. **GC elimination settings** may mask destruction success (section A).
- Alternatives if UE4SS C++ proves unusable: standalone DLL injection outside UE4SS
  (more crash surface, no reflection helpers) or an engine-side plugin (requires
  source access to the game's build — not available for a shipped title). No evidence
  either is preferable.

## Recommended experiment sequence (smallest first, each independently falsifiable)

1. **Skeleton mod** — `CppUserModBase` + log in `on_unreal_init`. Proves toolchain,
   ABI, proxy loading, Shipping compatibility. (~1 hour)
2. **Destroy test** — resolve one preview actor, invoke `Destroy` natively, poll
   `IsValid()`/pending-kill flags after two ticks, repeat 100 cycles counting live
   actors. Success = orphan count stays flat (closes issue #47's destruction gap).
   This validates the whole premise (Lua proxy vs real object) before anything else.
3. **Scene capture isolation** — write `ShowOnlyActors` +
   `PRM_USE_SHOW_ONLY_LIST` via SDK struct offsets; capture; measure distinct colours
   in the RT (expect >1 where Lua measured 1).
4. **RT alpha** — set `ClearColor` at creation (or property write +
   `UpdateResourceImmediate(false)`); re-export and measure alpha distinctness.
5. **UMG binding** — `SetBrushFromMaterial` natively, read the `Brush` resource
   pointer via SDK offsets, then run the existing screen-region pixel measurement.
   Binding verified + pixels flat ⇒ escalate to game-side investigation, not more
   mod code.

Stop at the first experiment that fails and report — each step gates the next.
Experiments 2–5 map onto the homelab CI harness: steps 2–4 can reuse the diagnostic
verb pattern (observer verbs 770–820 lineage) with the native module replacing the
Lua probe surface.