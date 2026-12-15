# v0.0.8 — catalogue refinement

- Live search, debounced for eight 20ms polling intervals; Search button retained.
- Native family, rank, display colour and sort dropdowns with cycling-button fallback if construction fails. Sort ascending by chosen property, missing values last. Reset clears filters. Shorter labels and nonwrapping buttons; left-aligned row text where supported. Reset scroll after filtering.
- Dark foreground on existing light search box, optional reflected API; warm dark palette. Native styling and combo selection require in-game validation.
- Display-only rounding to six significant digits; raw JSON unchanged. Grouped details include hardness/toughness, price, physical/acid factors, heat effects, modifier multipliers/addends, description and additional thermal/durability properties when present. No inferred chemical or thermal safety thresholds. No spurious None target.
- Approximate display colour categories derived from stored linear RGB converted to sRGB. They are not commission classifications; exact colour matching and active commissions remain deferred. No stock, reputation or probability claims.
- F1/F8 and input handling unchanged. New synthetic tests for filter/sort/reset/colour/detail formatting and dropdown fallback. Native testing still required.
