# v0.0.6 - compact keyboard catalogue

Validated v0.0.5 in-game: Amethyst 5 and Diamond 8 licence-3 candidates. Screenshots showed severe overflow and untranslated assets.

F8 opens/closes; F2 resets to catalogue; F4/F5 move selection; F6/F7 page; F3 finds current-licence candidates, Ctrl+F3 all candidates, Ctrl+F4 details. Existing console commands remain. All keys except F8 and existing export shortcut require visible overlay. No input capture, mouse/focus changes or gameplay actions.

Three compact source rows per page, seven catalogue rows, six detail lines; attempt size 18 font and ClipToBoundsAlways on mod-owned border. Best-effort translations are display labels, not verified official localisation. Raw identifiers remain in exports. Clipping/font calls may fail on the installed UE4SS build; log fallback. Mouse-driven widgets deferred. Runtime and regression execution pending.
