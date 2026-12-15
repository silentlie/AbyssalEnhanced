# v0.1.0 — application foundation

- Accepted architecture and versioned roadmap; updated installation and development docs.
- Shared application navigation and reusable keyed scroll list. Catalogue and settings implemented; remaining pages explicitly unavailable.
- Preserve catalogue query, filters, sort and selected ID within the game session, validate against fresh data on reopen. No cached Unreal objects retained.
- Native settings for session filter memory and default licence-only filter, explicit local JSON save. Preferences schema is generated canonical JSON; invalid file uses defaults. Existing config backed up when replacing.
- Optional ModMenu is settings-only; F1 and F8 remain independent.
- No gameplay actions or new game APIs. Full multi-column data grid, exact commission colour matching and commission reader deferred. Native tab visibility, settings, actual disk location and lifecycle require in-game acceptance.
