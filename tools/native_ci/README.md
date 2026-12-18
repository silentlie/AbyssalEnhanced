# Native UI audit CI (Phase 1)

The **Native UI audit** workflow has two separate jobs. The hosted harness job runs synthetic tests; the native job only runs when a dedicated real-game runner is explicitly enabled. A skipped native job is **not** a native pass. Normal mod installations never import the CI-only Lua bridge.

## Provision the runner once

1. Use a dedicated **Windows x64** machine or isolated VM with suitable graphics support, an isolated Windows test account, an authorised working copy of Abyssal Lapidary, UE4SS 4.0.0 (the version used by this project), and Python 3 on PATH. The account must have a **disposable workshop save**, not personal Steam/cloud saves; disable cloud save sync for the fixture and use a dedicated test account/installation. Do not use the user's normal gaming profile or a shared homelab/production runner.
2. In this private repository's Settings > Actions > Runners, register a repository-specific Windows runner, with label `ale-native` in addition to its standard self-hosted/Windows/X64 labels. Use an interactive signed-in desktop session where the game can launch and render. A Windows service in session 0 is not a suitable UI screenshot runner. Restrict runner access to trusted repository writers and the `native-audit` environment/branches where supported; never execute incoming PR code on it.
3. Set the machine/runner environment variable `ALE_NATIVE_GAME_EXE` to the **actual game shipping executable** in the test installation's `GCMC\Binaries\Win64` directory. Create `.ale-ci-test-install` in that directory with the exact text `ALE dedicated CI installation`. The marker is an operator attestation that the installation and save account are disposable, not a technical save sandbox. Ensure `ue4ss\Mods\AbyssalEnhanced` does **not** already exist and no game process is running. The job stages and removes only that temporary mod. It refuses to overwrite an existing mod.
4. If needed, set `ALE_NATIVE_GAME_ARGS_JSON` to a JSON array of launch arguments supported by the installed game (e.g. optional windowed mode for capture). The game must enter a stable workshop automatically. If it does not, provision a runner-local Python fixture loader and set its path as `ALE_NATIVE_WORKSHOP_LOADER`; the runner invokes it with the launched game PID. The loader must use a pre-existing disposable test save and must never touch production saves. No game-specific startup/menu sequence is assumed or bundled. Until a fixture launcher is verified, this remains a prerequisite for unattended runs.
5. Optional screenshot evidence: install Pillow >=11.2.1 in the runner Python environment. The harness captures only the visible game-owned window, never the whole desktop. GPU/remote desktop capture may be unavailable or blank, in which case the audit logs a warning rather than inventing a screenshot.
6. Restart the runner process to inherit settings. Only after confirming the runner is online with the custom label, create the repository Actions variable `ALE_NATIVE_RUNNER_ENABLED=true`. Configure the `native-audit` environment with trusted branch deployment restrictions and, if desired, an approval requirement.

## Run

- A push to the trusted Phase 1 branch `feat/native-resource-audit` or `main` runs the workflow. Native execution is enabled only by the explicit variable and after the offline harness passes. PR events never run the native job.
- Until this workflow exists on the default branch, trigger via a trusted branch push. After it is on the default branch, the Actions **Run workflow** button also works for the allowed refs.
- The launched game inherits a fresh random CI run token and output directory. The temporary CI mod waits for two consecutive workshop readiness checks on the game thread, runs the same metadata scanner as `ale_ui_audit` exactly once, and atomically publishes the JSON. The normal mod does not contain any new startup scan/timer.
- The host validates report identity, workshop readiness, schema, metadata-only invariants, nonempty game object/widget/asset results and summary counts. A game exit, scan error, or missing report by the deadline fails the native job. It attempts to stop only its own process and fixture-loader process, then removes the temporary mod. Interrupted jobs may leave it behind; inspect and remove it manually only after confirming the game has stopped.
- Download `native-ui-audit-<run>-<attempt>` from Actions. The ZIP contains the fresh JSON, optional game-window screenshot, and failure diagnostics when produced. Artifacts expire after 7 days. Never upload game binaries, save data, copyrighted asset bytes, or unrestricted desktop screenshots.

## Coverage and limitations

This is a native resource-metadata integration test, not a completed native GUI acceptance suite. Workshop readiness detection uses the existing game-manager class/path observed by the player snapshot; it may need updating with game releases. The fixture's direct launch, UE4SS delayed-actions compatibility, renderer and screenshot capture must be proven on the provisioned runner. A complete widget visual comparison and preview-pipeline trace remain separate work. The loaded-object inventory does not enumerate unloaded cooked assets.

To run just the self-contained harness:

```sh
python -m unittest discover -s tests/native -p 'test_*.py' -v
LUA_PATH='AbyssalEnhanced/Scripts/?.lua;;' lua5.4 tests/native/test_ci_native.lua
```
