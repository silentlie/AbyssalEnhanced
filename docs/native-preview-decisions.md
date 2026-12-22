# Private gemstone preview: rendering approach decisions

**Status:** living document — updated as native evidence lands.
**Scope:** the mod-owned private preview panel (catalogue detail), not gameplay state.

## Established engine facts (native-verified, runs through 50736854262)

- The dedicated SceneCapture2D rig renders **world-level pixels only** on this
  Shipping build: placement (K2), scale, light, mesh/material binds all read back
  clean, yet the RT export holds the workshop counter and nothing specimen-specific
  (A/B exports differ in 2 of 4096 sampled pixels). Three fix iterations confirmed
  every proving surface reading clean with sub-floor deltas.
- UMG cannot display a raw render-target brush here: `SetBrushFromTexture` calls
  succeed natively but Slate draws an empty region; `brush.ResourceObject = rt`
  writes stick and draw nothing. Material brushes DO draw — sampling our own RT
  needs a dynamic material whose texture parameter needs FName, and FName is
  absent from this engine's Lua surface.
- Every destroy surface is inert (K2_DestroyActor / DestroyActor / Destroy /
  SetLifeSpan callable, zero destruction flags), so released geometry is retained
  pooled, never freed. Pooled capture/light proxies go stale across verbs; adoption
  re-resolves them by full name (709f912) and a session `rigSpawns` tally proves
  zero-growth adoption without trusting GC-noisy world scans.
- The game ships no per-mineral gem artwork: generic crystal icons plus one
  material instance per mineral (MI_<name>) used for mesh binding, not UI art.

## Acceptance doctrine

The visual gate certifies exactly one of:

1. **proven** — RT exports differ by >= 2% between specimens (silhouette floor); or
2. **honestly unavailable** — the harness records the engine limitation and the
   milestone reads "Private 3D preview honestly unavailable", so the product shows
   its static fallback instead of an empty region.

A verified-style claim over world-noise pixels is rejected as vacuous
(check-visual-evidence.ps1 throws). Never enforce an unachievable layer silently;
never relax a gate that catches a real defect.

## Static gemstone image fallback: necessary?

**Provisional answer: YES, as the honest display while no proving renderer exists.**

Rationale: the panel currently composites a flat empty image region — strictly worse
than showing nothing, because it claims a render that never happens. With live
specimen pixels unproven on this build, the only specimen-specific honest display
available today is static art: the catalogue's existing mineral-tinted icon path
(generic crystal icon tinted by the mineral's recorded colour), which needs no
capture, no actors and no FName. Fabricating per-mineral artwork is out of scope
(the game's assets are not redistributable and none exist per mineral).

The fallback stops being necessary when a provable live path lands. Candidate paths
under investigation (see below):

- **Native item-preview reuse:** the game's own Codex/inventory pages display items
  through `RT_ShowItem` + `MI_ItemShow_*` materials + `Image_ItemShow`. If the
  `previewaudit` probe (run 50753965747) shows (a) a named producer feeding
  RT_ShowItem, (b) `SetBrushFromMaterial` drawing a material brush on this build,
  and (c) the shared target updating on selection, the panel can bind the game's
  material brush and inherit its live preview with ZERO mod-spawned actors — which
  also dissolves actor accumulation outright.
- **Dedicated capture with occlusion fix:** if the world-only pixels are an
  occlusion/placement artefact rather than an engine limit, the silhouette floor
  becomes reachable again; the audit's owners scan plus placement evidence decides.

Until one of those proves out, the static tinted-icon fallback is the honest product
behaviour and the acceptance gate applies to it (image region non-blank, A/B tint
differs), not to a capture that renders nothing.

## Production gate (2026-12-22, after Phase 1E diagnostics)

The catalogue detail panel's live-preview binding (`renderGemPreview` in
`ale_interactive.lua`) is gated OFF in production (`LIVE_PREVIEW_ENABLED=false`).
Measured reasons, recorded in `docs/phase-1d-capture-isolation.md` and PR #46:

- The dedicated rig renders world-level pixels only across four placement designs;
  specimen A/B delta 0.12–1.34%, always below the 2% silhouette floor.
- Binding the unproven capture to the hero image would show world pixels while the
  tooltip claims "not a live 3D render" — dishonest presentation.
- Every claim spawns a capture actor that destroy cannot free (inert destruction):
  +1 transient actor per lifecycle cycle, measured over 100 cycles (issue #47,
  production blocker).

With the gate off, selection renders only the static mineral-tinted sphere + faceted
icon path — no native claim, no actors, no shared-resource risk. The gate flips on
only when (a) specimen-specific pixels are proven by the harness and (b) the
cumulative-growth acceptance criterion of issue #47 passes.

## Probe instrument

`previewaudit` verb (observer.lua, sequence 740): read-only dump of RT_ShowItem
size/export, bounded owner scan (TextureTarget / brush-resource references),
MI_ItemShow_* parent + FName availability, and a throwaway-widget
SetBrushFromMaterial draw probe. Evidence only; no gate consumes it directly —
the decision above moves when it reports.

## Native outcome (run 50802323227)

First fully green native run of the pooled rig: cycle 2 adopted every part
with a zero spawn tally (`rigSpawnsSpawned=0`, `pooledFinal=1`), the verdict
recorded `unproven-engine-limitation` with `rtExportsBlank=true`, and the
evidence checker certified the honest-unavailable milestone. The blank exports
are the last engine limitation: the adopted capture's component proxy is stale
across verbs so `CaptureScene` no-ops, the component's subobject name does not
resolve through StaticFindObject, and the resolved SceneCapture2D wrapper
exposes no component route — there is no native surface left to re-bind a
pooled capture. Until one exists, the static tinted icon stays the honest
display and the dedicated capture records world-level pixels only.

## Audit results (run 50759149690)

- The native producer is named: `BP_ItemCamera_C`, placed in Map_Game's
  PersistentLevel, feeds RT_ShowItem through its `SceneCaptureComponent2D`.
  The game's item-preview system is therefore a blueprint-owned camera writing
  a shared target — reusing it for the mod panel means writing the same target
  the inventory/codex pages read, i.e. binding a shared resource.
- `MI_ItemShow_Plain/CodexMineral/Sketch` all resolve; every one parents to
  `M_ItemShow`; FName is absent, so texture-parameter writes stay impossible.
- `SetBrushFromMaterial` on a throwaway UMG image calls ok with the item-show
  material, but reading the brush back raises on `SlateBrush.Material`: the
  material brush binds yet cannot be verified from Lua, and whether Slate draws
  its content was not proven by that probe alone.
- Consequence: native reuse would require trusting an unverifiable brush bind
  and sharing the game's render target. The dedicated mod-owned rig stays the
  product path; the static fallback above remains the honest display until a
  provable live path exists. If a future engine surface exposes brush read-back
  or FName, revisit: the audit gives the exact producer handles.