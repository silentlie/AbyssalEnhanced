# Integrated beta acceptance (1.0.0-beta.1)

This is one install for testing every module; not stable 1.0.0. Save first. Use F1 in workshop, F8 fallback. Test all tabs in the same session; keep logs. Export files only when data is missing or incorrect.

- Catalogue: search, family/rank/display colour, sort and direction, pin/compare, sources, reset, reopen.
- Commissions: read quest records, inspect raw conditions, manual candidate search, export. For the separate native colour experiment choose a known colour condition index from the snapshot. Save first and close F1. Run ale_native_colour RECORD CONDITION confirm in F10; compare its matches with the actual game. It may fail or crash due to unsupported reflected structs; it is not run automatically.
- Inventory: read character Items, filter, export, merchant definitions. Verify against game inventory; storage, detailed gemstone metadata, current stock not promised.
- Extraction: compare Amethyst and Calcite (or any two known minerals), read tool definitions, check raw ratios/heat/hazards. No exact tool ranking or validated safety thresholds.
- Faceting: read facet definitions and score records, check against known results; mineral modifiers.
- Batch plans: enter Amethyst, Diamond, Ruby; build plan and export; no game actions.
- Settings: change and save UI preferences, reopen, restart and check. Check movement after closing and map transition.

CI covers mock readers/models and existing UI; native integration and performance remain unverified. Unknown data must remain unknown. Stable release requires acceptance and validated action APIs, not merely a version number.

## Beta.2 targeted stabilisation
Read quest records again; journal and offers are separate (may overlap). Authored quests show names; requests show nested conditions, enum labels and rewards. Native colour probe accepts only journal Mineral_Color conditions; save before explicit use, no automatic native matching. Verify Pin compare shows the selected name in status and Clear pin resets it. Verify inventory names and owned facet metadata. Soft facet references may remain unresolved and are reported. Header dump remains local. Live stock, storage, full matching, probability and automation are not implemented by this patch.
