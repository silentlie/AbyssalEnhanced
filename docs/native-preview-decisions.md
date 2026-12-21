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

## Probe instrument

`previewaudit` verb (observer.lua, sequence 740): read-only dump of RT_ShowItem
size/export, bounded owner scan (TextureTarget / brush-resource references),
MI_ItemShow_* parent + FName availability, and a throwaway-widget
SetBrushFromMaterial draw probe. Evidence only; no gate consumes it directly —
the decision above moves when it reports.