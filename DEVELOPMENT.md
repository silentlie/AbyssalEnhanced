# Development and testing

Run locally from repository root with Python 3, Lua 5.4 and luac 5.4 on PATH:

```
python tests/run_ci.py
```

The runner compiles every Lua script and test, then runs each test_*.lua in a fresh interpreter. All fixtures are synthetic. No game installation, dumps or secrets are needed. The optional tests/run_offline.py with local FModel exports remains separate.

## Merge gate

1. Create a feature branch and pull request; do not commit untested changes directly to main.
2. Require a successful **Lua regression gate** check for the current PR revision. Do not merge queued, failing, skipped or stale checks.
3. After merge, deploy scripts from main. Test real UE4SS/Unreal behaviour separately.

For server-side enforcement, a repository administrator should protect main (Settings > Rules > Rulesets, or Branches), require a pull request, require the Lua regression gate status check and disable bypass/force pushes. Private repositories may require a paid GitHub plan. The workflow alone cannot enforce a merge rule. No branch protection is configured by this commit.

## In-game acceptance

- Load a workshop save; confirm the version and startup message in UE4SS.log.
- F8 opens and closes, F2 catalogue, F4/F5 selection, F3 and Ctrl+F3 sources, Ctrl+F4 details, F6/F7 pagination.
- Confirm no text overflow or unexpected game input; load another map and repeat.
- Verify no new Lua errors. Never treat synthetic tests as proof of native UI geometry, Unreal reflection compatibility, performance or game safety.

Add a regression test for each confirmed defect before modifying behaviour.

## Architecture

Follow [ARCHITECTURE.md](ARCHITECTURE.md) and [ROADMAP.md](ROADMAP.md). F1 application acceptance: navigate all tabs; ensure hidden pages cannot receive clicks, preserve search/filter/selection on return and reopen, reset, save preferences, restart and verify preferences, close and verify movement, repeat after map transition. Optional ModMenu settings must not be required for F1. F8 remains independent. Test UI components with synthetic mocks and actual game separately. The CI merge policy is procedural unless repository rulesets are enabled.


## Native resource and widget audit

In a stable workshop session, open the in-game console and run:

```
ale_ui_audit
```

The command writes a timestamped `runtime-ui-audit-*.json` report to the mod's `output` directory. It inventories currently loaded game-package assets and records reflected properties/functions for loaded WidgetBlueprintGeneratedClass objects and loaded `WidgetTree` child names/types. It does not load or instantiate assets, invoke game functions, modify widgets, or export proprietary asset bytes.

The scan traverses loaded Unreal objects and may hitch. Run it manually or once through the existing native CI harness after workshop readiness; never at startup or on a repeating timer. It is not a complete cooked-asset registry and reflected metadata does not prove a widget's visual tree, runtime dependencies, bindings, or standalone safety. Review [the native resource audit](docs/native-resource-audit.md) before attempting controlled widget previews.

The synthetic regression suite covers report grouping, asset filtering, widget property/function metadata and command registration. Native UE4SS compatibility and in-game performance still require a real game run.

The dedicated WARP-based native CI workflow lives on `experiment/homelab-runner-preflight` (see its `NATIVE-CI.md`). Reuse its installed Windows game, UE4SS, isolated fixture and `ci-runner` account. No second runner or provisioning workflow is required. Pin the candidate SHA and collect the full audit JSON as native test evidence.
