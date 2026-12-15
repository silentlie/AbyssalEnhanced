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
