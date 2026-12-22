# Phase 1D — Capture isolation, camera surfaces, show-only list, alpha/brush, respawn bounds

Green runs (branch `experiment/homelab-runner-preflight`, default config: world
rendering toggle, pooling enabled, full profile, gameplay pause enabled):

- https://github.com/silentlie/AbyssalEnhanced/actions/runs/50937070450 — verbs
  `750 captureisolation`, `760 respawnbound` (licences=1).
- https://github.com/silentlie/AbyssalEnhanced/actions/runs/50957916841 — diagnostic
  verbs `770 opaquealpha`, `780 testpattern`, `790/791 cubeab`, `800 capturesource`,
  `810 componentiso`, `820 cyclebound` (licences=1).

Verbs live in `tools/native_acceptance/observer.lua`; harness gates in
`tools/native_acceptance/run-native.ps1`. Every value below is measured from run
artifacts or native probe read-backs; nothing is inferred.

## 1. Known opaque test mesh — spawn/bind PROVEN; pixel visibility UNPROVEN across three designs

What is proven: the spawn/bind ladder reads back clean — `spawned=ok`, mesh class
and asset resolve, component valid, material surface `default-opaque` (the emissive
dynamic-material probe failed on this build — recorded, not assumed), material
read-back a live UObject. What is NOT proven under any design so far: that
test-mesh pixels reached the render target.

Design history (all measured):

- Runs 50937070450 / 50955194235 — engine `Cube` at capture-camera + cardinal
  ±64 uu. A/B delta 1.27% (52/4096 sampled pixels; noise-level against the 2%
  floor). Geometry: the preview camera sits ~4 uu from the display actor, so cubes
  64 uu off-axis sit ~86° off the view axis — outside the frustum.
- Run 50957916841 — anchor moved to the framed display actor's K2 read-back. The
  read-back returned `(0,0,0)` while the capture camera reads ~(828,602,64); cubes
  landed near the world origin, ~1000 uu from the camera. Delta 1.2% (49/4096).
  The display-actor read-back is itself recorded evidence (`rep.displayActorLoc`):
  either the actor truly sits at the origin or the read-back is a proxy zero —
  under this design the specimen was never inside the capture frustum either way.
- Run 50961136203 — 12 engine `Cube` actors in a radius-60 uu ring around the
  camera read-back position (camera outside every cube; front faces visible, no
  back-face culling). All 12 spawned with k2-read-back placement, but the game
  exited during phase B's re-render — the first CaptureScene of the run in which
  test meshes could enter the frustum. No engine log was captured in the
  artifacts; the cause is unrecorded and is NOT interpreted here. Recorded as a
  measured game-exit event tied to the first rendered frame containing test meshes.
- Run 50964358443 — fair-geometry re-test on cooked game content:
  `SM_Cut_RoundBrilliant` (proven resolvable + bindable by verb `730`'s
  displaySpawn probe), 12 meshes in a radius-12 uu ring around the camera
  read-back (nearest centre ≤15° off-axis vs 30° half-FOV, so one lands inside
  any forward-facing frustum whatever the yaw). No game exit recurred; both
  phases rendered=True; all twelve hide read-backs true. Delta: 55/4096
  sampled pixels (1.34%) — still below the 2% floor; verdict
  `cubeVisibility=unproven`. Full-resolution artifact diff (local PIL analysis
  of `cube-absent.png` vs `cube-present.png`, 256×256): 998 differing pixels
  forming 249 small scattered clusters (≤6 px each) spread across the whole
  frame, values ±1 channel jitter in dark colours (e.g. (7,6,4)→(7,5,4)),
  alpha 0 in both exports. That pattern is inter-capture render jitter of the
  same world content, not mesh pixels: rendered gems would appear as
  contiguous regions of distinct material colour. Scoped reading: test-mesh
  pixels did not reach this capture RT under any of the four designs; WHY
  they do not (dynamic-actor exclusion, binding scene, WARP behaviour) is
  untested and is not claimed here.

## 2. Camera direction / positioning / clipping — PARTIAL, recorded honestly

- Position: `K2_GetActorLocation()` returns a real vector (`828.43, 601.89, 64.00`).
- Rotation: `ControlRotation` reads as userdata; `K2_GetActorRotation()` valid on a
  freshly spawned capture actor (held proxies still return TrivialObjects — consistent
  with the Phase 1C staleness model).
- Clipping/FOV: `ConeOfViewFOV`/`FOV` and `CompositePlaneDistance` read as
  TrivialObject proxies — not exposed as values to Lua on this build. Recorded as
  unexposed, not guessed.

## 3. Show-only list isolation — REFUTED through tested names; component level measured too

All three candidate property names (`ShowOnlyActors`, `bUseShowOnlyList`,
`ShowOnlyList`) exist on the capture component but read as userdata and reject Lua
table writes (`write-not-reflected`). No writable show-only surface was found
through these three candidates from the UE4SS Lua binding here; whether another
isolation surface exists is untested.

Component-level isolation (verb `810`, run 50957916841): twelve display actors,
each probed individually. `SetActorHiddenInGame(true)` calls without raising, but
the `bHidden` read-back stays false on all twelve (`hiddenCount=0`); component
`SetVisibility` raises (`error:nil`); the component visible read-back stays
`bVisible:true`. Visible-vs-hidden export delta: 0.2% (8/4096, noise-level). No
component-visibility surface tested here reaches the capture.

## 4. Render-target alpha vs UMG brush presentation — MEASURED verdicts

- RT export (run 50937070450 artifacts): RGBA, 669 distinct RGB colours, 61061/65536
  non-black pixels — real rendered content in RGB. The alpha channel measures
  **0 for all 65536 exported pixels** in `preview-rt-a.png`, `preview-rt-b.png` and
  `preview-rt-a-default.png`: a uniform zero alpha, not an absent or uninformative
  signal. The earlier wording ("alpha carries no signal") was wrong and is withdrawn.
- Forcing matrix (verb `770`, run 50957916841): ClearColor write →
  `write-attempted:userdata` (no raise; value unchanged), `SetClearColor` → raises
  (`error:nil`), `Format` → reads as userdata, widget `ColorAndOpacity` →
  `write-attempted`. The re-exported RT still measures distinct=1, zeroFraction=1.
  Verdict `umgPresentationForced=alpha-unmoved`: no Lua-reachable surface tested
  here moved the alpha channel.
- Known opaque material through the same brush path (verb `780`, run 50957916841):
  `SetBrushFromMaterial` ok with `MI_ItemShow_CodexMineral` read-back, panel
  composited in-viewport, yet the screen image region measures 1 distinct colour —
  verdict `testPatternPresentation=flat-region`. The flat region is therefore NOT
  specific to the zero-alpha RT: on this build the tested brush paths present no
  content for either resource. Nothing here claims what Slate can or cannot draw
  beyond these tested surfaces.
- The game's native producer target (verb `800`, run 50957916841): `RT_ShowItem`
  resolves as a `TextureRenderTarget2D`; name-based lookup and `GetComponentByClass`
  are valid while the owned-component property reads nil; a proof export writes a
  file (`ok:1`) whose bytes are NOT a decodable image (magic `762f3101`, 331776
  bytes — the harness warns and continues under its decode guard); the size probe
  raises (`error:nil`). Mod-owned exports remain valid PNGs (32752 bytes). Recorded
  as measured; the undecodable native export's cause is uninvestigated.
- Gemstone pixels are NOT proven: the specimen A/B RT exports differ in 5/4096
  sampled pixels (0.12%, below the 2% silhouette floor) and the run records
  `specimenVerdict=unproven-engine-limitation`. The exports hold world-level
  rendered content; nothing in the artifacts shows gemstone-specific pixels.

## 5. Respawn accumulation — per-cycle cost BOUNDED; cumulative growth MEASURED

Three claim/render/release cycles under pooling on (verb `760`): cycle spawns
`14, 1, 1` rig actors. Cycle 1 pays the cold full-rig spawn because the pool adopts
rigs by slot name (pool-at-start held two rigs for other slot names); cycles 2–3
respawn exactly one capture actor each. Every cycle ends with zero live slots and
zero release errors.

The 100-cycle bound (verb `820`, run 50957916841): pool-at-start=1; max per-cycle
spawn = **1** (warm pool — the cold-spawn exception did not recur); cumulative
transient growth **+1 actor per cycle: 1910 → 2010 over 100 cycles**; every cycle
ends with `liveFinal=0` and empty release errors. So the PER-CYCLE spawn cost is
bounded (one capture actor per pooled claim after a single name-scoped cold spawn),
while CUMULATIVE actor usage grows linearly because engine destroy is inert —
released rigs stay in the world as dead actors. The two facts stay separate in the
verdict; the earlier "no unbounded accumulation" claim remains withdrawn.

Measured gap recorded honestly: 64/100 cycles logged `hostRendered=false` — the
host's native `render3d` raised or returned nil under back-to-back
claim→render→reset cycling without settle windows, consistent with the Phase 1C
stale-proxy model. Cycle rows do not persist the host error message; a follow-up
verb should record it. Spawn/release accounting stayed bounded regardless.

## Conclusion (scoped to the tested interfaces)

Measured on run 50957916841 (and the runs cited per item): alpha is unmoved by
every Lua-reachable forcing surface (`alpha-unmoved`, zeroFraction=1); a known
opaque material brush still presents a flat region (`flat-region`); the native
producer RT's export bytes are undecodable while mod-owned exports stay valid PNGs;
show-only writes and component-visibility writes are not reflected through any
tested surface; specimen-specific pixels remain unproven (0.12% A/B); test-mesh
pixel visibility remains unproven across four placement designs — the final
fair-geometry cooked-mesh design renders cleanly yet its A/B delta is scattered
±1-channel jitter (249 clusters, no contiguous content), i.e. mesh pixels never
reached the capture RT; one design ended in a recorded game exit (§1). Pooled
respawn cost is bounded at one capture actor per pooled claim, while cumulative
actor usage grows +1 per cycle over 100 cycles (destroy inert). Engine-level
conclusions above are limited to the exact interfaces probed; untested surfaces
are named as untested, never as absent.

## Native C++ integration — gaps confirmed by measurement (P2)

Surfaces confirmed non-functional through the UE4SS Lua binding on this Shipping
build, each with recorded probe evidence: actor destruction (inert — verb `820`'s
transient curve), FName construction, show-only list writes, component-visibility
writes (verb `810`), render-target pixel/ClearColor writes (verb `770`,
`alpha-unmoved`), `SetClearColor`/`SetVisibility`/size probes (recorded raises),
and `UpdateResource`. A native C++ UE4SS module is the route to revisit
destruction, pixel access and material-parameter surfaces — scoped to exactly the
interfaces tested above. No production code changes ship with these diagnostics.