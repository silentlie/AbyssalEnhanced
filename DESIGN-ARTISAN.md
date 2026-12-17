# Artisan's Lapidary — design specification and iteration log

## Target
Design #3 selected by user: warm parchment, antique brass, dark leather, amethyst selection, ivory text. Reference is a concept, not a promise of identical custom art. Native Lua widgets are authoritative; browser uses their geometry and colours. Preserve all seven pages and read-only behavior.

## Iteration 1 specification
- Brass outer frame, leather header, parchment workspace; distinct dark detail/output panels on every page.
- Active tab and selected mineral use plum with gold text, inactive rows parchment with dark ink. Preserve selection text and all button labels.
- Separate catalogue heading from filters; distinct results heading and framed list/detail panels.
- Shared theme tokens in linear RGB, no imported game assets, unverified fonts, decorative textures, images or input APIs.
- Maintain original catalogue model, search, sorting, pinning, sources, requests, inventory, extraction, facets, batch plans, settings.
- Simulate at 1440x900 and 1920x1080. Both CI workflows must pass. Inspect actual rendered screenshots; revise based on evidence.
- Native font family, brush appearance, hover and focus rendering may differ; validate in game before calling native fidelity complete.

## Review criteria
All content remains legible, no obscured controls or title truncation at supported resolutions; strong active states; parchment and detail hierarchy consistent across pages; useful space for data; no regression in actions or input cleanup. Do not claim pixel-perfect concept parity. Stop after high-impact offline improvements and record remaining native-only work.

## Iteration 1 review (actual Chromium images)
Artifact 16939912906, PR run 49669737716, commit 90fef42. Reviewed catalogue and all six other pages at 1440x900. Brass frame, active plum tabs and readable palette work. Remaining: rows are still undifferentiated pipe-delimited buttons, heading/version missing distinction, reports are one flat block, settings has empty right pane, extraction and batch screenshots only show empty states. No screenshot-proven native font/texture fidelity.

## Iteration 2 revised specification
- Native six-column HorizontalBox rows: swatch, mineral, family, rank, hardness, toughness. Real slot fill weights; header shares geometry; original button row fallback if the new reflected APIs fail. Preserve all data values and click state.
- Reports have accent titles and uppercase section headings, with body paragraphs; plain text fallback. Keep full original text and all exports.
- Restore version display and add workshop notes card in settings. Reduce commission probe text size.
- Screenshot populated extraction, batch and manual commission search; assert minimum visible top-level control geometry and no truncated button labels.
- Native HorizontalBox, HorizontalBoxSlot:SetSize/SetPadding, TextBlock:SetTextOverflowPolicy are declared in supplied UHT headers. No custom fonts or illustrated specimens without verified assets; browser should not pretend those exist.

## Iteration 2 review (actual Chromium images)
Artifact 16939578726, PR run 49670303106, commit 4459f45. Reviewed catalogue at both resolutions and the six other populated pages at 1440x900. Mineral columns and swatches are readable. Header scrolls away; rows are somewhat tall, detail values remain inline; pin and detail/source selection lack distinct active appearance. Report proxy also needs to accept raw Lua strings before FText conversion at the native boundary.

## Iteration 3 revised specification
- Fixed native column header outside scroll box; fall back to plain rows without a misleading header. Slightly more compact rows.
- Gold-on-plum selected detail/source and pin controls. Keep labels unchanged; do not alter gameplay actions.
- Separate aligned property labels and values using reflected HorizontalBox slots; gold section headings; retain original single-text fallback.
- Route raw Lua report text directly to the proxy, then construct FText only at native widgets.
- Regression test fixed header visibility while scrolling and property labels. Verify both resolutions and review screenshots.
- Final acceptance is offline design quality, not proof of native FText, Slate brush tint, font, or lifetime semantics. Custom illustrations/serif font and texture fidelity remain native asset work.

## Iteration 3 review (actual Chromium images)
Artifact 16940989354, PR run 49670779580, commit a22e50e. Property values now form a clean key/value grid and active Details/Pin styling is clear. The fixed header is clipped/overflows the left panel in the simulator because a generic 100%-width flex rule overrides absolute anchors; tests confirmed visibility but not containment. Other pages retain the consistent visual system. Palette contrast calculation: ink/parchment 9.14:1, ink/row 6.92:1, ivory/button 5.50:1, gold/selection 5.70:1, ivory/leather 11.34:1; muted/parchment 4.33:1 needs improvement. These are nominal sRGB token ratios, not native rendering measurements.

## Iteration 4 revised specification
- Fix browser absolute HorizontalBox width while leaving native anchors unchanged.
- Assert fixed header and all six cells fit inside left list bounds at both resolutions, in addition to scroll persistence and interaction assertions.
- Darken muted text to improve nominal contrast. Verify report proxy text dispatch with a non-string FText test double.
- Identify the redesigned build as 1.0.0-beta.3. No gameplay changes; native runtime verification still required.
- Final screenshot review must show header containment and property grid; document remaining decorative assets/Unreal limits rather than endlessly adjusting simulated styling.

## Iteration 5 (second feedback loop) — functional page architecture
Beta.3 review: inventory, faceting and batch reports occupy wide empty panels with unstructured scroll text. Use a shared native master/detail collection with clickable records, selection state, result count, detail pane and page-scoped polling. Inventory uses translated merchant labels, field/value properties, filter/reset and explicit player summary. Facets have all/owned views and separate history; batch plans allow selecting each mineral and adding the catalogue selection. Keep exports, all raw details and no gameplay writes. Verify item selection, empty search/reset, owned methods, score history and individual batch routes. Review screenshots before refining. No new native class or asset dependency.

### Iteration 5 review
Actual Chromium artifact 16940009975 (PR run 49672548604). Reviewed 1440x900 inventory, item, facet, score, batch, commission, extraction and settings screenshots. New ledgers establish useful master/detail layouts. However, refreshed inventory screenshot still showed French because browser text assertion matched an item already present in the list; assert selected report data specifically. Auxiliary reports left an unrelated selected row highlighted. Commission and extraction still use old flat layouts. Native custom art remains unavailable; header dump confirms Widget:SetToolTipText but captured mineral Texture fields are absent.

## Iteration 6 specification
- Commission journal/offer selection with separate condition detail, three views, family and colour dropdowns with cycling fallback, manual licence-only candidate option, clear filters. No claim of verified eligibility.
- Extraction side-by-side comparison and reference, use catalogue selection/pin, swap, target/host property references and tool definitions; ambiguous-name suggestions. Preserve raw-property caveat.
- Explicit selected-row clearing for auxiliary views; native tooltips with full labels, recorded in the simulator. Fix screenshot assertions to wait for detail-specific content, not just names anywhere.
- Add modest native brass rules and nested frame to better approach the chosen style without fake browser-only textures. No new unverified gameplay APIs.

### Iteration 6 review
Actual artifact 16941957470 (PR run 49673175606, corrected commit 616470e). Reviewed 11 page/state screenshots at 1440x900: journal/offer distinction, extraction reference, refreshed inventory, facet scores, and batch route selection render correctly. First transport test failed because the acid ratio moved into two cells; corrected test asserts the exact label/value pair. Remaining cosmetic gap: square flat buttons and rectangular swatches versus the selected artisan concept. Catalogue pin currently rebuilds the entire list unnecessarily. Long labels need discoverable full text and small viewport/dense catalogue coverage.

## Iteration 7 specification
- Optional native rounded brush outlines for panels/buttons, title hierarchy and gem-shaped colour indicators. UHT confirms FSlateBrush RoundedBox, OutlineSettings, Button:SetStyle, Border:SetBrush, SizeBox overrides and Widget:SetRenderTransformAngle. Retain flat brush/rectangular swatch fallbacks; no fake texture assets.
- Decorative panels are hit-test invisible; preserve that state across tab navigation and renderer serialization.
- Pin without rebuilding the catalogue, highlight comparison mode, expose source raw pool/weight/cost/reputation values, clarify settings precedence, refuse ambiguous exact display names.
- Run Chromium at 1280x720, 1440x900, 1920x1080; stress-test a separate 106-gem synthetic fixture with long names, scrolling, tooltips and close. No claim of native game performance.

### Iteration 7 review
Partial Chromium artifact 16943055958 (PR run 49673723771, commit 40c2870). All twelve 1280x720 page/state captures were generated and reviewed. Rounded outlines and diamond indicators are rendered from production widget properties. The stacked title/subtitle clip vertically at 720p; fix their anchors. Second viewport failed the source screenshot because Reset correctly preserves selection and Ruby is above the synthetic licence. Explicitly select Agate before testing sources at every resolution. Lua and simulator transport passed. Dense catalogue browser scenario did not execute on this run.

## Iteration 8 specification
- Place title and subtitle side by side with sufficient height at 720p; assert both text blocks fit vertically on every captured screen.
- Make source screenshots deterministic by selecting a known eligible fixture explicitly; preserve actual remembered selection behavior. Add stress-pinned screenshot and status tooltip for long names.
- Version 1.0.0-beta.4; final screenshots at three resolutions plus 106-row stress case. Both CI gates required, visual review recorded before merge.
- Stop at native boundary: no unsupported external textures/font assets or gameplay action calls. Header-declared optional brushes and SizeBox need in-game verification.

### Iteration 8 review and final compact-control correction
Actual artifact 16942818218 (PR run 49674082402, commit 1ac2ec7): 38 captures across three resolutions, including both dense-catalogue states. Title and subtitle fit at 720p; long selected names are visible in the detail pane and status. Reviewed catalogue, stress case and all 1440x900 states. Remaining browser-only defect: select captions clipped because CSS padding consumed their text area. Reduce vertical padding on top-level controls and assert actual inner text space, not only control dimensions. Native UMG style remains pending game acceptance.

## Iteration 9 specification — input consistency and session restoration
- Baseline: commit 172e72c, compact control correction; Lua checks run 49674507646 and GUI simulator run 49674507656 both succeeded.
- Preserve newer simulator text edits while an older request is in flight. Distinguish unsent and unacknowledged edits; clear an edit only when its own response arrives and it has not been superseded. Keep serial event ordering and existing focus/caret restoration.
- Remember the actual current native catalogue search text on close, even when the 20 ms polling/debounce has not applied it yet. Safely fall back to the last applied query if the input widget cannot be read; do not change any game data or input cleanup behavior.
- Add a deterministic Chromium regression with two gated responses and a Lua regression for close before the debounce threshold. Retain screenshots at three resolutions, stress tests and both CI gates. Review results and document limitations before merging.

## Iteration 10 specification — reliable cross-workshop references
- When transferring a selected or pinned mineral to extraction or batch planning, retain the friendly display name only if it resolves back to the exact same row; otherwise use its stable row ID. Never silently choose a different mineral when names collide.
- Export confirmation is an auxiliary report rather than selected-record details. Clear the highlighted ledger row on successful export or export-before-read without changing the snapshot or the list.
- Apply the shared combo styling before native commission dropdowns are attached, consistent with catalogue controls; preserve cycling fallback.
- Test colliding names and ID/display-name conflicts in Lua. In Chromium exercise selected/pinned transfer, batch addition and export selection clearing, capture a representative handoff state, and preserve earlier regression checks. No changes to game data or eligibility logic.

### Iteration 9 review
Commit 02ec171: Lua and Chromium passed (PR runs 49678342524, 49678342600); artifact 16944023131 contains 38 screenshots. Visually reviewed all 14 compact 720p states, full catalogue, commission journal, settings and dense pinned state. Dropdown captions now fit. The commission colour-probe instruction wraps and clips above its results panel at 720p; other report bodies intentionally scroll. The deterministic delayed-response test passed.

### Iteration 10 first review
Commit 345e382: Lua passed (49678515767); GUI job 49678515745 failed after successful selected/pinned transfer, comparison and inventory export checks. The extraction screen correctly preserved its prior comparison, but the existing test still expected the initial empty report. Assert its permanent subtitle instead. No state reset needed.

## Iteration 11 specification — readable commission guidance
- Shorten the commission colour guidance to one visible line, preserve the exact native probe command in a tooltip and Settings workshop notes, including the save-first warning.
- Add a browser geometry check for the commission guidance and the Settings notes; check tooltip content and permanent instruction text. Preserve the existing layout, functional tests, game-read-only contract and all three viewport captures.
- Fix the stale extraction test expectation from iteration 10. Review actual screenshots and require both workflow gates before treating the loop as complete.
