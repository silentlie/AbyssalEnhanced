# Abyssal Enhanced v0.0.2 — discovery update

All gameplay features remain read-only. No original game assets, DLLs or runtime exports are bundled.

## Changes
- Scan the whole loaded object list without allowing Function, DelegateFunction or Package metadata to exhaust the instance budget.
- Separate per-category limits for classes, live-instance candidates, assets, structs and enums; report omissions; sample up to eight instances of each class per group.
- Record function parameter metadata for request, merchant, inventory and player classes where the UE4SS reflection API exposes it. No game functions are invoked by discovery. Instance context labels are path-based heuristics, not a guarantee of active player ownership.
- Display known heat-effect and modifier enum labels (numeric runtime values are preserved in JSON).
- Attempt text wrapping in the existing experimental overlay; if unsupported, keep the original behavior.

## Deploy
Close the game. Pull the updated Git repository. From Win64, with the dev repo located at ue4ss\AbyssalEnhanced-dev:

```cmd
git -C ue4ss\AbyssalEnhanced-dev pull --ff-only
xcopy ue4ss\AbyssalEnhanced-dev\AbyssalEnhanced\Scripts\*.lua ue4ss\Mods\AbyssalEnhanced\Scripts\ /Y /I
```

Existing enabled.txt and output directory are unchanged. Keep a backup of v0.0.1 scripts or use Git to restore them.

Launch, load a save into the workshop, open F10 and enter `ale_discover`. Check the log for `Discovery v2` and upload the newly generated discovery JSON. Open the merchant and commission panels before repeating the command if additional widget metadata is needed. The command is manual and may briefly stall the game; no continuous scanning.

## Verification
Offline Lua regression tests with the original FModel inputs and mocked object reflection: passed for the v0.0.2 patch. The crowd-out test includes 2,500 function objects followed by real-instance candidates; the latter are still found. Also tests per-class sample limits and signature capture. The v0.0.2 patch itself is not yet tested inside the game. Fully interactive UMG, live state access and automation are not part of this patch.
