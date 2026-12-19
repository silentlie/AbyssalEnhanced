# Abyssal Lapidary Enhanced 1.0.0-beta.4

Read-only native companion for Abyssal Lapidary on Windows, built with UE4SS Lua and Unreal UMG. Initial baseline tested with UE4SS 4.0.0 and Unreal 5.7.4. See [architecture](ARCHITECTURE.md), [roadmap](ROADMAP.md), [development](DEVELOPMENT.md) and the [native resource audit](docs/native-resource-audit.md).

## Install
Close the game and back up saves. Use an authorised game installation with working UE4SS. Copy the inner AbyssalEnhanced directory into GCMC\Binaries\Win64\ue4ss\Mods\. Confirm enabled.txt, Scripts\main.lua and output\ exist. For the existing dev checkout, from Win64:

```cmd
git -C ue4ss\AbyssalEnhanced-dev pull --ff-only
xcopy ue4ss\AbyssalEnhanced-dev\AbyssalEnhanced\Scripts\*.lua ue4ss\Mods\AbyssalEnhanced\Scripts\ /Y /I
```

F1 opens the native application in the workshop; F8 is the keyboard fallback. F10 opens the development console; ale_help lists commands. Catalogue search, family/rank/display colour, sorting, licence candidate filter and details/sources work from the main page. Integrated beta adds read-only quest and inventory snapshots, merchant definitions, extraction comparisons, facet definitions and history, and batch source plans. See TESTING-BETA.md for scope and acceptance. Actual gameplay automation, full commission eligibility, current stock and storage remain unverified. Settings supports remembering filters during a session and a default licence filter. Save preferences explicitly to output/ui-config.json. Optional ModMenu v1.4.0 (shared/ModMenu/ModMenu.lua) is settings only: ale_modmenu then F11. No external GUI library is required for F1.

## Diagnostics
ale_export, ale_sources, ale_player, ale_discover and ale_ui_audit write timestamped local JSON in output/. Review before sharing. Ctrl+F9 exports minerals. Expected baseline counts: 163 mineral rows, 156 visible, 106 gems, 86 modifier rows; may change with game updates. Use tools/validate_export.py to compare against local FModel exports. Run python tests/run_ci.py with Python and Lua 5.4/luac on PATH. No original game data is bundled.

## Limits and removal
Pool evidence is not stock, reputation eligibility or exact occurrence probability. Display colours are not commission categories. UI input restoration, map transitions and native rendering need ongoing runtime testing. No gameplay automation. Close the game and move the installed mod folder out of Mods to disable; preserve output if wanted. No game binaries or saves are modified.
