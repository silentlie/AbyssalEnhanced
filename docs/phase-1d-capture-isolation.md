# Phase 1D — Capture isolation, camera surfaces, show-only list, alpha/brush, respawn bounds

Green run: https://github.com/silentlie/AbyssalEnhanced/actions/runs/50937070450
(branch `experiment/homelab-runner-preflight`, default config: world rendering toggle,
pooling enabled, full profile, gameplay pause enabled, licences=1)

Five questions, answered from native evidence only. Verbs `750 captureisolation` and
`760 respawnbound` in `tools/native_acceptance/observer.lua`; harness gates in
`tools/native_acceptance/run-native.ps1`. The follow-up diagnostics for the questions
this phase left open ship as verbs `770 opaquealpha`, `780 testpattern`,
`790/791 cubeab`, `800 capturesource`, `810 componentiso` and `820 cyclebound`; their
results land in the next native run's artifacts (`ui-preview-<seq>.json`).

## 1. Known opaque test mesh — spawn and binds PROVEN; pixel visibility UNPROVEN

An engine `Cube` static-mesh actor spawned at the cluster centre (capture camera
position + 64 uu X). Recorded: `spawned=ok`, mesh class and asset valid, component
valid, material surface `default-opaque` (the emissive dynamic-material probe failed
on this build — recorded, not assumed), material read-back a live UObject.

What is proven here is that the spawn/bind ladder reads back clean. It is NOT proof
that the cube's pixels reached the render target — no mesh-present versus
mesh-absent measurement existed in this phase. Verbs `790/791 cubeab` measure that
directly: baseline export without cubes, re-render after a settle window with cubes
at cardinal offsets around the anchor (rotation is opaque on this build, so no
single facing is trusted), and a pixel delta between the two exports.

## 2. Camera direction / positioning / clipping — PARTIAL, recorded honestly

- Position: `K2_GetActorLocation()` returns a real vector (`828.43, 601.89, 64.00`).
- Rotation: `ControlRotation` reads as userdata; `K2_GetActorRotation()` valid on a
  freshly spawned capture actor (held proxies still return TrivialObjects — consistent
  with the Phase 1C staleness model).
- Clipping/FOV: `ConeOfViewFOV`/`FOV` and `CompositePlaneDistance` read as
  TrivialObject proxies — not exposed as values to Lua on this build. Recorded as
  unexposed, not guessed.

## 3. Show-only list isolation — REFUTED through the tested candidate names

All three candidate property names (`ShowOnlyActors`, `bUseShowOnlyList`,
`ShowOnlyList`) exist on the capture component but read as userdata and reject Lua
table writes (`write-not-reflected`). No writable show-only surface was found
through these three candidates from the UE4SS Lua binding here; whether another
isolation surface exists is untested. Recorded per candidate rather than silently
skipped. Verb `810 componentiso` probes component-level visibility surfaces instead.

## 4. Render-target alpha vs UMG brush presentation — MEASURED; conclusion scoped

- RT export (measured from the run 50937070450 artifacts): RGBA, 669 distinct RGB
  colours, 61061/65536 non-black pixels — real rendered content in RGB. The alpha
  channel measures **0 for all 65536 exported pixels** in `preview-rt-a.png`,
  `preview-rt-b.png` and `preview-rt-a-default.png`: a uniform zero alpha, not an
  absent or uninformative signal. The earlier wording ("alpha carries no signal")
  was wrong and is withdrawn.
- Brush presentation: the screen region where the panel brush should paint the RT is
  100% panel background colour and 0% pixel-identical to the RT export. The tested
  brush paths — `brush.ResourceObject` write + `img:SetBrush`, and the two-argument
  `SetBrushFromTexture` probe — did NOT present this zero-alpha render target.
  Whether they would present an opaque-alpha target is UNTESTED: verb `770` probes
  every Lua-reachable forcing surface (ClearColor write, SetClearColor, widget
  ColorAndOpacity) and verb `780` puts a known opaque material-brush resource
  through the same brush path. Nothing here claims what Slate can or cannot draw
  beyond these tested surfaces.
- Gemstone pixels are NOT proven: the specimen A/B RT exports differ in 5/4096
  sampled pixels (0.12%, below the 2% silhouette floor) and the run records
  `specimenVerdict=unproven-engine-limitation`. The exports hold world-level
  rendered content; nothing in the artifacts shows gemstone-specific pixels.

## 5. Respawn accumulation — per-cycle spawn cost BOUNDED; cumulative usage UNPROVEN

Three claim/render/release cycles under pooling on: cycle spawns `14, 1, 1` rig
actors. Cycle 1 pays the cold full-rig spawn because the pool adopts rigs by slot
name (pool-at-start held two rigs for other slot names); cycles 2–3 respawn exactly
one capture actor each. Every cycle ends with zero live slots and zero release errors.

What is bounded is the PER-CYCLE spawn cost: one capture actor per pooled claim after
a single name-scoped cold spawn. What this phase did NOT establish is bounded
CUMULATIVE resource usage: engine destroy is inert on this build (transient deltas
`15, 1, 1` match the spawn deltas — released rigs stay in the world as dead actors),
so three cycles cannot bound accumulation over many cycles, and the earlier "no
unbounded accumulation" claim is withdrawn until measured. Verb `820 cyclebound`
runs 100 consecutive cycles and reports the per-cycle spawn bound and the cumulative
transient growth curve separately.

## Conclusion (scoped to the tested interfaces)

The capture pipeline's spawn/bind ladder reads back clean for a known opaque test
mesh; camera position is readable through K2; rotation and clipping surfaces are
partly exposed; the show-only list rejects writes through all three tested candidate
names; RT exports carry rendered RGB content with a measured uniform alpha of 0,
while the tested brush paths do not present them; specimen-specific pixels remain
unproven (0.12% A/B delta, verdict `unproven-engine-limitation`); pooled respawn
cost is bounded at one capture actor per pooled claim after a single name-scoped
cold spawn, while cumulative actor usage across many cycles is unmeasured. Verb
results for the pending measurements (770–820) travel in `ui-preview-<seq>.json`
artifacts and the verdict fields of `result.json`.

## Native C++ integration — confirmed Lua gaps (P2)

Surfaces confirmed non-functional through the UE4SS Lua binding on this Shipping
build, each with recorded probe evidence: actor destruction (every standard surface
inert), FName construction, show-only list writes, render-target pixel/ClearColor
writes, and `UpdateResource`. If verbs 770–820 confirm these gaps still stand after
the new diagnostics, a native C++ UE4SS module is the route to revisit destruction,
pixel access and material-parameter surfaces. No production code changes ship with
these diagnostics; the investigation itself is pending their results.