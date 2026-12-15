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
