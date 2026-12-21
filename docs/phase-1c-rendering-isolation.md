# Phase 1C — Native rendering isolation experiment

Objective: determine whether disabling world rendering during native CI
contributes to blank gemstone previews, stale capture components or invalid
pooled resources, before declaring live 3D rendering an engine limitation.

## Configuration switches (independent, defaults preserve shipped behaviour)

| Switch | Env / input | Values | Default |
| --- | --- | --- | --- |
| World rendering | `ALE_CI_WORLD` / `world_rendering` | `toggle`, `always` | `toggle` |
| Preview pooling | `ALE_CI_POOLING` / `pooling` | `enabled`, `disabled` | `enabled` |
| Test profile | `ALE_CI_PROFILE` / `profile` | `preview`, `full` | `full` |
| Gameplay pause | `ALE_CI_PAUSE` / `pause` | `enabled`, `disabled` | `enabled` |

Implemented in `tools/native_acceptance/run-native.ps1` (harness guards, per-axis
verdict file `ui-preview-verdicts.json`, experiment block in `result.json`) and
`tools/native_acceptance/observer.lua` (`WORLD_RENDER_ALWAYS_ON` note instead of
suppression, pooling applied to the preview host before any verb, per-phase
evidence: world/pause state, capture actor/component identity and validity, RT
dimensions). `ale_preview_host.lua` carries `setPoolingEnabled` and reports
`poolingEnabled` in `stats()`.

## Experiment matrix and run links

Run order B, A, C, D; fresh game process per experiment; all other variables identical.

| Exp | World rendering | Pooling | Pause | Profile | Run | Outcome |
| --- | --- | --- | --- | --- | --- | --- |
| B1 | always | enabled | disabled | full | [50814756091](https://github.com/silentlie/AbyssalEnhanced/actions/runs/50814756091) | failed at calibration gate: game inventory never opened on key 73 (input tap missed by frame-starved engine) |
| B2 | always | enabled | disabled | full | [50820048346](https://github.com/silentlie/AbyssalEnhanced/actions/runs/50820048346) | failed: PowerShell parse error (`$try:` drive-qualified reference in probe log) |
| B3 | always | enabled | disabled | full | [50821352317](https://github.com/silentlie/AbyssalEnhanced/actions/runs/50821352317) | probe worked; failed on harness bug: `(if …)` is not a PowerShell expression in Set-Verdict calls |
| B4 | always | enabled | disabled | full | cancelled before evidence | would have recorded misleading evidence: phase-1B `Render-State 709/719` suppressed world rendering mid-run even under always-on |
| B5 | always | enabled | disabled | full | [50825271458](https://github.com/silentlie/AbyssalEnhanced/actions/runs/50825271458) | failed: blind re-presses toggled the slowly-opening inventory closed; 6 probes, page never instantiated |
| B6 | always | enabled | disabled | full | [50828484554](https://github.com/silentlie/AbyssalEnhanced/actions/runs/50828484554) | failed: 8 state-aware probes, transientPage=false throughout — every 350 ms tap missed (frame-starved input sampling) |
| B7 | always | enabled | disabled | full | [50832462327](https://github.com/silentlie/AbyssalEnhanced/actions/runs/50832462327) | **SUCCESS** — first green always-on run; held keypress opened inventory on probe 1 (tick=558) |
| A | toggle | enabled | disabled | full | [50835925542](https://github.com/silentlie/AbyssalEnhanced/actions/runs/50835925542) | **SUCCESS** — green; RT exports blank like B |
| C | always | disabled | disabled | full | [50838124986](https://github.com/silentlie/AbyssalEnhanced/actions/runs/50838124986) | **SUCCESS** — green; RT exports NON-blank; materialBinding proven |
| D | toggle | disabled | disabled | full | [50841168849](https://github.com/silentlie/AbyssalEnhanced/actions/runs/50841168849) | **SUCCESS** — green; RT exports NON-blank; materialBinding proven |
| R | toggle (default) | enabled | enabled | full | [50849100740](https://github.com/silentlie/AbyssalEnhanced/actions/runs/50849100740) | **SUCCESS with fix** — 375 passed; RT exports non-blank (668 colours, 61061/65536 non-black); cycle 2 spawned exactly 1 capture; lifecycle clean |

## Regression with the fix (run 50849100740, shipped defaults)

- Config: world=toggle, pooling=enabled, pause=enabled, profile=full (defaults).
- `preview-rt-a.png` / `preview-rt-b.png`: 256x256, 668 distinct colours,
  61061/65536 non-black pixels — the capture-respawn fix restores rendered
  pixels under pooling on (pre-fix pooled runs exported a single black colour).
- Cycle 2: `rigSpawnsSpawned=1` (the single documented capture respawn),
  `pooledFinal=1`, `liveFinal=0`, transient actors +1 vs baseline.
- Verdicts: pipelineExecution=pass, materialBinding=unproven-probe-recorded,
  gemstoneGeometryVisibility=visible-readback, specimenDifferentiation=
  unproven-world-noise (RT difference fraction 0.0029, below the 2% floor),
  umgPresentation=panel-composited, resourceLifecycle=clean.
- Specimen differentiation stays unproven in every configuration tried, so the
  static tinted-icon fallback remains the display per the standing constraint.

## Matrix result: confirmed cause vs hypotheses

Render-target measurements (256x256, both specimens):

- A (toggle + pooling on): colors=1, nonblack 0/65536 — blank.
- B7 (always + pooling on): colors=1, nonblack 0/65536 — blank.
- C (always + pooling off): colors=887, nonblack 64981/65536 — rendered pixels.
- D (toggle + pooling off): colors=877/839, nonblack ≈64.9k/65536 — rendered pixels.

**Confirmed cause:** the pooled/adoption path reuses a SceneCaptureComponent2D
held across verbs; CaptureScene against that held component no-ops, so every
pooled claim exported a blank render target. This holds in BOTH world-rendering
modes (A and B7 blank; C and D non-blank), so it is independent of world-render
suppression. Fresh per-verb captures render non-blank pixels with proven
material binds (`materialBinding=proven` in C and D).

**Refuted hypothesis:** world-render suppression (the `Render-State 709/719`
toggle) is not what blanks the previews — B7 and A are pixel-identical in
outcome (blank), while C and D differ from both only by the pooling axis.

**Still unproven (hypothesis, not confirmed):** specimen differentiation. With
pooling off the two RT exports are near-identical (C: difference fraction 0.0;
D: 0.009, below the 2% floor) — fresh captures show world-level content but do
not isolate the gemstone silhouette. Live gemstone-specific rendering therefore
remains unproven and the static tinted-icon fallback stays as the display, per
the standing constraint.

**Actor accounting under the fix:** pooling off spawns 14 actors per claim
(cycle 2: rigSpawnsSpawned=14) because destroy surfaces are inert on this build.
The implemented fix respawns exactly one capture actor per pooled claim while
display roots and light stay adopted, bounding growth to +1 meshless actor per
claim; the cycle-2 gate now enforces that bound instead of zero.

## Smallest evidence-supported production fix (implemented)

`ale_preview_host.lua` create_preview: when a pooled rig exists, skip the
capture-adoption routes (resolved-component attach and held-proxy attach) and
respawn the capture at the rig's frame for the claim; displays and light keep
their name-resolved adoption. Rationale: only the capture is functionally stale
across verbs (C/D prove fresh captures render; A/B7 prove held ones no-op).
Offline contract tests updated to the new semantics (capture respawn per claim,
displays/light reused); suite green (`run_ci.py preview`, EXIT=0).

## Confirmed findings (evidence-backed)

1. **B1 failure is harness input timing, not rendering.** Run 50814756091 shows
   `worldRendering=true` at termination (always-on honoured), the mod's trace panel
   composited normally, but the game inventory never opened on the single `Key 73`
   press: the post-open screenshot shows world+HUD only and the trace scan finds no
   transient `MaterialInstanceDynamic` bound to the inventory `Image_ItemShow`
   brush (4 consumers vs 5 in the green baseline run 50802323227). Under always-on
   world rendering on the WARP runner the UI thread lags the fixed 4 s wait, so the
   calibration gate measured input timing instead of the experiment. Fixed with a
   bounded read-only `midcheck` probe (verb 741) that re-presses I up to six times
   before the gate; identical probe in every run, no assertion weakened.
2. **Always-on world rendering is honoured end-to-end**: observer init emits
   `WORLD_RENDER_ALWAYS_ON` and never calls `SetEnableWorldRendering(false)`;
   `Render-State 733/734` toggles are skipped; `state.json` reads back
   `worldRendering=true` through the whole run.

## Per-experiment evidence

(filled from `ui-preview-verdicts.json`, `result.json`, `ui-preview-73*.json`,
RT exports and screenshots once the runs complete)

### Experiment B (priority: always-on + pooling + no pause)

### Experiment A (baseline: toggle + pooling + no pause)

### Experiment C (always-on, pooling off)

### Experiment D (toggle, pooling off)

## Root-cause decision table (as specified)

| Result | Investigation direction |
| --- | --- |
| B succeeds, A fails | World-rendering suppression |
| C succeeds, B fails | Pooling or stale references |
| C succeeds, D fails | World-rendering suppression independent of pooling |
| All fail | Capture configuration, WARP and engine integration |
| All succeed | Intermittent behaviour and previous test conditions |

## Confirmed causes vs hypotheses

(confirmed list kept separate from hypotheses; filled after the matrix)

## Smallest evidence-supported production fix

(filled after the matrix and regression)