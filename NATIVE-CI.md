# Homelab native acceptance (experimental)

## Contract

This complements, never replaces, hosted Lua and Chromium checks. It tests a locally installed authorised copy of the game on the isolated Windows Server console runner (UE 5.7.4 / UE4SS 4.0.0 / DX11 WARP). No game binaries, original saves or private header dumps are uploaded. Native runs use the exact checked-out repository revision; the installed Scripts directory is restored afterwards. CI-only Lua observers are appended to staged copies, not shipped production modules. The workflow is restricted to the experimental branch and has no pull-request trigger.

## Preconditions

- Runner labels: self-hosted, Windows, X64, homelab, ue574, warp.
- Active unlocked console session owned by non-admin ci-runner. No RDP during a test; leave the console runner online.
- Close any manually started game. Do not interact with the console during a job.
- Existing dedicated test-account save at %LOCALAPPDATA%\GCMC\Saved\SaveGames. A local immutable-by-convention baseline is bootstrapped on the first run at C:\UnrealCI\Fixtures\Workshop\SaveGames. Only do this on the CI profile, never a personal account. Refresh the fixture deliberately when the workshop baseline changes.
- The game and UE4SS must already be installed at C:\UnrealCI\Games\AbyssalLapidary\GCMC\Binaries\Win64.
- Title Continue coordinates are calibrated to the previous 1280x800 console capture. Different aspect ratios, changed game menus, save incompatibility and modal dialogs must be treated as failures, not ignored.

## Acceptance

1. Startup heartbeat from the actual UE4SS Lua mod; verify WARP runtime and native world rendering disabled.
2. Continue to workshop; require live numeric licence from the production player reader.
3. F1 opens real native viewport with positive catalogue count. Reset and filter; type Amethyst, pin the selection, type Citrine and compare. Require comparison report evidence.
4. Visit all seven native tabs and capture each. Pause and resume explicitly; confirm actual game state. F1 closes and F8 independently opens/closes.
5. Record staged assertions and screenshot candidates. Reject blank captures; capture only the foreground game client, not the surrounding desktop. Review visible layout separately; pixel diversity alone is not a geometry check.
6. Terminate only the test-launched process and restore original Scripts and SaveGames in finally. A successful run must not leave a recovery directory.

## Recovery

A cancelled run, VM crash or failed restoration can leave C:\UnrealCI\Recovery\active-native-run containing the original Scripts and/or SaveGames directories. The next run refuses to start when that marker exists. Stop the runner and game before inspecting. Restore those original directories to their former paths after moving the staged directories out of the way. Never delete the recovery directory until original files are verified. Use Proxmox snapshots as an independent recovery layer.

## Review loop

Check the latest Lua and browser gates, then the native job logs, result.json, stages.txt and PNGs. Inspect screenshots for column alignment, clipping, text contrast, navigation, focus and control size. Separate UI regressions from observer, fixture or WARP failures. Record confirmed defects with a screenshot and exact commit, add a focused regression test, implement the smallest correction, repeat. No automatic code changes or merges based solely on pixel heuristics. Additional resolutions and native geometry assertions are follow-up work after this first baseline passes.
