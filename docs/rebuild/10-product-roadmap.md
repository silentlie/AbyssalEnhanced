# 10 — Product and implementation roadmap (Phase 1H)

Status: ROADMAP RECORD. Designed independently of legacy implementation constraints per
directive §14. Every feature reference cites `docs/rebuild/01-existing-product.md`
capability ids (#1–#44); every ruling cites `docs/rebuild/09-architecture-decision.md`
(R1–R5). Effort figures are ESTIMATES (dev-days, single experienced Rust developer with
agent assistance); measured numbers appear only where a prototype or baseline produced
them (doc 06 baselines, P-G1 timings). No claim is invented; unverified items say so.

---

## 1. Product vision

The Abyssal Lapidary Workshop Catalogue, rebuilt as an official-expansion-grade companion:
a read-only workshop reference that reads genuine game data, presents it in the game's own
visual language, and never fabricates availability, yield or commission claims. The product
identity is capability #1 (read-only contract) and #2 (honest degradation): it informs,
it does not play for you.

## 2. Proposed features and workflows

Surviving feature set (from doc 01 Retain/Redesign/Consolidate):

- **Catalogue**: mineral DataTable read with field extraction, family/name/search semantics
  (#5), filter algebra query/family/rank/colour/sort/direction/availability (#6), display-
  colour classification rule with its honesty label (#7).
- **Detail**: structured mineral detail rendered natively (properties, heat effects,
  modifiers, description — #9 content without the text-parsing pipeline).
- **Compare/pin**: single-pin comparison with name-resolution invariant (#8).
- **Sources**: source-finder join (pools × supply × licence gate) with explicit non-claims
  (#12); ore composition folded into the same subsystem (#14).
- **Commissions**: journal/offer reader with header-guided schema knowledge (#16); manual
  candidate search labelled "not verified" (#17).
- **Inventory**: character-items snapshot with scope discipline (#18).
- **Extraction reference**: raw-property comparison with its deliberate refusal to rank
  tools (#21); facet method + score pages (#20); batch acquisition plans ≤40 names (#22).
- **Shell**: seven-page application shell with master/detail + persistent inspector (#23);
  session preferences with atomic serde persistence (#41); map-transition cleanup hook (#42).
- **Diagnostics**: small verb set over the Rust core for CI observers (#3, redesigned).
- **Gem presentation**: static tinted icon until proven (#29); procedural round-brilliant
  path per doc 08/P-G1 behind the ≥2% offline gate; native blit pending P-G2/P-G3.

Workflows: open workshop (hotkey or command) → browse/filter catalogue → inspect detail →
pin/compare → consult sources within licence → plan batch acquisition → export review.

## 3. Information architecture

Domain model lives in `rebuild/core` with semantic types (doc 06 §semantic types):
Mineral, Cut/FacetMethod, Specimen, InventorySnapshot, LicenceLevel, ReputationState,
CommissionRecord, SourcePool; lifecycle state machine Created/Active/ReleaseRequested/
PendingDestruction/RemovedFromWorld/Reclaimed/Unobservable (directive §9 list) enforced at
compile time. Navigation: page set from #23 (catalogue / commissions / inventory /
extraction / faceting / batch / settings) as an enum-driven tree; persistent inspector is a
view-mode of the selected record, not a separate stack. Data flow: game read (string paths
via adapter) → serde-typed records → core domain → UI render → offscreen raster → blit.

## 4. Design system

Token set locked to **Direction A — Native game extension** (selected 2027-01-02 from doc 05):
charcoal shell (`#181512`), panel (`#211C16`), brass accent (`#B68C4E`), parchment text
(`#ECE0CB`), serif heading stand-in (`georgia` in prototype pending open-licensed font bundling).
Design input already validated: artisan theme tokens with measured contrast ratios (ink/parchment
9.14:1, #24) and the audit's font finding (SourceHan Serif SC dominance). Reuse hierarchy
T1–T4 (doc 02) governs asset selection; forbidden actions (§5 of doc 02) bind every visual
decision.

## 5. Functional requirements

- FR-1 Read-only invariant: no module can express gameplay writes or save mutation (#1).
- FR-2 Catalogue read + filters per §2 list (#5,#6,#7); 163-row baseline fixture preserved.
- FR-3 Source finder reproduces #12 join semantics including non-claims as type-level honesty.
- FR-4 Commission reader keeps journal-vs-offer distinction (#16).
- FR-5 Inventory scope = character items only (#18).
- FR-6 Export schema stabilised as Rust serialization contract; timestamped, review-before-
  sharing (#31).
- FR-7 Map-transition cleanup hook closes UI, clears caches, resets pipeline (#42).
- FR-8 Preferences: two remembered prefs + explicit save; invalid file → defaults, never crash (#41).
- FR-9 Gem display degrades to tinted icon with recorded reason when live path unproven (#29).
- FR-10 Diagnostic verbs over the core for CI observers; no user-facing parity with `ale_*` names (#3).

## 6. Non-functional requirements

- NFR-1 Offline-first verification: L1–L2 green before any native run (doc 07 mandate).
- NFR-2 Lifecycle reliability: zero-orphan accounting model (#39) translated into the adapter;
  control-actor calibration retained.
- NFR-3 WARP frame budget at panel resolution — measured by P-G3, not assumed.
- NFR-4 Dependency minimalism: std-only core; image for PNG in prototypes; egui stack for GUI.
- NFR-5 Rust-first coverage: C++ limited to the audited adapter surface (R1).
- NFR-6 Resolutions 1280×720 … 3840×2160 per doc 05 target list; DPI/resolution independence.
- NFR-7 No redistribution of proprietary assets; reference-by-path only (doc 02 §5).

## 7. Architecture boundaries

Crate graph (doc 09 §2): `core` (domain, std-only) ← `gem-proto`/render crate ← `gui`
(egui track, R2) ← C++ adapter (cbindgen-hardened boundary, R1); xtask for verification
commands (doc 06). Simulation seam: the offline simulator (doc 07) drives the SAME UI
implementation and core types — no parallel test UI (directive §10). Adapter is the only
non-Rust production surface; unmanaged Unreal pointers never cross into normal code (§9).

## 8. Development milestones

- **M0 vertical slice** (est. 6–9 dev-days): complete journey — read genuine game data
  through the adapter → core domain → egui catalogue offscreen → blit into mod-owned RT →
  displayed in-game at one panel resolution. Acceptance: in-game screenshot shows catalogue
  content sourced from a live read (recorded reason on any degraded field), zero orphans in
  a native lifecycle soak, offline L1–L2 green. Dependencies: R1/R2 rulings (done), runner
  window, Phase 1G artifacts for lifecycle semantics reference.
- **M1 catalogue core offline-complete** (est. 5–8): FR-1…FR-8 against fixtures; filter
  algebra tests; export contract. Acceptance: doc 06 quick <30 s / full <120 s measured.
- **M2 gem presentation gate** (est. 4–6 + runner windows): P-G2 blit fidelity, P-G3 WARP
  cost; procedural gem behind ≥2% offline delta (P-G1 already green). Acceptance per doc 08
  §6 chain: pass ⇒ live path; fail ⇒ static fallback + documented ruling.
- **M3 sources/commissions/inventory** (est. 6–9): #12/#14/#16/#17/#18 subsystems with
  honesty labels as types.
- **M4 visual direction + polish** (est. 5–8): doc 05 chosen direction implemented;
  resolutions/NFR-6; interaction states, tooltips, empty/loading, long-name handling.
- **M5 accessibility + hardening** (est. 3–5): keyboard nav, focus restoration, error
  injection suite (doc 07 scenarios), miri/deny once tooling gaps close (doc 06).

## 9. Acceptance criteria (product-level)

Each milestone ships with its doc 06/07 gates green BEFORE native execution; native gates
(P-G2/P-G3, lifecycle soak) are additional, not substitutes. Visual acceptance: rendered
screenshots evaluated against doc 05 criteria (typography, hierarchy, spacing, alignment,
readability, material authenticity, depth/lighting, feedback, cohesion, space efficiency) —
evaluated through actual renders, never by description alone.

## 10. Estimated effort

M0–M5 total ≈ 29–45 dev-days estimate (single dev + agents), excluding runner wait times
and Phase 1G artifact adjudication. Estimates are planning figures, NOT measurements; the
only measured numbers in this document are P-G1 render timings (0.36–0.45 ms/frame CPU) and
doc 06 warm-build baselines.

## 11. Dependencies

- Runner window for M0/M2 native gates (held by Phase 1G run 51331124327 until completion).
- Phase 1G artifacts → lifecycle semantics reference for M0 soak design.
- Doc 05 direction choice (user review) before M4.
- Tooling gaps closing (nextest/deny/llvm-cov/miri missing locally, doc 06) before M5.
- SDK header generation for reflected-property access (#5/#13 replacement path).

## 12. Deferred functionality

From doc 01 Defer set: UI asset audit re-run (#33); gameplay automation (#43 — product stays
read-only); full commission matching / live stock / storage / extraction-faceting formulas
(#44 — need primary-source validation first). Slint track 2 deferred with re-evaluation
trigger (doc 09 R2). Controller support and localisation tables: not scheduled; revisit
after M4 with evidence.

## 13. Explicitly rejected approaches

- SceneCapture2D gem presentation (doc 08 evidence: specimen deltas ≤1.34% vs 2% floor,
  pooled no-op, inert destroy, zero-alpha exports; production gate OFF).
- UMG-primary GUI (contingent fallback only, doc 09 R2); Iced (WARP backend unsettled,
  doc 04 PR #3365); Lua-era widget factory/keyboard overlay/ModMenu integration (#25,#26,#28
  Remove); legacy CI harness generations (#37); Lua test suites (#36, coverage map transfers).
- Runtime ForEachUObject scanning as a delivery path (#32 Consolidate→validator idea kept);
  colon-call-style proxy adoption ladders for previews (#30 — native ownership dissolves them).

## 14. Vertical slice definition (M0)

The first playable slice demonstrates the COMPLETE journey: genuine game read → typed
domain records → core filters applied → egui-rendered catalogue offscreen → blit into a
mod-owned render target → visible in-game at panel resolution, with honest degradation
recording any unread field. It deliberately excludes sources/commissions/inventory (M3) and
live gem rendering (M2) to keep the slice small and falsifiable per directive §12.

## 15. Skipped / not checked (ponytail note)

No new prototypes or builds beyond M0-independent artifacts already committed; effort
figures are unvalidated estimates; doc 05 direction pending user review so §4 is a
placeholder; Phase 1G adjudication table still PENDING artifact retrieval; tooling-gap
closures not attempted this session (install risk vs benefit judged low priority until M5).