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
| A | toggle | enabled | disabled | full | [50835925542](https://github.com/silentlie/AbyssalEnhanced/actions/runs/50835925542) | pending |
| C | always | disabled | disabled | full | pending | pending |
| D | toggle | disabled | disabled | full | pending | pending |

## Experiment B evidence (run 50832462327)

- Config honoured end-to-end: `state.json` and per-phase evidence read
  `worldRendering=true`, `paused=false`, `poolingEnabled=true` at phases a/b/cleanup.
- Verdicts: pipelineExecution=pass, materialBinding=unproven-probe-recorded,
  gemstoneGeometryVisibility=visible-readback, specimenDifferentiation=
  unproven-blank-export, umgPresentation=panel-composited, resourceLifecycle=clean.
- Comparison: `specimenVerdict=unproven-engine-limitation`, `rtExportsBlank=true`,
  RT difference fraction 0.0; both RT exports 256x256, single colour, zero non-black
  pixels despite world rendering on for the whole run.
- Cycle 2: `rigSpawnsSpawned=0`, `pooledFinal=1`, `liveFinal=0` — pooling adoption
  still bounded actor growth.
- Conclusion: **world-rendering suppression is not what blanks the preview exports.**
  The blank exports travel with the pooled/adoption path (phase A claims the rig
  created by verb 720, whose capture proxy is stale across verbs), independent of
  world rendering. Experiments C and D isolate that axis.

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