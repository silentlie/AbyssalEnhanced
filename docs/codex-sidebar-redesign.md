# Codex sidebar redesign

Target: the two supplied dark-fantasy catalogue references, retaining the existing seven-page game-native mod and read-only logic. Baseline 50b0816 (iteration 11). Use persistent vertical navigation, dark shell, brass title plaque, parchment work area, expanded catalogue table with colour and pin indicator, separate inspector hero, light report, and bottom Pin compare / Compare actions. Remap existing six non-catalogue pages into the shared workspace, preserving their functionality.

Native art: reference-only allowlist from run 50014139566; validate exact Texture2D identity, bind to isolated UMG Image, never redistribute game assets. Codex paper uses low opacity, tab frame/ribbon and ornament add subtle decoration. The frame is a decorative resource, not a claim of a gem portrait. The game scan found no usable visible-gem DataTable texture references; use real approximate colour swatches rather than invented art. Keep existing readable font until native font coverage is proven. No fake checkboxes, multi-select, fabricated stats, or unimplemented Tools filter: the references' star is the existing single comparison pin; the existing licence filter, sort and source actions remain. 

Acceptance: exact candidate Lua/browser/native at 1280x800 and 960x540; validate sidebar separation, eight table children, resource fallbacks, pin and compare, navigation, actual resource-binding metadata and screenshot review. Artwork rendering and compact text clipping still need native review. Do not merge merely on passing automated tests.

## Iteration 13: screenshot-driven refinement

Prior native run 50030786893: title aligned right (Unreal Centre enum is 1); stretched Codex book graphic is distracting and is removed from content panels; text on compact report wraps excessively; navigation icons overlap labels; use flat readable parchment, compact property sizes, wider label cells, and optional reflected nine-slice Box brushes for the original tab and ribbon frames. Do not claim nine-slice visual success until actual screenshot review. Try original sphere asset tinted by real mineral colour; explicitly an approximate symbol, not a portrait. Keep readable engine font pending native specimen review; do not invent icon artwork or use irrelevant item icons. All gameplay functions unchanged.

Second refinement: native icon gutter reserves 24 units in each button style; genuine ornament variants are used as abstract markers for pages without a verified semantic icon. Readable labels remain authoritative. Compact inspector body is 17 units with 19-unit section headings. Candidate is subject to visual and functional regression.


## Iteration 14: native screenshot-driven contrast and preview refinement

Native UE5.7.4 captures at 1280x800 and 960x540 (45 images, 333 assertion milestones) showed three avoidable presentation defects: unselected catalogue rows inherited the selected Codex texture and made dark text hard to read; tab-frame art sat above button labels and reduced their contrast; and the hero's square Border swatch obscured the circular native sphere asset. The search field also inherited an oversized default font.

Refinement:
- Keep unselected catalogue rows as flat parchment with dark ink; apply the original Codex selected-row frame only to the active row.
- Preserve each full-width navigation hit target and game texture, but draw its readable label above the frame and keep an accessible button name.
- Remove the square swatch fill so the real tinted sphere and native faceted icon form the layered preview.
- Set the editable search field's reflected font to the verified body font at 16 units, with existing foreground fallbacks.
- Keep all data, filters, seven pages, comparison pin, and read-only gameplay behavior unchanged.

Acceptance: offline Lua regression, browser interactions/screenshots, and the dedicated UE5.7.4 native runner at exactly 1280x800 and 960x540. The sphere/icon combination is an illustrated native-asset preview, not a live 3D render. Review new game captures before merging.
