# Abyssal Lapidary Enhanced v0.0.1

Phase 0: discovery and read-only native Codex proof of concept. Target: UE4SS 4.0.0, Unreal Engine 5.7.4, Windows, Abyssal Lapidary v1.0 (engine and game version reported by the supplied logs/install). Not a finished mod; Unreal calls need testing on your game. No game executables, original assets, extracted game datasets, third-party DLLs, or save files are included.

## Install

1. Close the game. Use an authorised installation and back up saves. UE4SS should already be installed and working.
2. Extract this ZIP. Copy the **AbyssalEnhanced** folder (not the outer ZIP folder) into `GCMC\Binaries\Win64\ue4ss\Mods\`.
3. Confirm `Mods\AbyssalEnhanced\Scripts\main.lua` and `Mods\AbyssalEnhanced\enabled.txt` exist. Keep the `output` folder as well. Do not replace any UE4SS or game files. If the mod is already installed, move the old mod folder outside `Mods` before copying the new one.
4. Launch the game, load a save and enter the workshop. Open the UE console with F10 (the prior UE4SS log shows this is the ConsoleEnabler key). If it does not open, try tilde; check ConsoleEnablerMod is enabled in your UE4SS install.
5. Enter these commands one at a time:
   - `ale_help` — lists supported commands.
   - `ale_export` — reads mineral and modifier tables, writes local JSON and reports missing fields/errors.
   - `ale_find amethyst` — searches live-read catalogue; `ale_info Amethyst` shows details.
   - `ale_discover` — collects loaded game object and class metadata. Run once while in the workshop; a short hitch is possible. It is not a scan of every packaged asset.
6. Optional, only after the above work: enter `ale_ui` to attempt the native UMG overlay. Close the console and use F8 to toggle the overlay; F6/F7 page results while the overlay is visible. It is intentionally non-interactive with the mouse and does not change input mode. Console searches update the overlay. `ale_ui_off` disables it for the current session. If UI creation fails, use the console path; if it crashes the game, restart and do not run `ale_ui` again until the issue has been diagnosed.

## Commands and outputs

| Command | Description |
|---|---|
| `ale_help` | Commands |
| `ale_status` | Runtime snapshot status |
| `ale_export` | Refresh and export minerals + modifiers |
| `ale_find <name>` | All visible minerals |
| `ale_gems <name>` | Gemstones only (rank greater than zero) |
| `ale_family Crystal` | Exact material family, distinct from NobleCrystal |
| `ale_info <name or id>` | Details, heat effects and base modifiers |
| `ale_next`, `ale_prev` | Paginate |
| `ale_discover` | Loaded object/class metadata; no player values |
| `ale_ui`, `ale_close`, `ale_ui_off` | Opt-in overlay, close, disable |
| Ctrl+F9 | Export without console |

Exports go into `ue4ss\Mods\AbyssalEnhanced\output\` (runtime probes common working-directory layouts). Files are timestamped and not intentionally overwritten. `runtime-minerals-*.json` is a new runtime snapshot schema, not a drop-in replacement for the old Docker companion JSON. `discovery-*.json` contains loaded object names, classes, reflected property/function names, not memory addresses intentionally requested by this mod, and no save contents. It may include incidental object names; review before sharing publicly. Log messages are prefixed `[AbyssalEnhanced]` in `UE4SS.log`.

## Test expectations

The existing FModel v1.0 exports contain 163 mineral rows (156 Codex-visible; 106 visible gems) and 86 modifier rows. Counts may change with game updates. A valid runtime export should match the same build. Check `diagnostics` for incomplete fields and row failures. `Color` contains stored linear RGB/A values, not the FModel-derived HEX or commission colour labels. Runtime enum fields may be numbers rather than FModel symbolic names. A missing property is omitted, never replaced with an assumed zero. Modifier GUIDs are not exported.

To compare the runtime snapshot against the two local FModel exports:

```cmd
python tools\validate_export.py runtime-minerals-EXAMPLE.json DT_MineralMaterial.json DT_MineralModifiers.json
```

Replace the example path with the real output file. The validator checks row IDs and selected properties, colour/optics/explosion values, heat-stage and crystal-habit counts, modifier keys/values, and diagnostics. It is not a complete gameplay validation. `tests/run_offline.py` exercises the same conversion against the supplied FModel references with mocked Unreal calls (Lua 5.4 required). No game is launched by these tests.

## Disable / remove

Close the game, move `AbyssalEnhanced` outside `ue4ss\Mods` (or delete only that folder, keeping any exports you want), and relaunch. No game save or original asset is modified by the mod. UE4SS and its other mods are outside this package's scope.

## Limitations and roadmap

- Verified offline: Lua syntax, pure Lua search and JSON, mocked runtime table reads and console commands, selected properties compared against the supplied FModel exports.
- Not verified: UE4SS runtime marshalling, actual console bindings, native UMG construction, performance, Windows execution, and compatibility after map changes. Native crashes cannot always be caught by Lua error handlers. The UMG test is off until explicitly enabled.
- Live inventory, merchant and licence readers, commissions, facet recipes, actual colour classification and extraction predictions are not implemented. Discovery is meant to establish their real class/function names. No gameplay automation is present, nor are there money/durability/progression modifications.
- Next milestones: verify this snapshot, inspect discovery output, build version-specific live adapters, expand the native UI, then implement independently opt-in automation with vanilla costs and stop conditions.

## API references

- https://docs.ue4ss.com/v4.0.0/lua-api/classes/udatatable.html
- https://docs.ue4ss.com/v4.0.0/lua-api/global-functions/loadasset.html
- https://docs.ue4ss.com/v4.0.0/lua-api/global-functions/registerconsolecommandhandler.html
- https://docs.ue4ss.com/v4.0.0/lua-api/global-functions/executeingamethread.html
- https://docs.ue4ss.com/v4.0.0/lua-api/classes/tarray.html
- https://docs.ue4ss.com/v4.0.0/lua-api/classes/tmap.html
- https://docs.ue4ss.com/v4.0.0/lua-api/classes/ustruct.html

The experimental UI uses a runtime-created UMG widget tree, a pattern used by other UE4SS mods, not an Abyssal-specific verified API.
