# Architecture (accepted v0.1.0)

## Decisions
- UE4SS Lua, native Unreal UMG, Windows. Primary UI is ALE's own reusable widget framework; no mandatory GUI dependency. Optional ModMenu is settings only. No browser/server/native DLL required.
- Runtime reads through explicit game adapters. Pure model and presentation modules consume copied data, not Unreal references. Use game-native matching functions only after signature and behavioural validation.
- Application shell owns navigation; individual views own view state. A single modal owns cursor/input and its timer. Close and map pre-hook release native references; no polling while closed. GameOnly restoration is an assumption until broader runtime tests.
- Catalogue filters are primitive session state; game data, licence and source cache are rebuilt on relevant lifecycle changes. Local preferences JSON only (schema 1). Explicit save; no game save mutations.
- Shared components: theme, widget factories, navigation, selectable scroll list. Add genuinely reusable controls when a second module needs them. Avoid duplicating domain logic.
- Read-only by default; automation separately opt-in, disabled by default, preserves normal costs/progression, has stop conditions. No gameplay actions implemented yet.
- GitHub main is integration source of truth. Feature branches, PRs, successful current CI, runtime acceptance. No raw game assets, dumps or saves in Git.
- Approximate display colour is not commission classification. Pool matches are candidate evidence, not verified stock, reputation eligibility or probability.
