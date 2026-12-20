# Homelab native acceptance

## Execution contract

Hosted Lua and Chromium checks remain independent gates. The native workflow runs a locally installed authorised game copy (UE 5.7.4, UE4SS 4.0.0, DX11 WARP) on the isolated standard-user Windows console. The active harness is tools/native_acceptance; earlier numbered directories are historical experiments, not active entry points.

The workflow checks out a pinned production candidate (currently PR 14 commit 4d7b61a7) and checks its SHA before staging. CI observers modify only staged copies. No game binaries or save files are uploaded. Run trusted experimental-branch code only; no pull-request trigger. The single job-level ALE_EXPECTED_CANDIDATE pin drives checkout, staging and final evidence validation. Update that one SHA when advancing the candidate. Manual harness runs must set the same explicit pin. Do not expose the persistent runner to untrusted PRs.

## Local fixtures

Close manually launched games, keep ci-runner's console unlocked, and leave the runner online. Do not interact with the console during tests.

Game root: C:\UnrealCI\Games\AbyssalLapidary\GCMC\Binaries\Win64.

Fixture directories (each contains a complete legitimate SaveGames directory):

| Licence | Local fixture |
| --- | --- |
| 1 | C:\UnrealCI\Fixtures\Workshop\SaveGames |
| 2 | C:\UnrealCI\Fixtures\Workshop-L2\SaveGames |
| 3 | C:\UnrealCI\Fixtures\Workshop-L3\SaveGames |

Licence 1 is the existing baseline; only this fixture can be bootstrapped from the dedicated CI profile. Prepare 2 and 3 by playing or copying appropriate authorised test saves to these folders with the game closed. No invented or silently edited licence values. The observer must confirm the actual in-game licence matches the requested fixture before testing. Push runs the full sequential regression (licences 1-3); a `workflow_dispatch` of the gameplay workflow takes a `licences` input (comma-separated subset of 1-3, e.g. `1`) so debugging one licence costs ~10 min instead of ~45 — an empty input (push, or dispatch default) runs all three. Missing fixtures fail before touching the original saves.

## Item preview feasibility experiment

After the ordinary acceptance checks, the staged observer runs `701 previewscan` before opening the game's normal Inventory shortcut (I) and `702 previewopen` afterward. It records exact target references on loaded scene-capture components, named preview image brush resources, material parents/texture overrides and related object names. A transient mod-owned UMG panel attempts material and render-target brush bindings, with an unbound control tile. The material gate requires a verified native material reference on a new image, not rendered gemstone pixels. `703 previewclose` removes the panel even if the experiment fails. The experiment never calls native item selection functions or changes game-owned material parameters, actors, capture settings, or inventory data. World rendering remains suppressed (WARP); a blank target or absent producer is inconclusive. Review the native inventory/preview captures and `ui-preview-*.json` before any production integration. Native UI is not assumed to have opened simply because the I key was sent.

## Coverage

- Once the genuine workshop fixture is ready, send the explicit `300 uiaudit` command to the staged CI observer. It invokes the production `ale_ui_audit` console handler once on the game thread before other resource probes, copies the fresh JSON to `ui-native-audit.json`, and validates schema, read-only invariants, nonempty native object/widget/asset/tree and reflection evidence, summary counts, and the presence of property-kind metadata for reflected fields and function parameters. Failures are uploaded as `ui-native-audit-error.json` where available. The audit itself does not load assets or construct widgets; normal acceptance probes remain separate. Artifact `result.json` records the exact pinned candidate and fixture licence. This reuses the existing isolated WARP runner and recovery mechanism; no new runner or provisioning is required.

- Verify standard-user console, WARP runtime, live UE4SS heartbeat, workshop save and world suppression.
- Catalogue: F1 open, Reset, licence-only and all-gems toggle, family/rank/colour/sort selection, sort direction, empty search, valid searches, pin/compare. Actual button hover and press are required; combo boxes are operated with real input and verified by model state.
- All seven tabs; read-only commission, inventory and faceting snapshots; extraction comparison and batch plan using the catalogue selection. No gameplay purchases, exports or save mutations as test actions.
- Request compact 960x540 game client through a bounded console command and verify measured dimensions; check compact navigation and return to 1280x800. The existing title-screen Continue coordinate is calibrated at the original desktop size; alternate title layouts are not supported yet.
- Pause/resume, F1 close, F8 fallback. Reject low-diversity or out-of-bounds captures and record diagnostic screenshots.
- Visual sentinel: 48 tile means of sampled RGB brightness; baseline derived from native run 49943571696, licence 1, 1280x800, for initial catalogue, comparison and settings screenshots. Report mean absolute difference and count of tiles differing by 35 or more. Mean >12 or >6 large tiles flags review, not automatic failure. This is a coarse change detector, not pixel-perfect comparison, clipping proof or accessibility validation. Baseline not automatically updated.
- PowerShell predicate and visual comparison regressions run before the game. Native acceptance requires successful assertions and cleanup. Inspect result.json, visual-report.json, state.json, stages.txt and game-client PNGs. Capture dimensions are evidence, not inferred from launch flags.

## Recovery

The runner temporarily stages a fixture and candidate Scripts, and backs up the dedicated profile's game Config for resolution testing. Finally stops the test process and restores these originals. A cancelled run or VM failure can leave C:\UnrealCI\Recovery\active-native-run. Subsequent runs refuse to start until recovery is handled. Stop game and runner, inspect that directory, move staged files out of the way, restore original Scripts, SaveGames and Config if present; verify before removing recovery marker. Maintain independent Proxmox snapshots.

## Review loop

Review each gate against the exact candidate and fixture, inspect screenshots and diagnostic summaries, distinguish test harness issues from actual regressions, add a focused test and implement the smallest correction. Do not automatically approve or merge code based solely on pixel heuristics. Additional controls, fixture coverage, DPI/resolution configurations, and default-branch integration require verification before promotion.
