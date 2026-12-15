# v0.0.5 - gemstone source finder

The v0.0.4 workshop snapshot confirmed 131 ore composition records and only one unresolved selling entry. The finder joins positive-weight raw pools to loaded supply definitions. It does not calculate actual occurrence probabilities, resolve all generation rules, or check reputation, actual merchant stock, or merchant availability.

Commands:
- ale_where Amethyst: current licence filter, supply-line candidates only.
- ale_where_all Amethyst: all supply-line candidates plus direct merchant definitions (excluding OB assets).
- ale_sources_refresh: refresh cached source definitions; rerun search afterwards.
- ale_ui: display current search in the experimental native overlay. F6/F7 page, F8 toggles once enabled.

The source snapshot is cached per map; current licence is reread on search. Source queries accept visible mineral names or internal IDs and support partial matching if no exact match. Missing matches are not proof a mineral is unobtainable. Some ore/merchant names remain untranslated; source rows use asset identifiers. No raw game data included. No gameplay changes. Mock tests added; not executed in this commit. In-game testing pending.
