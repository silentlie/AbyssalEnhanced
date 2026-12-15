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
