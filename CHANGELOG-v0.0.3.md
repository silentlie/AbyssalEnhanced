# v0.0.3 — focused runtime readers

Manual, read-only development commands. No gameplay operations or save mutations.

- `ale_sources`: export loaded ore merchant and supply-line definitions, actual opening licence levels, selling-entry weights, price overrides, reputation requirements, and referenced ore identities. No claim of stock availability or gem occurrence probabilities. Missing or unsupported values are logged as diagnostics, not fabricated.
- `ale_player`: invoke the discovered ReadLicenseLevel getter on the unique workshop Mineral Hunter manager; read the quest array length if available. Quest count is not the count of active commissions. No write calls.

Run in the workshop. Upload the resulting runtime-sources and runtime-player JSON files. The code uses discovered reflected properties, but its in-game marshalling has not yet been tested. Native commission matching and interactive widgets are deferred until their inputs are verified. No original assets or raw discovery files are included.
