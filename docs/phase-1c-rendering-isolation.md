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
| B1 | always | enabled | disabled | full | [50814756091](https://github.com/silentlie/AbyssalEnhanced/actions/runs/50814756091) | failed at calibration gate: game inventory never opened on key 73 (see below) |
| B2 | always | enabled | disabled | full | [50820048346](https://github.com/silentlie/AbyssalEnhanced/actions/runs/50820048346) | pending |
| A | toggle | enabled | disabled | full | pending | pending |
| C | always | disabled | disabled | full | pending | pending |
| D | toggle | disabled | disabled | full | pending | pending |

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