# Offline GUI simulator

This development-only simulator runs the production ale_interactive.lua, ale_widgets.lua,
ale_shell.lua, ale_views.lua, model and presentation modules inside Lua 5.4. It replaces
the Unreal boundary with a strict mock that records widget trees, visibility, normalized
anchors, colours, styles and input events. A loopback-only Python server renders the
tree as interactive HTML. Clicks, text and dropdown changes go back to the actual Lua
callbacks and polling loop, rather than reimplementing the application in JavaScript.

The game-data boundary is synthetic: 12 example gemstones and one host, example sources,
quest records, inventory, facet and tool definitions. Exports and preferences are
simulated in memory, not written to the game. Never install the simulator in UE4SS.

## Run locally

Install Python 3.10+ and Lua 5.4, then from the repository root:

```cmd
python tools/gui_simulator/server.py
```

Open http://127.0.0.1:8765/ in a browser. If Lua is not in PATH:

```cmd
python tools/gui_simulator/server.py --lua "C:\path\to\lua54.exe"
```

Stop with Ctrl+C. Use one browser tab; the simulator has one shared session.
It binds only to 127.0.0.1 and does not load any game assets or user saves.
It does not start the game. Python and Lua are required locally, not by the mod.

## Automated testing

```cmd
python tests/test_gui_simulator.py
python -m pip install playwright==1.56.0
python -m playwright install chromium
python tests/test_gui_browser.py
```

GitHub Actions runs the Lua regression gate plus the Browser GUI simulation workflow.
The browser job runs real Chromium clicks, typing and navigation at 1440x900 and
1920x1080, and uploads screenshots of each page and mineral comparison. Screenshots
are for inspection, not pixel-perfect baselines. Require both checks on main if
repository rules permit. No gameplay installation or new mod release is needed.

## What this proves and does not prove

It exercises production Lua GUI construction, state, buttons, filters, comparisons,
navigation, mock snapshot rendering and cleanup. Browser layout approximates the
normalized UMG anchors and scroll containers; font metrics, native Slate styling,
focus, frame timing, actual Unreal reflection and native object lifetime cannot be
verified here. It cannot validate actual game data, commission matching, or game
actions. Keep in-game acceptance tests for those boundaries.
