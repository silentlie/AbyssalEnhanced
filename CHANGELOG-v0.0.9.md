# v0.0.9 — reusable GUI primitives and optional ModMenu evaluation

The normal F1 catalogue still uses our validated native UMG path. F8 remains the keyboard fallback. Shared theme, widget factories, button sampling and optional style adjustments are in ale_theme.lua and ale_widgets.lua. No changes to data extraction, game rules, or the normal modal lifecycle. Search focus and dropdown row contrast are best-effort reflected styling, not guaranteed until tested in-game.

## ModMenu trial (optional)
Install the official ModMenu v1.4.0 runtime from https://github.com/mattdavida/ue4ss-ModMenu/releases/tag/v1.4.0 . Extract ModMenu.zip into ue4ss/Mods; verify shared/ModMenu/ModMenu.lua exists. The release lists SHA256 ba3856316417aa8dacf7b5242bba22346fe64e5cee1dcdebcb9bb0a08521c1f5. Keep existing UEHelpers; no automatic downloads or vendored third-party code. Upstream is MIT licensed.

In the workshop with game menus closed, run ale_modmenu in F10. It lazily requires ModMenu and checks the public API. Test search, family/rank, licence-only, searchable gem selector, details and sources. F11 toggles the trial once initialised; close using its own Close button or F1/F8 to switch back. F11 may conflict with other software; restart without invoking ale_modmenu to disable the experiment. The trial is disarmed when switching to F1/F8 or loading maps. Re-run ale_modmenu to refresh the licence snapshot. No permanent adoption yet. The upstream framework owns its own input and hooks; compatibility is not guaranteed and cannot be fully simulated. Do not change maps while the experiment is open until verified.

CI mocks the public API, not the external runtime. The trial is a docked single-column settings-style catalogue, not a replacement for our master-detail layout. Future adoption depends on native compatibility, theming and input restoration. Game-specific commission colour matching deferred.
