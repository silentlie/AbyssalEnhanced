# Phase 1: native visual polish

Baseline: actual UE5.7 / WARP run 49992709664, candidate 3898e1f. Reviewed all seven populated pages and compact catalogue/inventory captures at 1280x800 and 960x540.

## Observations and acceptance

- Shared detail reports: text touches panel edges; headings and sections run together. Add 10/12 unit insets, top spacing, section spacing, and preserve all report lines and fallback rendering.
- Catalogue and extraction: property values need sufficient wrapping space. Use 56/44 label/value allocation, preserve structured mineral columns.
- Commissions: fourth visible record was clipped and status wrapped into the list. Allocate more vertical space to the record list and status; retain independent scrollable detail.
- Inventory and faceting: long internal asset identifiers dominate useful content. Keep complete identifiers but separate into ASSET REFERENCE section.
- Batch planning and settings: retain functionality and palette; shared report polish improves planning readability. No change to gameplay logic or preferences.
- Long initial instructions: use body text rather than oversized headings; preserve underlying wording.

Verify on exact candidate: Lua regressions, browser simulator, native acceptance at both existing sizes; capture and review populated reports. Visual sentinel differences are expected and require review, not automatic baseline replacement. No claim of full responsive coverage beyond tested resolutions. No merge until native comparison is reviewed.

## Second visual revision (iteration 11)

Baseline run 50000646696 passed all tests. Native 960x540 captures still show grey closed combos, dense body text and low hierarchy between property labels and values. Retain existing control geometry and native popup row spacing. Use optional reflected ComboButtonStyle brushes with light parchment fill, dark foreground; preserve established popup text style and fallbacks. Reports use 19-unit body/value text, distinct label colour, modest line spacing, section gaps and smaller muted asset references without dropping the full path. Remove duplicate blank before inventory asset reference. Simulator reflects the closed dropdown brush and left-aligns values. Verify all four compact dropdowns, search, source filter, populated pages, and screenshot set dimensions; review actual new captures before approval. No merge or baseline replacement on passing CI alone.
