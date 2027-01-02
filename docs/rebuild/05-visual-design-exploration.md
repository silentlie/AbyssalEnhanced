# 05 — Visual design exploration (Phase 1H §8)

Status: INVESTIGATION RECORD + rendered evidence. Aesthetics are a **mandatory
acceptance criterion** (directive §8 / correction): generic developer-tool
interfaces, debug panels and default framework styling are disqualifying. Every
external claim cites a primary source; in-repo claims cite files readable on
`phase-1h/rust-rebuild`. Unverified items are marked **UNVERIFIED**. No winner is
picked here — the final direction is **pending user review** (§3, §6).

Target stack (from `docs/rebuild/00-status.md`): Abyssal Lapidary (GCMC), UE 5.7.4
Shipping, UE4SS 4.0.0, Windows x64, CI under WARP software rendering. GUI track 1
(egui, offscreen → blit into mod-owned RT) is proven offline (`04-gui-framework-evaluation.md`).

## 1. Purpose and scope

Directive §2 priorities this document serves:

1. **Professional visual quality and aesthetics** — mandatory acceptance criterion.
2. **Seamless integration with the original game** — the rebuild must read as part of
   Abyssal Lapidary, not a foreign tool bolted onto it.
3. **Extensive reuse of existing game resources** — governed by the T1–T4 hierarchy in
   `docs/rebuild/02-game-resource-inventory.md` §6 (T1 direct reference → T4 original
   creation; extraction/redistribution of pak bytes forbidden at every tier).

Scope: the visual direction of the ground-up Rust workshop/catalogue UI and the
gemstone presentation surface, verified **offline** through the same headless harness
as production (doc 07 §5 same-UI mandate). Out of scope: committing screenshot
binaries/PNGs (kept untracked), picking the final direction (§3 defers to user
review), and native in-game validation (runner-blocked; `00-status.md` Blockers).

## 2. Existing visual language evidence

### Observed facts (cited)

- `docs/codex-sidebar-redesign.md` (iterations 13–14, screenshot-driven): dark shell,
  brass title plaque, parchment work area; selected-row frame applied **only** to the
  active row while unselected rows stay flat parchment with dark ink; native icon
  gutter reserved at 24 units; readable labels authoritative over ornament; compact
  inspector body 17 units / section headings 19 units; the hero preview is a
  mineral-tinted sphere + faceted icon layered as an *illustrated native-asset
  preview, explicitly not a live 3D render*. Iteration 14 recorded three avoidable
  defects: unselected rows inheriting the selected texture (dark text unreadable),
  tab-frame art sitting above button labels (contrast loss), and a square swatch
  obscuring the circular sphere asset.
- `docs/native-visual-audit.md`: text touching panel edges (fixed with 10/12-unit
  insets); 56/44 label/value allocation for wrapping; iteration 11 found grey closed
  combos, dense body text and low label/value hierarchy (fixed with 19-unit body text,
  distinct label colour, section gaps). Merge only after native capture review, never
  on passing CI alone.
- `docs/rebuild/02-game-resource-inventory.md` §2: heading/body fonts
  SourceHanSerifSC-SemiBold (399 observed UI references), AveriaSerif,
  SourceHanSerifSC-Bold/Medium are runtime-resolved (L2) in the existing mod; crystal
  icons `T_Icon_Crystal` / `T_Icon_NobleCrystal` L2; codex artwork `T_Codex_*`
  runtime-resolved; 41 `SM_Cut_*` cut meshes discovered (L0); widget blueprints
  `WBP_GCMCWindow` family discovered.
- `docs/rebuild/08-gemstone-rendering.md` §2: the game ships **no per-mineral gem
  artwork**; the catalogue detail panel's static display is a mineral-tinted sphere +
  faceted icon path today.

### Proposals (clearly labelled as such)

The three directions in §3 are proposals built on the observed language above.
Existing screenshots are **references, not mandatory designs** (correction): the
rebuild reconsiders rather than clones the legacy UI (`00-status.md` strategic
context). Substituted typefaces (Georgia/Calibri/Arial in the prototype) are stand-ins;
whether they match the game's resolved font families is **UNVERIFIED** and a licensing
question (§6).

## 3. Visual direction proposals (three named directions — no winner yet)

Each direction was rendered through the headless harness (`rebuild/gui-proto-egui`,
bin `directions`) across all nine mandated scenarios at 1280×720 plus a resolution
sweep for direction A. Outputs are untracked under `rebuild/gui-proto-egui/doc05-shots/`
(`{A,B,C}-<scenario>-1280x720.png`, `A-catalogue-{1440x900,1920x1080,2560x1440,3840x2160}.png`).
All 31 frames pass the non-blank check (regression #9). Visually inspected subset:
`A-catalogue`, `C-catalogue`, `A-states`, `A-dense`, `gem-256x256-amethyst`.

| Scenario | A shot | B shot | C shot |
|---|---|---|---|
| main catalogue | `A-catalogue-1280x720` | `B-catalogue-…` | `C-catalogue-…` |
| mineral detail | `A-detail-…` | `B-detail-…` | `C-detail-…` |
| search & filtering | `A-search-…` | `B-search-…` | `C-search-…` |
| comparison view | `A-compare-…` | `B-compare-…` | `C-compare-…` |
| navigation | `A-nav-…` | `B-nav-…` | `C-nav-…` |
| buttons & states | `A-states-…` | `B-states-…` | `C-states-…` |
| tooltips | `A-tooltip-…` | `B-tooltip-…` | `C-tooltip-…` |
| empty & loading | `A-empty_loading-…` | `B-empty_loading-…` | `C-empty_loading-…` |
| long-name / dense data | `A-dense-…` | `B-dense-…` | `C-dense-…` |

### A — Native game extension (maximum visual integration)

- **Palette/layout:** near-black charcoal shell, brass accent, parchment-tinted detail
  panels; ornate 1px stroke frames; serif headings. Mirrors the codex-sidebar language
  observed in §2 (brass plaque, parchment work area, selected-row-only highlight).
- **Typography:** serif heading stand-in (Georgia) echoing SourceHanSerifSC/AveriaSerif;
  sans body. Exact match **UNVERIFIED**.
- **Reuse (T1–T4):** chrome palette/ornament are T4 original recreations (pak bytes
  forbidden); runtime fonts/icons would be T1 *only* if an engine-side surface consumes
  them — inside the egui track that is **UNVERIFIED** (`04` §6), so chrome is T4 and the
  gem is P-G1 procedural (T4).
- **egui feasibility / WARP:** pure immediate-mode styling + CPU blit; WARP-safe by
  construction (`04` §5). Ornament adds marginal pixel cost.
- **Trade-off:** strongest game identity; risk of reproducing legacy defects (ornament
  over labels) if undisciplined; font substitution unproven.

### B — Premium artisan workshop (refined ornamental presentation)

- **Palette/layout:** deep jewel aubergine shell, gold + jewel-violet accents, richer
  depth/lighting on the gem hero (specular highlight), double-stroke ornate frames.
- **Typography:** serif display (Georgia) + refined sans body (Calibri).
- **Reuse:** T4 ornament + P-G1 gem; no game bytes.
- **egui feasibility / WARP:** more gradients/ornament = higher per-pixel cost under
  WARP; still CPU-only and offline-testable. Cost unmeasured (**UNVERIFIED**, doc 04 §5).
- **Trade-off:** highest visual ambition and "artisan" feel; most manual styling effort;
  greatest risk of reading as decorated dev-tool if ornament outruns hierarchy.

### C — Contemporary immersive (cleaner hierarchy, identity retained)

- **Palette/layout:** near-black neutral, single azure accent, card grid, generous
  spacing, minimal ornament, rounded corners; retains game identity via mineral colours
  and faceted gem swatches rather than ornamental chrome.
- **Typography:** sans throughout (Calibri) for a clean, efficient hierarchy.
- **Reuse:** T4 chrome + P-G1 gem.
- **egui feasibility / WARP:** cheapest per-pixel cost; simplest to keep readable at all
  five target resolutions.
- **Trade-off:** least ornamental integration with the game's fantasy identity; best
  readability/space efficiency and lowest WARP risk.

**Decision (2027-01-02): Direction A — Native game extension SELECTED** by user review
of the interactive HTML mockup (`directions_mockup.html`). Implemented as `Direction::default()`
in `rebuild/gui-proto-egui/src/app.rs` (charcoal `#181512`, brass `#B68C4E`, parchment text
`#ECE0CB`, serif heading stand-in). Directions B and C remain documented as alternatives.

## 4. Gemstone presentation direction

- **P-G1 procedural gem** (`rebuild/gem-proto`, `gem-256x256-amethyst.png`,
  `gem-panel-640x480-ruby.png`): 57-facet watertight round-brilliant, per-facet flat
  shading, no holes/artifacts (observed). A/B tint delta 37.01% / 7.90%, above the 2%
  silhouette floor (`00-status.md`, `08` §8). Measurable offline — a first for this
  product.
- **Static game-icon fallback** (`T_Icon_Crystal`/`T_Icon_NobleCrystal`, mineral-tinted):
  L2 runtime-resolved today, zero lifecycle, honest-unavailable certified; but a generic
  2D symbol and an anti-pattern at T3 if used as a per-mineral portrait (`02` §6).
  Stands as the default display until the live path passes the gate.
- **Capture path (avoided):** never produced specimen-specific pixels on this build
  (A/B 0.12–1.34% < 2% floor), is the leak class, and is gated OFF in production
  (`08` §5/§6). Not a presentation option for the rebuild.
- **Acceptance gate it must pass:** doc 08 §6 fallback chain — static icon (standing) →
  live procedural (flips on only when specimen A/B RT/pixel delta ≥ 2%, non-blank
  regions, zero orphan growth) → native capture (last resort only if doc 09 rules
  in-world authenticity mandatory). Doc 06 gates: non-blank / pixel assertions offline
  first (regression #9). P-G1 already meets the offline-measurable delta; the native
  blit (P-G2) and WARP frame cost (P-G3) remain **UNVERIFIED** pending runner access.
- **In the UI directions** the detail swatch is a cheap egui painter octagon
  approximation (visible in §3 shots); production detail panels should embed the full
  P-G1 raster blitted into the mod-owned RT for material authenticity, not the painter
  approximation.

## 5. Verification hooks (offline, before expensive native runs)

- **Non-blank check** per rendered frame (regression #9, `06` §7 / `07` §5): the
  `directions` bin asserts `gui_proto_egui::non_blank` on every shot; all 31 pass.
- **A/B tint delta** via `gem-proto::raster::delta_fraction` against the 2% silhouette
  floor (`08` §8); P-G1 measured 37.01% / 7.90%.
- **Same-UI-offline mandate** (`07` §5): the directions bin renders through the *same*
  `render_frame` harness as production track 1 — no separate test-only UI.
- **Deterministic fixtures:** seeded representative mineral data (no proprietary
  assets), single-threaded render, so future regressions can diff screenshots/pixels
  offline (`06` §6 `xtask screenshots`).
- **Resolution independence:** direction A catalogue rendered at 1280×720, 1440×900,
  1920×1080, 2560×1440, 3840×2160; all five pass non-blank; visual inspection was
  limited to the 1280×720 frame (§7).
- **Not yet verified natively:** in-game blit/display under WARP and frame cost
  (**UNVERIFIED**; doc 04 §5, doc 08 §8 P-G2/P-G3).

## 6. Open questions for doc 09 / doc 10

| # | Question | Resolving evidence |
|---|---|---|
| 1 | Which direction (A/B/C) is adopted? | **User review** of §3 rendered shots + native VQ gate (doc 04). |
| 2 | Does the aesthetics mandate bind pixel-level offline (same-UI)? | Doc 09 ruling on directive §7 vs §10 trade-off. |
| 3 | Is CJK required (decides Slint viability, weights egui CJK stack)? | Product decision + P1/P2 text-fidelity (doc 04 Q2). |
| 4 | Can game fonts/textures be consumed by a Rust renderer at runtime? | Adapter spike reading mip/glyph data from loaded UE objects (doc 04 §6/Q3); currently UNVERIFIED. |
| 5 | Bundled serif/sans equivalents licensing? | License verification per typeface (doc 04 §8); game pak font bytes forbidden. |
| 6 | Gem swatch = P-G1 blit vs painter approximation in detail panels? | P-G2/P-G3 prototype results (doc 08 §8). |
| 7 | Ornament/gradient budget under WARP at 2560×1440 / 3840×2160? | P1/P2 frame-cost measurements (doc 04 §5/§9). |

## 7. Skipped / not checked (evidence culture)

- Did **not** run the game or any native process; all in-game claims are re-read from
  cited docs/runs, not re-executed.
- Did **not** visually inspect all 31 shots; inspected subset listed in §3.
- Font substitutions (Georgia/Calibri/Arial) are stand-ins; exact match to the game's
  resolved families is **UNVERIFIED**; licensing unverified (§6 Q5).
- Interaction states are a static palette demo (headless has no hover); real hover /
  pressed feedback and tooltips via the engine tooltip system are **UNVERIFIED**.
- Did **not** verify egui_kittest stability, WARP frame cost, input forwarding, or
  runtime texture/font readback (all UNVERIFIED per doc 04).
- Screenshot PNGs and harness binaries are **untracked**, not committed; harness source
  changes (`rebuild/gui-proto-egui/src/lib.rs`, new `src/bin/directions.rs`) are left in
  the working tree for parent review/commit, per the no-commit constraint.