# Phase 1D — Capture isolation, camera surfaces, show-only list, alpha/brush, respawn bounds

Green run: https://github.com/silentlie/AbyssalEnhanced/actions/runs/50937070450
(branch `experiment/homelab-runner-preflight`, default config: world rendering toggle,
pooling enabled, full profile, gameplay pause enabled, licences=1)

Five questions, answered from native evidence only. Verbs `750 captureisolation` and
`760 respawnbound` in `tools/native_acceptance/observer.lua`; harness gates in
`tools/native_acceptance/run-native.ps1`.

## 1. Known opaque test mesh — PROVEN

An engine `Cube` static-mesh actor spawned at the cluster centre (capture camera
position + 64 uu X). Recorded: `spawned=ok`, mesh class and asset valid, component
valid, material surface `default-opaque` (the emissive dynamic-material probe failed
on this build — recorded, not assumed), material read-back a live UObject. The cube
renders through the same capture path as the gemstone rig.

## 2. Camera direction / positioning / clipping — PARTIAL, recorded honestly

- Position: `K2_GetActorLocation()` returns a real vector (`828.43, 601.89, 64.00`).
- Rotation: `ControlRotation` reads as userdata; `K2_GetActorRotation()` valid on a
  freshly spawned capture actor (held proxies still return TrivialObjects — consistent
  with the Phase 1C staleness model).
- Clipping/FOV: `ConeOfViewFOV`/`FOV` and `CompositePlaneDistance` read as
  TrivialObject proxies — not exposed as values to Lua on this build. Recorded as
  unexposed, not guessed.

## 3. Show-only list isolation — REFUTED on this build

All three candidate property names (`ShowOnlyActors`, `bUseShowOnlyList`,
`ShowOnlyList`) exist on the capture component but read as userdata and reject Lua
table writes (`write-not-reflected`). No writable show-only surface is reachable from
the UE4SS Lua binding here, so geometry isolation via that list is unavailable;
recorded per candidate rather than silently skipped.

## 4. Render-target alpha vs UMG brush presentation — TESTED INDEPENDENTLY

- RT export: RGBA, uniform alpha channel (one distinct alpha value), 669 distinct
  colours, 61061/65536 non-black pixels — real rendered content, alpha carries no signal.
- Brush presentation: the screen region where the panel brush should paint the RT is
  100% panel background colour and 0% pixel-identical to the RT export. The engine
  cannot draw a render-target brush onto Slate; the RT content and the screen content
  are therefore independent measurements, and only the RT one shows gemstone pixels.

## 5. Respawn accumulation bounds — PROVEN BOUNDED

Three claim/render/release cycles under pooling on: cycle spawns `14, 1, 1` rig
actors. Cycle 1 pays the cold full-rig spawn because the pool adopts rigs by slot
name (pool-at-start held two rigs for other slot names); cycles 2–3 respawn exactly
one capture actor each. Every cycle ends with zero live slots and zero release errors;
transient actor deltas match spawn deltas (`15, 1, 1` — the retained destroy-inert
actors, never re-spawned). No unbounded accumulation.

## Conclusion

The capture pipeline renders known opaque geometry through a fresh capture component;
camera position is readable; rotation and clipping surfaces are partly exposed; the
show-only list is not writable from Lua; RT alpha is uniform while brush presentation
is independently disproven; and pooled respawn cost is bounded at one capture actor per
pooled claim after a single name-scoped cold spawn.