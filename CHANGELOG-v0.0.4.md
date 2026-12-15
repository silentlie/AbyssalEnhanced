# v0.0.4 — ore composition export

v0.0.3 in-game validation: 20 merchant definitions, 85 supply lines, 131 ore definitions, 208 selling entries. 207 resolved references, all joined to an exported ore. Player licence and quest count successfully read with zero player diagnostics. No exported game data committed.

- Correct the reflected CostPerVoxel override property name using the workshop metadata.
- Require cost/currency overrides only when their respective flag is true. Retain missing ore reference diagnostics.
- Extend ale_sources schema to 2 with raw generation fields, five mineral pools, local and external SDF configuration pools, and nodule map where exposed.
- Do not assume that every candidate can spawn or that pool weights are equivalent to final probabilities. No inferred chance calculations or claims of actual stock. Structure table contents and exact SDF precedence remain unverified.
- Extend mocked regression tests (not executed in this revision).
- No new gameplay actions, automation, or interactive UI.

Deploy the updated Lua scripts and run ale_sources in the workshop. Upload the new runtime-sources JSON. No need to repeat ale_player unless the licence changes.