# Roadmap

| Release | Scope | Status |
| --- | --- | --- |
| 0.0.x | Runtime extraction, source finder, native GUI and CI | Initial in-game validation complete |
| 0.1.0 | Application shell, shared navigation/list, session state, local UI settings | Implemented; runtime acceptance pending |
| 0.2.0 | Complete catalogue, verified colour categories and source coverage, table columns and sorting | Planned |
| 0.3.0 | Live commission reader and native matching | Planned |
| 0.4.0 | Inventory and merchant integration | Planned |
| 0.5.0 | Extraction planner | Planned |
| 0.6.0 | Faceting and jewellery assistant | Planned |
| 0.7.0 | Optional quality-of-life automation | Planned |
| 1.0.0 | Stable public release | Planned |

Release gates: passing CI, in-game validation of native APIs and input lifecycle, documented known limits. Planned pages display explicit unavailable messages and perform no gameplay reads or actions. Do not infer commission rules, prices, or occurrence probability from unrelated data. Prioritise validated gameplay functions over cosmetic rewrites.

## Integrated beta
1.0.0-beta.1 combines usable read-only foundations for all planned pages in one test build. It does not mark 0.2–0.7 scope complete: native full commission matching, inventory storage/live stock, precise extraction and faceting formulas, and actual gameplay automation remain open. Stable 1.0.0 requires successful in-game acceptance. See TESTING-BETA.md.
