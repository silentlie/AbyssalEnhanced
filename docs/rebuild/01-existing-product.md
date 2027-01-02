# 01 — Existing product: documentary analysis for the ground-up rebuild

**Status:** Phase 1H deliverable 01 (directive §4). Written 2026-12-23 against
`phase-1h/rust-rebuild` @ `f763d9f` (cut from `origin/main` `b647e53`).
**Method:** every claim below is sourced to a file in this repository, a GitHub
issue/PR, a cited CI run, or the legacy branch `phase-1e/cpp-poc` (read via
read-only `git show`; the PoC sources are NOT on this branch — see §12). Items
that could not be verified are marked **UNVERIFIED**. No game assets, saves,
credentials or runtime exports were committed or read from disk; game resources
are referenced by path/name only.

**Evidence gaps in this checkout (stated, not guessed):**

- `AbyssalEnhanced/output/` contains only `.keep` — no runtime export JSON is
  present locally. Baseline counts quoted below (163 mineral rows, 156 visible,
  106 gems, 86 modifier rows) come from `README.md` and `TEST-RESULTS.txt`, not
  from files in this tree.
- `native/cpp-poc/` on this branch contains only `tests/accounting_test.exe`
  (untracked; ignored by `.gitignore:11 *.exe`). The PoC sources
  (`src/dllmain.cpp`, `src/accounting.h`, `README.md`, `CMakeLists.txt`) live on
  branch `phase-1e/cpp-poc` and were inspected there via `git show`.
- CI run artifacts (screenshots, `result.json`, RT exports) live on GitHub, not
  in the repo; run links are cited where the local docs record them.

---

## 1. Product purpose and intended player experience

Abyssal Lapidary Enhanced ("ALE", mod id `AbyssalEnhanced`) is a **read-only
native companion** for the game *Abyssal Lapidary* (project GCMC, UE 5.7.4
Shipping, Windows) built as a UE4SS 4.0.0 Lua mod with Unreal UMG widgets
(`README.md`). Its purpose: give the player a workshop reference application —
a gemstone catalogue, supply/source finder, commission journal reader,
inventory ledger, extraction comparison, faceting library and batch acquisition
planner — without ever writing to the game, its saves or its economy.

The intended player experience is an "artisan's lapidary" reference desk:
warm parchment/brass/leather styling with amethyst selection highlights
(`DESIGN-ARTISAN.md` iteration spec, design #3 selected by the user), opened
with F1 inside the workshop, seven navigable pages, persistent inspector hero,
and explicit honesty about what is unknown ("Pool evidence only;
stock/reputation unknown", `ale_views.lua`; "Display colours approximate",
`ale_interactive.lua`). The product contract is read-only by architecture:
"Read-only by default; automation separately opt-in, disabled by default… No
gameplay actions implemented yet" (`ARCHITECTURE.md`). The mod never modifies
game binaries or saves (`README.md`, Limits section).

Version history: v0.0.1 (2026-12-15) through v1.0.0-beta.4 (current,
`main.lua:6`), 281 commits on `main`. The roadmap (`ROADMAP.md`) planned
0.2.0–1.0.0 increments; the integrated beta (beta.1–beta.4) combined all
planned pages into one test build while explicitly marking native full
commission matching, live stock/storage, precise extraction/faceting formulas
and gameplay automation as open (`ROADMAP.md`, `TESTING-BETA.md`).

## 2. Existing features and capabilities (inventory)

Production Lua: 29 files, ~4,927 lines under `AbyssalEnhanced/Scripts/`
(line counts measured with `wc -l`). Grouped by responsibility:

### 2.1 Entry points and lifecycle (`main.lua`, 239 lines)

- ~25 console commands registered via `RegisterConsoleCommandHandler`
  (`ale_help`, `ale_status`, `ale_export`, `ale_discover`, `ale_ui_audit`,
  `ale_preview`, `ale_trusted`, `ale_sources`, `ale_player`, `ale_where`,
  `ale_where_all`, `ale_sources_refresh`, `ale_find`, `ale_gems`, `ale_family`,
  `ale_info`, `ale_next/prev`, `ale_ui`, `ale_close`, `ale_ui_off`,
  `ale_modmenu`, `ale_requests`, `ale_inventory`, `ale_facets`, `ale_tools`,
  `ale_native_colour`).
- Keybinds: F1 interactive catalogue (workshop only, asserts a numeric licence),
  F8 keyboard overlay toggle, F2 catalogue reset, F3/Ctrl+F3 sources for the
  selected gem (licence / all), F4/F5 selection, Ctrl+F4 details, F6/F7
  pagination, Ctrl+F9 export (`main.lua:186-237`).
- `RegisterLoadMapPreHook` cleanup: closes all UI, clears caches, resets the
  preview pipeline (`main.lua:238`). No game access at init; no background
  scans or gameplay hooks (`main.lua:185` comment).

### 2.2 Catalogue domain model

- `ale_core.lua` (110): pure Lua data conversion — scalar extraction from
  userdata/FText/FString, safe `try`/`get`/`valid`/`unwrap` helpers, JSON
  serializer with control-character escaping, mineral field list
  (`MaterialIndex`, `MineralName`, `GemRank`, `Hardness`, `Toughness`, `Price`,
  `PhysicalMultiplier`, `AcidMultiplier`, `HeatStages`, `CrystalHabits`,
  nested `Color`/`OpticalProperties`/`ExplosionProperty`…), modifier reader,
  family extraction (`OreAsMaterial` → `Material_<family>`), case-insensitive
  substring search over name+id+family, gems = `GemRank>0`.
- `ale_runtime.lua` (54): DataTable reader for `/Game/AGCMC/OreAndGem/DT_MineralMaterial`
  and `DT_MineralModifiers` via `StaticFindObject`/`LoadAsset`; row-count
  mismatch diagnostic; timestamped JSON export writer probing three candidate
  output roots.
- `ale_catalogue.lua` (75): pure catalogue state — query/family/rank/colour
  filters, sort (Name/Rank/Hardness/Toughness/Price/Acid) + direction,
  "available" (licence-only pool evidence) filter, selection, reset,
  snapshot/restore of session state.
- `ale_presentation.lua` (83): display formatting — linear-RGB→sRGB colour
  conversion, approximate colour-name classification (Black/White/Grey/Pink/Red/
  Brown/Orange/Yellow/Green/Cyan/Blue/Purple with hue-band thresholds), heat
  effect labels, modifier Add/Multiply formatting, grouped detail report.
- `ale_request_labels.lua` (15): enum label tables from the reflected 5.7
  schema (30 condition types incl. `Mineral_Color`, `Facet_Shape`,
  `Mineral_Type`; request types Ore/Gem/Jewelry/Relic; origins; 10 colours;
  9 families; facet shapes). Explicitly "no matching semantics inferred".
- `ale_display.lua`: display-only name translation (Chinese asset names →
  English, e.g. `Misc_异象胶片` → "Anomaly film"), item naming from inventory
  metadata (`MineralRowName` → catalogue row), condition formatting.

### 2.3 Supply / source system

- `ale_sources.lua` (138): read-only extraction of loaded
  `PDA_IntEnt_OreMerchant_C` (merchant definitions: `MaxGoodsPerDay`,
  `InspectFee`, `RelicChanceAddend`, `AnomalyVarintChanceAddend`, `Speculation`,
  supply-line references) and `PDA_OreSupplyLine_C` (supply lines: `LineName`,
  `OpenLicenseLevel`, `MaxGoodsPerDay`, `CallPrice`, `PhoneNoShowChance`,
  `bFixedSupply`, `Speculation`, owner merchant, currency); `SOreEntry` fields
  with hash-suffixed reflected property names (e.g.
  `CostFactor_Lower_24_E633C65A…`), conditional override validation; ore
  references resolved and deduplicated; player snapshot via
  `BP_MineralHunterMgr_C:ReadLicenseLevel()` and `BP_QuestSubsystem_C.Quests`
  count (count only, never inferred state).
- `ale_composition.lua` (66): ore generation config reader — `HostStructure`,
  `WebMineral`, nodule spawn/attempt fields, `Gem_FormType`/`Gem_SetValue`,
  five mineral pools (`MotherRockPool`, `MotherRock1Pool`, `GemPool`,
  `Gem1Pool`, `Gem2Pool`), `SDFGemConfigs` (local + external design role and
  config with `SpawnChance`, `SpawnPositionMode`, `RequireFullyHiddenChance`,
  `bToSetValue`, nested `MineralPool` of `{MineralName, Weight}`),
  `Nodule_MaterialChance` map. Pools are "raw configuration candidates, not
  resolved mineral probabilities".
- `ale_where.lua` (139): the source finder — joins positive-weight mineral
  pools (composition pools + SDF local/external configs with
  `SpawnChance==nil or >0`) to supply entries with `SpawnWeight>0`; licence
  eligibility gate `OpenLicenseLevel <= player licence`; `all=true` adds direct
  merchant candidates excluding `/OB_` recording assets; dedup by
  id|owner|line|entry|ore|kind; sorted eligible-first, then level, name, route.
  Display translations for 15 merchants (水晶商人 → "Crystal Merchant" etc.)
  and 16 ore kinds (晶洞 → "Geode" etc.); raw asset IDs retained in exports.

### 2.4 Live game-state readers (`ale_live.lua`, 210 lines)

- `requests()`: quest journal + offer groups from `BP_QuestSubsystem_C` under
  `BP_GCMCGameInstance_C_` in `/Engine/Transient`; `FQuest` wrapper split into
  authored quests (`DA_Quest`: name, short description, main-quest flag, talent
  point / reputation awards) vs customer requests (`CustomerRequest`: origin,
  type, text scenario, deadline, rewards, deposit, conditions with accepted
  minerals/colour families, range values); `RequestOfferGroups` entries carry
  `bAccepted`/`bCompleted`/`GeneratedDay`. Schema 2; never infers that records
  are active commissions.
- `inventory()`: character `Items` map from `BP_CharacterSubsystem_C`
  (hash-suffixed keys `Data_17_B034…`, `Num_18_…`, `Details_16_…`,
  `Price_41_…`); player summary `Energy`/`Awareness`/`CurrentLevel`/
  `SumReputationLevel`; per-item group/asset/count/price/details. Excludes
  unverified world storage.
- `facets()`: `BPPDA_Item_FacetMethod_C` definitions (`AngleTolerance`,
  `DistanceTolerance`, `Obsolete_VolumeRatioInBound`) + `FacetResultSaveActor`
  score records (`FacetTechnique`, `MineralIndex`, `FinalScore`; soft references
  reported unresolved rather than guessed).
- `tools()`: `BPPDA_Item_Tool_C` (`MaxRepairTime`, repair currency/cost,
  `CanUpgrade`, `CanRepair`); "no tool power formula assumed".
- `nativeColour(qi,ci)`: deliberate separate experiment calling the game's
  `RequestConditionLibrary:MatchesRequestColor(condition, rawColor)` for one
  user-chosen record/condition index; requires `confirm` argument; refuses
  non-`Mineral_Color` conditions and authored quests. "May fail or crash due to
  unsupported reflected structs; it is not run automatically" (`TESTING-BETA.md`).

### 2.5 Planning (`ale_planning.lua`, 75 lines)

- `find`: unique-mineral resolution by id, exact display name (ambiguity
  rejected with a count), then single substring match.
- `reference`: friendly display name used only when it resolves back to the
  same row id; otherwise the stable row id (colliding names never silently
  swap minerals — iteration 10 rule, `DESIGN-ARTISAN.md`).
- `compare`: side-by-side raw properties (hardness, toughness, physical/acid
  multipliers, thermal conductivity, awareness growth, durability loss), acid
  ratio when both positive, heat thresholds in °F "configuration only",
  explosion flags, tool-work odour flag. Explicitly "not a safe-work formula".
- `commission`: manual candidate filter (query/family/min-max rank/colour).
- `batch`: comma-separated batch plan (max 40 names), per-mineral source
  candidates, licence recorded, "no purchases".

### 2.6 Interactive application (F1)

- `ale_interactive.lua` (379): opt-in native UMG session. Construction ladder:
  player controller via `UEHelpers`, cursor-state preflight (refuses if cursor
  state unreadable), `WidgetBlueprintLibrary:Create`, `StaticConstructObject`
  WidgetTree + CanvasPanel, normalized-anchor layout, modal input
  (`SetInputMode_UIOnlyEx`) entered only after successful construction, 20 ms
  game-thread poll timer for button press sampling and combo/search state
  (search debounced over 8 polls ≈160 ms). Close path: captures the latest
  search text even before debounce applies, remembers filters if the setting
  is on, releases the preview slot, cancels the timer, removes the root,
  restores `SetInputMode_GameOnly` + prior cursor state; cleanup warnings are
  logged, not swallowed. Live gem preview binding is **gated off** in
  production (`LIVE_PREVIEW_ENABLED=false`, commit `ef9190a`, PR #48); the
  static mineral-tinted sphere + faceted icon path is the honest display.
- `ale_shell.lua` (89): seven-page navigation (catalogue, commissions,
  inventory, extraction, faceting, batch plans, settings) with sidebar buttons,
  page-title plaque, decorative native-art frames kept HitTestInvisible.
- `ale_views.lua` (343): the five functional pages — commission journal/offer
  ledger with manual candidate search, inventory & merchant ledger with filter
  and player summary, extraction comparison with target/host inputs + tool
  definitions + catalogue selection/pin handoff, faceting library with
  all/owned views + score history + mineral modifiers, batch acquisition plans
  with export. All pages are read-only; unavailable data shows explicit
  messages.
- `ale_widgets.lua` (358): reusable UMG widget factories — text blocks with
  font resolution, buttons with rounded-brush styling (UHT-verified
  `FSlateBrush`/`OutlineSettings`), Border panels (decorative, hit-test
  invisible), optional nine-slice Box art bindings with brush read-back
  assertion, column rows (`HorizontalBox` slots with fill weights, swatch
  images, overflow policy), structured report renderer (section headings,
  key/value property grids, plain-text fallback), combo boxes with cycling
  button fallback, input styling, press-sampling `scan`.
- `ale_collection.lua` (36): shared master/detail ledger (selectable records,
  detail pane, scroll reset, tooltips).
- `ale_table.lua` (59): mineral table rows — real UMG columns when supported,
  plain-text button fallback; pin marker (`*`) and selection styling.
- `ale_theme.lua` (20): Artisan palette tokens in linear RGB converted from
  sRGB hex (brass `B68C4E`, parchment `E4CDA7`, selection plum `512A63`, etc.).
- `ale_resources.lua` (57): runtime-only references to installed game textures
  and fonts by path (16 texture keys incl. `T_Icon_NobleCrystal`,
  `T_JustSphere`, Codex frames/ornaments; fonts `AveriaSerif` body /
  `SourceHanSerifSC-SemiBold` heading), revalidated on each use so a game
  update or GC cannot crash the UI. No proprietary assets are distributed.

### 2.7 Diagnostics and audits

- `ale_discovery.lua` (92): budgeted metadata scan of loaded objects
  (`ForEachUObject`) grouped into requests/merchant/inventory/player/processing/ui
  with per-bucket limits (classes 160, instances 240, assets 240, structs 160,
  enums 100), ≤8 samples per class, seen/recorded/dropped counters and a
  `possiblyTruncated` honesty flag; property/function/signature metadata with
  caps. No gameplay property values, no function invocation.
- `ale_trusted.lua` (186): read-time validator over discovery reports — schema,
  game provenance of every item, budget arithmetic (`seen == recorded +
  dropped`), limit and bucket-count consistency, truncation-flag honesty;
  rejected items carry reasons and are never relayed; verdicts
  trusted/partial/untrusted. "Untrusted reports serialize to nothing rather
  than to a plausible-looking lie."
- `ale_ui_audit.lua` (254): read-only inventory of loaded game-package UI
  assets (Texture2D/Material/MIC/StaticMesh/Font/RT/WBP classes) under seven
  package roots, reflected property/function/parameter metadata, widget-tree
  child capture, summary counts. Never loads assets, instantiates widgets or
  invokes game functions. Run manually (may hitch). Real-game evidence: run
  50280409368 — 110,511 visited objects, 252 widget blueprint classes, 3,829
  property records, 3,411 function records (`docs/native-resource-audit.md`).
- `ale_unlock_audit.lua` (97): proves the catalogue's licence-gated
  "available" set contains no fabricated unlocks — recomputes eligibility
  independently from the supply report; also classifies restrictions beyond
  the licence gate (reputation-gated routes = advisory; direct-only
  availability fails the audit).
- `ale_config.lua` (74): local UI preferences only — strict generated schema
  (`rememberFilters`, `defaultLicenceOnly`, `schema:1`), ≤4 KB, explicit save
  with temp-file + `.bak` rename dance for Windows, invalid file → defaults.
  No game-save mutations.
- `ale_modmenu_trial.lua` (62): optional ModMenu v1.4.0 settings adapter
  (lazy require, API check, disarm on page/map switch). Settings only; never
  required by the main application.

### 2.8 Private preview pipeline (gated off in production)

- `ale_preview.lua` (303): slot-based pipeline model — claim/lock/unlock/
  release/invalidate/render/render3d; dedicated mod-owned camera + render
  target per slot (never the game's shared `RT_ShowItem`); honest placeholders
  (locked/empty/unmatched/unavailable/missing_slot) with recorded reasons;
  budget cap (32 slots); `connect` matches discovery items against catalogue
  names; host attachment degrades safely.
- `ale_preview_host.lua` (1,201): native render host via UE4SS Lua —
  `SceneCaptureComponent2D` + `TextureRenderTarget2D` (RGBA8, mipmaps on;
  "a mip-less render target displays as flat black"), per-slot angular-sector
  isolation ring (radius 1024), display geometry from the game's cut mesh
  (`SM_Cut_RoundBrilliant`) + per-mineral material instance (`MI_<name>`),
  12 display offsets along all axes (SetActorLocation is a TrivialObject so
  the camera cannot move after spawn), scale ×8 (centimetre-scale meshes),
  transient dynamic material sampling the slot RT from the game's
  `M_ItemShow` parent (FName-gated: FName absent from this engine's Lua
  surface), pooled rig retention with name-based re-resolution (held proxies go
  stale across verbs), capture respawn per claim (Phase 1C fix), session spawn
  tally (`RIG_SPAWNS`) as accumulation proof, `stats()` honest counters.
  Every native call pcall-wrapped; missing capability → 'unavailable' with a
  recorded reason, never a fabricated render.

### 2.9 Native C++ PoC (legacy branch `phase-1e/cpp-poc`, not on this branch)

- `AleNativePoc` DLL (`src/dllmain.cpp`, 1,813 lines) + pure lifecycle
  accounting (`src/accounting.h`) + offline-testable verdict logic. Experiments
  E1–E4: skeleton load/probe/world bootstrap; single-actor native destruction
  with immediate + settled flag read-backs; progressive 1/10/100-cycle churn
  with a never-destroyed CONTROL actor calibrating the name resolver;
  production-equivalent SceneCapture2D lifecycle stress. Phase 1G matrix
  (A/Ac/B/C/D/E profiles selected by `experiment.txt`): native vs Lua destroy
  surfaces × released vs retained references, independent +60/+120/+300/+600 s
  observation windows from the final destruction request. Four-way
  classification (DestroyedVerified / PendingDestruction / Surviving /
  Unobservable) + Spawned; `FinalVerdict` = PASS-ZERO-ORPHAN only when every
  mod-owned actor is verified destroyed and the control calibrated; pending or
  unobservable → FAIL/INCONCLUSIVE, never a silent pass. Destruction restricted
  to mod-spawned actors; value-type records keyed by full name (no raw pointer
  held across settle windows). Game-thread architecture verified from UE4SS
  source (`on_update` fires on the event-loop thread, not the game thread;
  `ExecuteInGameThreadAfterFrames` + `register_function` chain native steps on
  the game thread). Build proven locally (MSVC 14.51, CMake 3.29.2,
  `Game__Shipping__Win64` triplet, `mincore.lib` workaround, commit `7f877be`:
  BUILD_EXIT=0). Phase 1F achieved PASS-ZERO-ORPHAN in Map_Menu; Phase 1G
  matrix run 51331124327 was in progress at kickoff (commit `19378a0`).

### 2.10 Tooling, simulation and CI

- `tools/gui_simulator/` — offline simulator running the production
  `ale_interactive`/`ale_widgets`/`ale_shell`/`ale_views` modules inside Lua
  5.4 against a strict UMG mock (`sim_umg.lua`) that records widget trees,
  visibility, normalized anchors, colours and input events; loopback-only
  Python HTTP server (`server.py`, binds 127.0.0.1:8765) renders the tree as
  interactive HTML; clicks/text/dropdown changes route back to the real Lua
  callbacks (`runner.lua` line protocol). Synthetic fixtures only (12 gems +
  optional 94-row stress via `ALE_SIM_STRESS=1`). Proves production GUI
  construction/state/navigation/cleanup; cannot verify native Slate styling,
  fonts, frame timing, reflection or object lifetime (`GUI-SIMULATOR.md`).
- `tools/native_acceptance/` — active homelab harness: `observer.lua` (1,699
  lines; diagnostic verbs incl. 701 previewscan, 702 previewopen, 703
  previewclose, 730 displaySpawn, 740 previewaudit, 741 midcheck, 750
  captureisolation, 760 respawnbound, 770 opaquealpha, 780 testpattern,
  790/791 cubeab, 800 capturesource, 810 componentiso, 820 cyclebound),
  `run-native.ps1` (harness guards, per-axis verdicts, experiment block),
  `check-visual-evidence.ps1` (rejects vacuous "verified-style" claims over
  world-noise pixels), `visual.ps1`, `test-predicates.ps1`, specimen/trace
  helpers. Execution contract in `NATIVE-CI.md`: pinned candidate SHA, three
  licence fixtures, standard-user console, WARP runtime, recovery directory
  gating, no game binaries/saves uploaded.
- Legacy harness generations `tools/native_ci{,_v3,_v4,_v5}` and
  `tools/native_research/` (read-only PowerShell probes: API discovery, save
  contracts, UI resource contracts) — historical experiments, not active entry
  points (`NATIVE-CI.md`).
- `tools/validate_export.py` — compares runtime snapshots against local FModel
  reference exports (stdlib only). `tests/run_offline.py` mocks the UE4SS
  DataTable interface using FModel exports.
- CI workflows (`.github/workflows/`): `lua-checks.yml` (Lua regression gate,
  ubuntu+windows matrix), `gui-simulator.yml` (Chromium browser acceptance at
  1440x900/1920x1080 with screenshot upload), five homelab native workflows on
  `[self-hosted, Windows, X64, homelab, ue574, warp]` (preflight, smoke,
  gameplay with `licences` input + Phase 1C axes, inventory, research).
- Tests: 17 Lua suites + 3 Python suites under `tests/` (core, catalogue,
  config, discovery, integrated, interactive, modmenu_trial, preview ×4,
  sources, startup, trusted, ui_audit, unlock_audit, where; gui_browser,
  gui_simulator, gui_stress). `tests/run_ci.py` compiles every script and runs
  each suite in a fresh interpreter; all fixtures synthetic.

## 3. User workflows

1. **Install**: copy `AbyssalEnhanced/` into `GCMC\Binaries\Win64\ue4ss\Mods\`;
   `enabled.txt`, `Scripts\main.lua`, `output\` required (`README.md`).
2. **Open in workshop**: F1 (mouse app; asserts numeric licence — "Open mouse
   catalogue only in the workshop, with all game menus closed") or F8
   (keyboard overlay, always available) or F10 console → `ale_help`.
3. **Catalogue workflow**: search (live, debounced) → family/rank/colour/sort
   filters → "My licence" availability toggle → select row → inspector hero +
   Details / My licence sources / All sources → Pin compare → Compare two
   minerals → Reset. Session filters remembered per preference setting;
   preferences saved explicitly to `output/ui-config.json`.
4. **Source finding**: select mineral → F3 (licence pools) / Ctrl+F3 (all
   routes incl. direct merchants); console `ale_where <gem>` /
   `ale_where_all <gem>`; results show gate (L<n> within licence / not
   verified), merchant, supply line, pool labels, raw entry weight, cost per
   voxel, reputation range — "candidates only; stock/reputation unverified".
5. **Commission workflow**: Commissions page → "Read quest records" → journal
   vs offers views → inspect raw conditions (enum-labelled) → manual candidate
   search (name/family/rank range/colour, optional licence-only filter) →
   export. Native colour probe is a separate opt-in console command with a
   save-first warning.
6. **Inventory workflow**: read character inventory and/or merchant supply
   definitions → filter by asset/merchant name → item metadata + player
   summary → export snapshot. World storage and live stock explicitly excluded.
7. **Extraction workflow**: enter or hand off target/host minerals (catalogue
   selection / pin, swap button, ambiguous-name suggestions) → side-by-side
   raw comparison + heat thresholds + hazards → tool definitions reference.
   No safe-work formula claimed.
8. **Faceting workflow**: read facet method library + score records → all vs
   owned views (ownership inferred from captured inventory; absence is "not
   proof of locked method") → mineral modifiers → export.
9. **Batch planning**: comma-separated names (≤40) → build plan → per-mineral
   acquisition candidates → export plan JSON. No purchases.
10. **Diagnostics**: `ale_export`, `ale_sources`, `ale_player`, `ale_discover`,
    `ale_ui_audit`, Ctrl+F9 write timestamped JSON to `output/`; review before
    sharing; `validate_export.py` compares against local FModel exports.

## 4. Game mechanics and terminology (as used by the mod)

Terms as reflected from the game's schema (`ale_core.lua`, `ale_live.lua`,
`ale_request_labels.lua`, `ale_composition.lua`):

- **Mineral** — `DT_MineralMaterial` row: identity (`MaterialIndex`,
  `MineralName`), family (`OreAsMaterial` = `Material_<Family>`; families:
  Rock, Organic, BaseMetal, NobleMetal, Crystal, NobleCrystal, JadeLike,
  Corundum, Diamond), gem status (`GemRank>0`, `bHideInCodex`), physical
  properties (Hardness, Toughness, PhysicalMultiplier, AcidMultiplier,
  ThermalConductivity, MeltingTemperature), economy (Price, PriceExponent),
  awareness (AwarenessGrowth), quality flags, odour flags, explosion
  properties, optical properties (RefractiveIndex, DispersionStrength,
  ScatteringDensity), crystal habits (Shape/Weight/CornerCutRatio/CapMode).
- **Modifier** — `DT_MineralModifiers` rows keyed to minerals; jewellery and
  anomaly-variant modifier maps with `{Source, Operation(Add|Multiply), Value,
  Duration, bStackable, bDestroyNextDay, bSelectMax, SequenceNumber}`.
- **Heat stage / effect** — per-mineral `HeatStages` (StageId, TemperatureF)
  with effects typed Disintegrate / Set toughness / Set hardness / Set physical
  efficiency / Convert (→ target mineral) / Decompose.
- **Ore / supply line / merchant** — ore assets carry composition (pools, SDF
  gem configs, nodule chances); supply lines (`PDA_OreSupplyLine_C`) gate by
  `OpenLicenseLevel`; merchants (`PDA_IntEnt_OreMerchant_C`) own lines and
  direct entries; `SOreEntry` carries spawn weight, cost factors/overrides,
  currency overrides, reputation ranges (sum + camp).
- **Commission / request** — customer requests (origin DailyGenerated|
  Configured; type Ore|Gem|Jewelry|Relic; deadline/time-left; currency/item/
  EXP rewards; deposit; abandon flag) with nested conditions (30 condition
  types incl. Mineral_Color with accepted colour families, Mineral_Type,
  Facet_Shape, weight/quality/damage/purity thresholds, relic/mystic-event
  requirements); journal records vs offer-group entries (accepted/completed
  state) are distinct and may overlap; authored quests (`DA_Quest`) are not
  commissions.
- **Facet method / score** — `BPPDA_Item_FacetMethod_C` tolerances; recorded
  technique scores per mineral index.
- **Licence** — integer level read via `ReadLicenseLevel()`; gates supply-line
  openness.
- **Reputation** — sum/camp reputation ranges on supply entries; player
  `SumReputationLevel`. Never verifiable by the mod without player reputation
  reads; treated as advisory.

## 5. Data sources and relationships

| Source | Access route | What it feeds |
|---|---|---|
| `DT_MineralMaterial` DataTable | `StaticFindObject`/`LoadAsset` (`ale_runtime.lua`) | catalogue rows, search, filters, details, preview materials |
| `DT_MineralModifiers` DataTable | same | jewellery/anomaly modifier display |
| `PDA_IntEnt_OreMerchant_C` assets | `ForEachUObject` scan filtered to `/Game/AGCMC/` (`ale_sources.lua`) | merchant definitions, direct candidates |
| `PDA_OreSupplyLine_C` assets | same | supply lines, licence gates, entry weights |
| Ore composition assets | referenced from entries; deduplicated | pools, SDF configs, nodule chances → source finder |
| `BP_MineralHunterMgr_C` (Map_Game) | unique-instance scan; `ReadLicenseLevel()` | player licence |
| `BP_QuestSubsystem_C` (GameInstance) | unique-instance scan | quest journal, offer groups, native colour probe target |
| `BP_CharacterSubsystem_C` (GameInstance) | unique-instance scan | inventory items, player summary |
| `BPPDA_Item_FacetMethod_C`, `FacetResultSaveActor`, `BPPDA_Item_Tool_C` | asset/instance scans | faceting + tool pages |
| Game UI assets (textures, fonts, WBP classes) | path references only (`ale_resources.lua`), read-only audit (`ale_ui_audit.lua`) | visual styling; reuse candidates for the rebuild |

Relationships: mineral rows ↔ modifier rows by id; ore assets ↔ composition
configs by reference; supply-line entries → ore assets → positive-weight
pools containing mineral names; merchants own supply lines; eligibility joins
player licence to `OpenLicenseLevel`. The source finder is a pure join over
observed configuration — no spawn formula, live stock or probability model is
assumed anywhere (`ARCHITECTURE.md`, `ale_where.lua` header).

## 6. Calculations and business rules

- **Search**: case-insensitive substring over `name + id + family`; hidden
  rows excluded unless `hidden` option; gems filter = `GemRank>0`; sort ties
  broken by id; missing numerics sort last (`ale_core.lua:93-100`,
  `ale_catalogue.lua:34-43`).
- **Approximate display colour** (not a commission category): linear RGB →
  sRGB per channel; Black if max<0.13; Grey/White if chroma ratio <0.15;
  hue bands at 15°/45°/70°/165°/200°/260°/315° with saturation/lightness
  refinements (Pink vs Red at high lightness/low chroma, Brown vs Orange at
  <0.65 lightness) (`ale_presentation.lua:8-32`). Display-only rounding to 6
  significant digits; raw JSON unchanged (v0.0.8 changelog).
- **Eligibility**: supply line eligible iff `OpenLicenseLevel <= licence`;
  availability filter = minerals with ≥1 eligible line candidate; direct
  merchants never enter availability; `/OB_` recording assets excluded
  (`ale_where.lua:35-68`, `ale_unlock_audit.lua`).
- **Heat effects**: °F thresholds presented as "configuration only"; no
  inferred chemical or thermal safety thresholds (v0.0.8 changelog).
- **Acid comparison ratio**: host/target when both multipliers >0; explicit
  note when target is zero (`ale_planning.lua:35-38`).
- **Batch rules**: ≤40 names; unique-match resolution; friendly name used only
  on same-row-id resolution (`ale_planning.lua:10-28`).
- **Preferences**: strict schema decode (≤4 KB, exact key set), atomic save
  with backup, invalid file → defaults (`ale_config.lua`).
- **Discovery budgets**: per-bucket limits + per-class sample caps; honesty
  arithmetic validated at read time (`ale_discovery.lua`, `ale_trusted.lua`).
- **Preview silhouette floor**: RT exports must differ ≥2% between specimens
  to certify a live preview; below that the milestone reads "honestly
  unavailable" and the static fallback displays (`docs/native-preview-decisions.md`,
  `check-visual-evidence.ps1` rejects vacuous claims).
- **Visual sentinel**: 48-tile mean RGB brightness change detector; baseline
  from run 49943571696; mean>12 or >6 large tiles flags review, not automatic
  failure (`NATIVE-CI.md`).

## 7. Progression, licences and reputation systems

The mod reads progression state but never models it: licence level is an
integer from `ReadLicenseLevel()`; quest records are counted, not interpreted
as active commissions; supply lines gate by `OpenLicenseLevel`; reputation
ranges on entries (sum/camp low-high) and player `SumReputationLevel` are
surfaced as raw values with "reputation eligibility unverified" everywhere
(`README.md` Limits; `ale_where.lua` compact/sourceDetail output). The unlock
audit proves the catalogue fabricates no availability beyond genuine eligible
supply, and classifies reputation-gated eligible routes as advisory
(`ale_unlock_audit.lua`). No unlock, purchase, commission-accept or
progression-write action exists anywhere in the codebase.

## 8. Navigation and interaction patterns

- Two independent UI surfaces: F1 interactive app (workshop-gated) and F8
  keyboard overlay (always available fallback); F10 console with ~25 commands;
  optional ModMenu v1.4.0 settings dock (F11) that the app never requires.
- Seven pages via sidebar shell; hidden pages cannot receive clicks (visibility
  toggling per page group); single modal owns cursor/input; one timer owns
  polling while open; no polling while closed (`ARCHITECTURE.md`).
- Input lifecycle: cursor-state preflight refuses to proceed if unreadable;
  modal UI-only input entered only after successful construction; close/failed
  construction/map transition restore GameOnly input + prior cursor state.
  "GameOnly restoration is an assumption until broader runtime tests"
  (`ARCHITECTURE.md`).
- Button interaction is press-sampled on a 20 ms game-thread timer because
  "UE4SS RegisterHook does not hook delegates" (`ale_interactive.lua:2`); fast
  clicks may be missed (v0.0.7 changelog). Combo selections are read on the
  same timer; cycling-button fallback when combo construction fails.
- Session state: filters remembered in-memory across close/reopen within a
  session when `rememberFilters` is on; persisted preferences only via
  explicit save; catalogue caches rebuilt on map transition (pre-hook clears
  data/source caches and resets the preview pipeline).

## 9. Existing limitations (documented, not defects)

From `README.md` Limits and module headers:

- Pool evidence is not stock, reputation eligibility or exact occurrence
  probability; display colours are not commission categories.
- UI input restoration, map transitions and native rendering need ongoing
  runtime testing; no gameplay automation exists.
- World storage and live merchant stock are not read; current stock unverified.
- No exact tool ranking or validated safety thresholds; extraction comparison
  shows raw properties only.
- Soft facet references may remain unresolved and are reported as such.
- Baseline counts (163/156/106/86) may change with game updates.
- Native colour probe "may fail or crash due to unsupported reflected
  structs"; never run automatically.
- Live 3D preview gated off in production (`ef9190a`); static tinted icon is
  the honest display until specimen pixels are proven AND the actor leak is
  fixed (issue #47).
- Simulator proves offline design quality only — not native FText, Slate
  brush tint, font, frame timing, reflection or object lifetime
  (`GUI-SIMULATOR.md`, `DESIGN-ARTISAN.md` iteration 3).
- Font hierarchy unproven natively: body prefers Averia Serif although the
  loaded-font survey strongly favours SourceHan Serif SC SemiBold (399 vs 14
  references) (`docs/native-resource-audit.md`).

## 10. Known defects

**Open issues (GitHub):**

- **#47 (OPEN)** — preview lifecycle accumulates +1 capture actor per cycle:
  every destroy surface is inert through Lua on this Shipping build (run
  50653198981), so released geometry can never be freed; the Phase 1C fix
  respawns the capture per claim while displays/light are adopted, orphaning
  the pooled capture. Measured over 100 cycles: transient actors 1910→2010
  (run 50957916841, verb 820). Production blocker for live previews.
- **#50 (OPEN)** — Phase 1E PoC tracking issue; dependency blocker (Epic-gated
  UEPseudo submodule) was resolved locally (PoC README: fetched at pin
  `6f8683f` with Epic-linked credentials) but the CI runner still lacks cmake/
  vswhere/Windows SDK (diagnostics runs 51000157608 / 51001702264).
- **PR #51 (OPEN)** — the PoC itself; stays open pending explicit approval
  (`docs/rebuild/00-status.md`).

**Confirmed measurement defects in the shipped PoC implementation** (adjudicated
in `docs/rebuild/00-status.md` against `dllmain.cpp` @ `19378a0`; relevant to
interpreting Phase 1G results, less to the product): frame-based observation
counts callbacks not frames (~80 s for the "120-frame" milestone); early timed
observations can fire up to one polling interval late; experiment D retains
references AFTER destruction (cannot show pre-destruction retention prevents
destruction); `finalDestroyTime` is systematically slightly late; missed-window
classification uses cumulative counts and mislabels on-time windows after the
first MISSED-SCHEDULE.

**Historical defects found and fixed during development** (evidence in
`DESIGN-ARTISAN.md`, changelogs, commit messages):

- Native colour probe crashes on unsupported reflected structs (mitigation:
  opt-in `confirm` gate, never automatic).
- Report proxy needed raw Lua strings before FText conversion at the native
  boundary (iteration 2 review).
- Fixed column header clipped/overflowed in the simulator due to a generic
  100%-width flex rule overriding absolute anchors (iteration 3 review).
- Browser-only caption clipping from CSS padding (iteration 8 review).
- Stale extraction test expectation after comparison-state preservation
  (iteration 10 review).
- French inventory text leaked into a refreshed screenshot because an
  assertion matched an item present anywhere in the list (iteration 5 review).
- String-named material parameters crashed natively on two certification runs
  (commit `8fe5068`: "revert string-named material params; native crash on
  both cert runs").
- Real UE4SS build lacks the optional `GetClass` type field on property
  records; the native full-name prefix is used as a sourced fallback
  (`docs/native-resource-audit.md`).

## 11. Valuable technical discoveries

These are the discoveries the rebuild must carry forward (each with its
primary source):

1. **UE4SS Lua binding limits on this Shipping build** — measured, not
   assumed: actor destroy surfaces inert (run 50653198981); FName absent from
   the Lua surface; TArray property writes rejected (`write-not-reflected` on
   `ShowOnlyActors`/`bUseShowOnlyList`/`ShowOnlyList`); RT ClearColor/alpha
   writes unmoved by every forcing surface tested; `SetClearColor`/
   `SetVisibility`/size probes raise; `ControlRotation`/FOV/clipping read as
   TrivialObject proxies; held UObject proxies go stale across verbs
   (`docs/phase-1d-capture-isolation.md`, `docs/native-preview-decisions.md`).
2. **Game-thread architecture verified from UE4SS source** — `on_update` fires
   on the event-loop thread (~5 ms sleep), never the game thread;
   `ExecuteInGameThreadAfterFrames(frames, callback)` is Lua-exposed per mod
   state; `register_function` installs native steps callable from Lua; world
   bootstrap must mirror the production UEHelpers route and re-resolve by full
   name (`native/cpp-poc/README.md` on `phase-1e/cpp-poc`; cited to
   `UE4SSProgram.cpp:1264`, `LuaMod.cpp:4670+`, `LuaMadeSimple.hpp:504/513`).
3. **UEPseudo API surface at the v4.0.0 pin** — only destroy surface is
   `K2_DestroyActor()` (no plain `Destroy()`); `IsValid` absent; no
   `GetActorCount`; `HasAnyFlags` + `RF_BeginDestroyed=0x8000` /
   `RF_FinishDestroyed=0x10000` exist; `SpawnActor(UClass*, FTransform*)`;
   registered-callback arguments are stack-position based; `FString` has no fmt
   formatter (PoC README, verified against checked-out headers).
4. **Native C++ destruction works where Lua was inert** — Phase 1F achieved
   PASS-ZERO-ORPHAN in Map_Menu; baseline run 51276202063 (commit `5b482ce`);
   Phase 1G matrix run 51331124327 pending at kickoff (`docs/rebuild/00-status.md`,
   `docs/phase-1g-production-lifecycle-isolation.md` on the legacy branch).
   **UNVERIFIED for this game until those artifacts are retrieved and tagged.**
5. **Build recipe proven** — MSVC 14.51.36231 + CMake 3.29.2, explicit
   `Game__Shipping__Win64` triplet (Release matches no monorepo triplet →
   C1189), `mincore.lib` copy to a space-free path for WaitOnAddress symbols
   (LNK1120×3), iconfontcppheaders `FETCHCONTENT_SOURCE_DIR` override,
   GIT_CONFIG_* insteadOf rewrite for SSH submodule URLs, rustc ≥1.85 for
   patternsleuth_bind (PoC README; BUILD_EXIT=0 at commit `7f877be`).
6. **Scene capture behaviour** — fresh per-verb captures render non-blank
   pixels with proven material binds; a SceneCaptureComponent2D held across
   verbs makes `CaptureScene` no-op (Phase 1C matrix: A/B7 blank vs C/D
   non-blank in both world-render modes; run links in
   `docs/phase-1c-rendering-isolation.md`). World-render suppression refuted
   as the blank-preview cause. Dedicated rig renders world-level pixels only;
   specimen A/B delta 0.12–1.34%, always below the 2% silhouette floor across
   four placement designs (`docs/phase-1d-capture-isolation.md`).
7. **UMG display constraints** — raw render-target brushes draw an empty
   region; material brushes draw but sampling a mod RT needs a dynamic
   material whose texture parameter needs FName (absent); mip-less RTs display
   flat black; two-argument `SetBrushFromTexture` arity required
   (`docs/native-preview-decisions.md`, `ale_preview_host.lua` comments).
8. **Game's own item-preview path identified** — `BP_ItemCamera_C` in
   Map_Game's PersistentLevel feeds `RT_ShowItem` through its
   `SceneCaptureComponent2D`; `MI_ItemShow_Plain/CodexMineral/Sketch` all
   resolve and parent to `M_ItemShow`; brush read-back raises on
   `SlateBrush.Material` so a native reuse would be an unverifiable shared-
   resource bind (run 50759149690, `docs/native-preview-decisions.md`).
9. **Resource inventory** — 41 named `SM_Cut_*` gem-cut static meshes under
   `/Game/AGCMC/OreAndGem/Meshes/Cuts/`; 37 jewellery motif icons; per-mineral
   `MI_<name>` material instances; loaded-object counts (3,744 Texture2D,
   382 Material, 991 MIC, 1,178 StaticMesh, 252 WBP classes, 6 RTs); font-use
   survey (SourceHanSerifSC-SemiBold 399 refs vs AveriaSerif 14); reuse
   candidates `WBP_GCMCWindow`, `WBP_CodexButton`, `WBP_GCMCButton`,
   `WBP_MineralCatalogRowBase`, `WBP_DetailItem` (dependency-heavy)
   (`docs/native-resource-audit.md`; run 50280409368 evidence).
10. **ForEachUObject hazards** — scans may hitch and "crash the F1 native
    viewport on this build" (PoC README harness evidence); discovery is manual
    and budgeted; world scans avoided in the PoC in favour of name-keyed
    value records.
11. **Shipping-build crash risk precedent** — UE4SS issue #1450: access
    violation under heavy UObject create/destroy churn on UE 5.4 Shipping
    (different game/version, same workload shape); experiments must run with
    the crash dumper enabled (`docs/phase-1e-native-cpp-feasibility.md`).
12. **Anti-cheat posture** — UE4SS maintainers do not support competitive/
    protected online games (UE4SS issue #237); GCMC is single-player/offline,
    moot but to re-confirm before distribution (feasibility record).
13. **Evidence culture as an asset** — the codebase's honesty contract
    (recorded reasons instead of guessed verdicts, `(nil, reason)` degradation
    pairs, four-way lifecycle classification, vacuous-claim rejection) is a
    reusable design principle for the rebuild's verification strategy (doc 06).

## 12. Unsuccessful approaches and their evidence

| Approach | Outcome | Evidence |
|---|---|---|
| Live 3D gemstone preview binding in production | Gated OFF; static tinted icon is the display | `ef9190a` / PR #48; `docs/native-preview-decisions.md` production gate section |
| Dedicated SceneCapture2D rig for specimen pixels | World-level pixels only across four placement designs; A/B delta below 2% floor | `docs/phase-1d-capture-isolation.md` §1 (runs 50937070450, 50957916841, 50961136203, 50964358443); one design ended in a recorded game exit |
| Pooled capture adoption (held component) | `CaptureScene` no-ops → blank RT exports in both world-render modes | Phase 1C matrix runs 50814756091–50849100740; `docs/phase-1c-rendering-isolation.md` |
| World-render suppression as blank-preview cause | Refuted — B7/A pixel-identical to pooling axis only | same matrix |
| Raw RT brush bound to UMG image | Slate draws empty region; flat black without mipmaps | `docs/native-preview-decisions.md`; `ale_preview_host.lua` createTarget comment |
| String-named dynamic material parameters | Native crash on two certification runs; reverted | commit `8fe5068`, PR #20 lineage |
| Specimen tint / placement via userdata paths | Proven inert | commits `4b22e6c`, `c9794e7` ("tint/placement paths proven inert") |
| Lua destroy surfaces (K2_DestroyActor / DestroyActor / Destroy / SetLifeSpan) | Callable but inert; zero destruction flags; LifeSpan never arms | run 50653198981; `ale_preview_host.lua` POOLED comment; issue #47 |
| FName-based texture-parameter writes | FName absent from this engine's Lua surface; capability-gated degradation | `ale_preview_host.lua` MATERIAL_LIBRARY comment; `docs/phase-1e-native-cpp-feasibility.md` §D |
| ForEachUObject world scans in the PoC | Crash the F1 native viewport on this build; avoided entirely | PoC README dependency table |
| ModMenu v1.4.0 adoption | Trial only, never adopted; compatibility "not guaranteed and cannot be fully simulated" | v0.0.9 changelog; `ale_modmenu_trial.lua` |
| Keyboard overlay as primary UI | Superseded by the interactive app; retained only as fallback | v0.0.6/v0.0.7 changelogs; `main.lua` F1/F8 split |
| Per-row preview slots | Would spawn display actors for every row ever clicked and never release them | `ale_interactive.lua:37-39` comment (design note, avoided) |
| Phase 1G measurement defects (callback-count labels, D retention order, timestamp skew, cumulative mislabeling) | Confirmed against shipped code; results must be tagged | `docs/rebuild/00-status.md` defect adjudication |

## 13. Capability classification for the rebuild

Verdicts: **Retain** (keep behaviour, reimplement in Rust), **Redesign** (keep
the user-facing capability, replace the approach), **Consolidate** (merge into
one rebuilt subsystem), **Remove** (do not survive), **Defer** (postpone;
needs evidence or a later phase), **Investigate** (open question feeding
deliverables 02–09). Justifications assume ground-up Rust-first with no exact-
parity mandate (§2 priorities: fast iteration, compile-time correctness,
automated verification, professional visuals, seamless integration, resource
reuse, maintainability, reliability, minimal dependencies).

### Product contract

| # | Capability | Verdict | Justification |
|---|---|---|---|
| 1 | Read-only contract (no gameplay writes, no save mutations) | **Retain** | This is the product's identity and its safest boundary; every module header restates it. The rebuild keeps it as an architectural invariant (Rust types that cannot express writes to game state), not a convention. It also keeps distribution risk low under UE4SS's non-support for protected online games (UE4SS issue #237). |
| 2 | Honest degradation (recorded reasons, never fabricated verdicts) | **Retain** | The `(nil, reason)` pattern, four-way lifecycle classification and vacuous-claim rejection caught real defects (inert destroy, flat brush regions, world-noise "verified" claims). This culture is the rebuild's verification backbone (feeds doc 06) and costs nothing in Rust where `Result`/enums make it natural. |
| 3 | Console command surface (~25 `ale_*` commands) | **Redesign** | Useful for diagnostics but Lua-era: commands double as dev probes and user features with overlapping roles (`ale_find`/`ale_gems`/`ale_family`). The rebuild should expose a small diagnostic verb set over the Rust core (for CI observers) and move user-facing functions into the GUI; parity of command names is not required. |
| 4 | Keybind entry points (F1 app, F8 fallback, F10 console, Ctrl+F9 export) | **Redesign** | Keep the entry-point *concept* (hotkey-openable workshop reference, console fallback) but re-bind to whatever the new GUI framework supports; the F1-workshop-gate assertion (numeric licence required) is a genuine safety rule worth retaining in some form. The dual-surface design exists only because UMG was uncertain; a proven Rust GUI removes the need for a parallel keyboard UI. |

### Catalogue and domain

| # | Capability | Verdict | Justification |
|---|---|---|---|
| 5 | Mineral catalogue model (DataTable read, field extraction, family/name/search semantics) | **Retain** | The domain model is validated against the game's real schema (163 rows baseline, `validate_export.py` cross-checks) and is pure data logic — exactly what a Rust core should own. Reimplement the field list and search/sort semantics; the reflected-property hash suffixes are an implementation detail to re-derive via the SDK generator, not carry over as Lua strings. |
| 6 | Filters: query / family / rank / colour / sort+direction / availability toggle | **Retain** | User-facing behaviour proven through 11 design iterations and native CI runs; semantics are simple and testable. The *implementation* (Lua state + UMG combos with cycling fallback) is replaced by the new GUI; the filter algebra itself survives. |
| 7 | Approximate display-colour classification | **Retain** (as a rule) | The linear→sRGB→hue-band algorithm is documented business logic with explicit "not a commission category" labelling. Keep the rule and its honesty label; re-implement in Rust and re-verify the band thresholds against the same fixtures. Whether colour filtering stays user-facing is a design question for doc 05, not a code question. |
| 8 | Pin/compare workflow | **Retain** | Single-pin comparison is a genuine user value (extraction handoff, batch addition) and survived every iteration; the ID-vs-display-name resolution rule (never silently swap colliding names) is a correctness invariant worth keeping verbatim in Rust. |
| 9 | Detail report formatting (sections, property grids, heat/modifier labels) | **Redesign** | The text-report renderer exists because UMG text was the only surface; it parses its own output (`^[A-Z][A-Z _]+$` section detection) — fragile by construction. The rebuild should render structured data natively (typed records → widgets), keeping the *content* (properties, heat effects, modifiers, description) but dropping the text-parsing pipeline. |
| 10 | Enum label tables (conditions, request types, origins, colours, families, shapes) | **Consolidate** | Four small Lua tables doing the same job (label lookup + `::Enum::` stripping). Consolidate into one Rust enum/label module derived from the game schema; "no matching semantics inferred" stays. |
| 11 | Display-name translation (Chinese asset names → English) | **Redesign** | Hand-maintained translation maps are brittle and incomplete ("some ore/merchant names remain untranslated", v0.0.5). Keep display-only translation as a concept, sourced from a maintainable table (or the game's own localisation if discoverable), with raw asset IDs always retained in exports — that part is a hard rule. |

### Supply and sources

| # | Capability | Verdict | Justification |
|---|---|---|---|
| 12 | Source finder join (positive-weight pools × supply entries × licence gate) | **Retain** | The core analytic value of the product: "where can I get this mineral within my licence". The join logic is pure and well-tested (`test_where.lua`, `test_unlock_audit.lua`); re-implement in Rust against SDK-generated structs. The explicit non-claims (no stock, no probability, no reputation check) must survive as type-level honesty, not just comments. |
| 13 | Merchant / supply-line / ore extraction (ForEachUObject scans) | **Redesign** | The scan-based extraction works but is slow, hitchy, and fragile (hash-suffixed property names, path heuristics, `/OB_` exclusions). The rebuild should resolve these through generated SDK headers and targeted object resolution (the PoC's name-keyed approach), keeping the same field set. Discovery-vs-targeted-read distinction is worth keeping. |
| 14 | Ore composition reader (pools, SDF configs, nodule chances) | **Consolidate** | Fold into the source-finder subsystem (doc 02 resource registry will likely own the raw config model). The "raw candidates, not probabilities" framing stays; the five-pool + SDF + nodule structure is game-schema knowledge to preserve. |
| 15 | Availability filter + unlock audit | **Retain** | The unlock audit is a genuine integrity invariant (catalogue never fabricates availability) and cheap to keep as a Rust test/CI gate. Reputation-gated routes stay advisory; direct-only availability stays a hard failure. |

### Game-state readers

| # | Capability | Verdict | Justification |
|---|---|---|---|
| 16 | Commission journal/offer reader (FQuest split, conditions, offer groups) | **Retain** | Header-guided schema knowledge (beta.2) is hard-won: journal vs offers distinction, authored-quest exclusion, accepted/completed states. Re-implement against SDK structs; keep the "records are not necessarily active commissions" honesty rule. |
| 17 | Manual commission candidate search | **Retain** | Fills the gap until native matching exists; explicitly labelled "not verified commission matches". Cheap to rebuild; pairs with #19. |
| 18 | Inventory reader (character Items, player summary) | **Retain** | Read-only snapshot with explicit exclusion of unverified world storage. Keep scope discipline: character items only; storage/live stock remain out of scope until proven (doc 03 gates). |
| 19 | Native colour probe (`MatchesRequestColor`) | **Investigate** | Experimental, crash-prone, opt-in. The rebuild could implement commission colour matching natively in Rust if doc 03's interop architecture exposes the function safely — that would supersede both the probe and the manual filter. Decide after 03; do not port the Lua probe as-is. |
| 20 | Facet method + score reader; tool definitions reader | **Retain** | Small, pure, read-only pages with honest "no predicted yield/unlock claim" framing. Low cost to rebuild; keep. |
| 21 | Extraction comparison (raw properties, acid ratio, heat thresholds, hazards) | **Retain** (scope-limited) | Valuable as a raw-property reference with its explicit non-formula disclaimer. Do NOT extend to tool ranking or safe-temperature formulas without validated game data — that was a deliberate refusal, not an oversight. |
| 22 | Batch acquisition plans (≤40 names, candidates, export) | **Retain** | Read-only planning with export; no purchases ever. Keep; the name-resolution rules (#8) apply. |

### UI and presentation

| # | Capability | Verdict | Justification |
|---|---|---|---|
| 23 | Seven-page application shell + navigation | **Redesign** | The page *set* (catalogue/commissions/inventory/extraction/faceting/batch/settings) is product knowledge worth keeping; the UMG canvas-anchor implementation is not. Doc 04 decides the Rust GUI framework; doc 05 decides visual design. Keep master/detail + persistent inspector as layout patterns (proven useful in iteration 5 review). |
| 24 | Artisan theme tokens (parchment/brass/leather/plum palette, linear-RGB conversion) | **Retain** (as design input) | User-selected design #3 with measured contrast ratios (ink/parchment 9.14:1 etc.). The token set survives as design specification for doc 05; the Lua colour-conversion code does not. Note the audit's font finding (SourceHan Serif SC dominance) when choosing typography. |
| 25 | UMG widget factory framework (`ale_widgets`) | **Remove** | Pure Lua-era scaffolding: press-sampling polling, cycling-button fallbacks, pcall-everywhere styling, brush read-back assertions. A Rust GUI framework (egui/Slint/etc., doc 04) provides real events and styling natively; porting this layer would carry its workarounds into the rebuild. Its *intent* (reusable controls, hit-test-invisible decoration, optional styling that never breaks the base UI) transfers as requirements. |
| 26 | Keyboard overlay (`ale_ui.lua`, F8) | **Remove** | Superseded by the interactive app; existed as a safe fallback while native UMG was unproven. If the rebuild's GUI has any startup risk, the honest fallback is "app unavailable" messaging, not a second text UI. |
| 27 | Game-asset references (textures/fonts by path, revalidation) | **Investigate** | Doc 02 owns the resource registry; doc 04 decides reuse. The audit's reuse shortlist (GCMCWindow, CodexButton, GCMCButton, MineralCatalogRowBase) and the 41 cut meshes are leads, not commitments — `WBP_DetailItem`-style dependency-heavy widgets need inspection before any embed decision. Keep the "reference by path, never redistribute" rule absolutely. |
| 28 | Optional ModMenu integration | **Remove** | Third-party settings dock that was never adopted ("compatibility is not guaranteed", v0.0.9). The rebuild owns its settings UI; an external mod dependency adds distribution and compatibility surface for no proven value. |
| 29 | Static tinted gem icon fallback (sphere + NobleCrystal tint) | **Retain** (until proven) | The honest display while no provable live renderer exists (`docs/native-preview-decisions.md`). Becomes unnecessary when doc 08 proves a rendering path; keep as the degraded-state behaviour either way. |
| 30 | Live 3D preview pipeline (`ale_preview` + `ale_preview_host`) | **Investigate** | Gated off in production; blocked by #47 (actor leak) and unproven specimen pixels (2% floor never met through Lua). The rebuild should revisit gemstone presentation in doc 08 with native ownership (Rust-side capture or the game's `BP_ItemCamera_C`/`RT_ShowItem` path), where component lifetime is owned natively and destruction is not inert. Do not port the pooling/adoption ladder — it is a workaround for Lua proxy staleness that native ownership dissolves. |

### Diagnostics, audits and verification

| # | Capability | Verdict | Justification |
|---|---|---|---|
| 31 | Runtime export system (timestamped JSON to `output/`) | **Redesign** | Keep "user-triggered, timestamped, review-before-sharing" exports; replace the three-candidate-root probing with one well-defined path (the rebuild should know its install root). Export *content* schema (minerals/modifiers/sources/player/requests/inventory/facets/tools) is worth stabilising as a Rust serialization contract. |
| 32 | Discovery scanner + trusted validator | **Consolidate** | These were research tools for understanding an unknown schema; the rebuild generates SDK headers instead of runtime-scanning. Keep the *validator idea* (provenance + budget honesty + rejection-with-reason) as part of doc 06's verification strategy for any runtime-read data; drop the ForEachUObject scanning itself (hitchy, viewport-crash precedent). |
| 33 | UI asset/widget audit (`ale_ui_audit`) | **Defer** | Its findings are already captured in `docs/native-resource-audit.md` and run 50280409368 evidence. A re-runnable audit may be useful after game updates or when doc 02's registry needs refresh, but it is not a rebuild deliverable now; re-implement only if 02 requires live enumeration. |
| 34 | Offline GUI simulator (Lua + Python mock + Chromium) | **Consolidate** | The pattern — run production UI code against a strict mock boundary, render to browser, drive real clicks — is exactly what doc 07 (offline simulation) should generalise for the Rust GUI. The Lua/Python implementation does not port; the architecture (single shared session, loopback-only, event routing back to real callbacks) does. |
| 35 | Native acceptance harness (homelab WARP runner, observer verbs, visual evidence checks, recovery gating) | **Retain** (infrastructure) | The runner, fixtures, SHA-pinning, recovery discipline and vacuous-claim rejection are proven assets independent of the mod language. The rebuild inherits the runner; observer verbs get rewritten for the Rust artifact, and `check-visual-evidence.ps1`-style gates become part of doc 06. |
| 36 | Lua regression suite + FModel offline comparison | **Remove** (Lua suites) / **Redesign** (comparison idea) | The 17 Lua test suites die with the language. Their *coverage map* (catalogue, filters, eligibility, unlock audit, preview contracts, interactive lifecycle) transfers as the Rust test plan; `validate_export.py`'s runtime-vs-FModel comparison idea stays valuable for data-validation CI. |
| 37 | Legacy CI harness generations (`native_ci`…`native_ci_v5`, `native_research`) | **Remove** | Explicitly historical ("earlier numbered directories are historical experiments, not active entry points", `NATIVE-CI.md`). Knowledge is preserved in docs; the code should not be carried into the rebuild. |

### Native layer

| # | Capability | Verdict | Justification |
|---|---|---|---|
| 38 | Native C++ PoC destruction proof (AleNativePoc) | **Investigate** | Its value is evidence, not code: it proves native `K2_DestroyActor` yields PASS-ZERO-ORPHAN where Lua was inert (Phase 1F, run 51276202063), and the Phase 1G matrix (run 51331124327) adjudicates production-path retention semantics. Retrieve artifacts, tag against the five confirmed defects, then feed doc 03's architecture decision. The PoC binary itself is legacy; the rebuild writes its own adapter surface. |
| 39 | Pure lifecycle accounting model (`accounting.h`: value records, four-way classification, control calibration, INCONCLUSIVE-never-pass) | **Retain** (as design) | Language-independent verdict logic that embodies the evidence culture; translate directly into the Rust adapter's lifecycle accounting. The control-actor calibration pattern (a never-destroyed actor proving the resolver works) is a genuinely good verification idea. |
| 40 | Game-thread step architecture (register_function + frame-delayed chains, name re-resolution, no cached raw pointers) | **Retain** (as design) | Verified from UE4SS source; this is the safe interop pattern for any native/Rust adapter touching engine objects (doc 03 must account for it). The "re-resolve by full name inside each step" rule prevents the stale-proxy class of bugs that cost ~20 PRs to characterise. |

### Cross-cutting

| # | Capability | Verdict | Justification |
|---|---|---|---|
| 41 | Session preferences (rememberFilters, defaultLicenceOnly, explicit save) | **Redesign** | Keep the two preferences and the explicit-save semantics; replace the strict-regex schema + rename dance with normal Rust serialization (serde) and atomic write. The "invalid file → defaults, never crash" behaviour stays. |
| 42 | Map-transition cleanup (pre-hook: close UI, clear caches, reset pipeline) | **Retain** (as requirement) | Prevents stale cross-map state and leaked native references — a real reliability lesson. The rebuild needs an equivalent lifecycle hook in whatever integration architecture doc 03 chooses; "no polling while closed" stays. |
| 43 | Gameplay automation (roadmap 0.7.0) | **Defer** | Never implemented; the product contract is read-only. Any future automation is separately opt-in with stop conditions and preserved costs/progression (`ARCHITECTURE.md`). Out of scope for the rebuild's first iterations; revisit only after the read-only product is solid and doc 10 plans it. |
| 44 | Full commission matching / live stock / storage / extraction-faceting formulas | **Defer** | Explicitly open in beta docs and unverified against the game. Each needs primary-source validation (game code paths or measured behaviour) before shipping any claim; the rebuild must not invent them. Doc 03 gates which are technically reachable. |

**Summary counts:** Retain 14 · Redesign 8 · Consolidate 4 · Remove 6 ·
Defer 4 · Investigate 5 (44 capabilities; #16–#22 counted individually).

## 14. Functional requirements vs implementation history

These are deliberately separated: the rebuild needs the *what*, not the *how*.

### 14.1 Functional requirements (what the product must do)

Derived from README/TESTING-BETA/ARCHITECTURE and proven user workflows:

1. Open a workshop reference application in-game (hotkey + console fallback),
   gated to a loaded workshop session with a known licence.
2. Present a gemstone catalogue: search, family/rank/colour filters, sort with
   direction, availability-by-licence filter, selection, pin, compare, reset;
   preserve session filters within a session; persist preferences only on
   explicit save.
3. Show per-mineral details: physical properties, economy coefficients, heat
   effects (°F, labelled), jewellery/anomaly modifiers, description, approximate
   display colour — always labelled approximate, never as commission categories.
4. Find supply sources for a mineral: eligible supply lines within the player's
   licence, all routes including direct merchants, with pool labels, raw entry
   weight, cost per voxel and reputation ranges — labelled candidates only;
   never stock, probability or eligibility claims beyond the licence gate.
5. Read commission journal and offer groups with raw conditions (enum-labelled),
   distinguish authored quests, and support manual candidate filtering; expose
   native colour matching only if technically proven (currently Investigate).
6. Read character inventory and merchant supply definitions; player summary;
   exclude world storage until proven.
7. Compare two minerals' raw properties (incl. acid ratio, heat thresholds,
   explosion/odour flags) without inventing extraction formulas or safety
   thresholds; read tool definitions without tool-power formulas.
8. Read facet method library and recorded scores; own-vs-all views with honest
   "absence is not proof of locked"; read mineral modifiers.
9. Build batch acquisition plans (bounded list) with source candidates and
   export; perform no purchases.
10. Export diagnostic snapshots as local JSON on explicit user action; never
    bundle or redistribute game assets; review-before-sharing guidance.
11. Never write to the game, its saves, its economy or its input state beyond
    a fully restored modal session; restore input/cursor on close, failure and
    map transition.
12. Degrade honestly: unavailable capabilities produce recorded reasons and
    explicit placeholders, never fabricated data or silent wrong values.
13. Survive map transitions and restarts without stale state or leaked native
    resources; no background scanning while closed.

### 14.2 Implementation history (how it was built, incl. dead ends)

Timeline from `git log` (281 commits, 2026-12-15 → 2026-12-22) and changelogs:

- **v0.0.1–v0.0.5 (Dec 15)**: console-first extraction — discovery scanner,
  merchant/supply-line readers, ore composition export, licence-filtered source
  finder. Validated in-game at v0.0.4 (20 merchants, 85 supply lines, 131 ores,
  208 selling entries).
- **v0.0.6–v0.0.8 (Dec 16–17)**: keyboard overlay, then interactive UMG
  catalogue (F1), then catalogue refinement (debounced live search, dropdowns
  with cycling fallback, grouped details, approximate colour classification).
- **v0.0.9–v0.1.0**: reusable widget framework; ModMenu trial (never adopted);
  application shell with seven pages, session state, local preferences.
- **beta.1–beta.2**: integrated all modules into one test build; header-guided
  commission reader (FQuest/CustomerRequest split, offer groups), condition
  enum labels, safer explicit colour probe.
- **beta.3–beta.4 (Artisan's Lapidary)**: 11 design iterations driven by real
  Chromium screenshots (`DESIGN-ARTISAN.md`) — parchment/brass palette, columned
  table, master/detail ledgers, rounded brushes, nine-slice native art, input
  consistency and cross-workshop reference rules. The simulator + browser CI
  gates (PR #9) made offline visual iteration possible.
- **Phase 1 resource audit (PR #14)**: runtime UI audit command + survey; found
  41 cut meshes, RT_ShowItem lead, font-frequency evidence, and current misuse
  of Codex selection texture / generic crystal icon / ornament nav icons.
- **Private preview saga (PRs #15–#44, Dec 19–21)**: dedicated capture rig →
  mesh/material binding ladders → destroy verification attempts (all inert) →
  pooled-rig adoption ladder → spawn accounting. ~20 PRs characterising Lua
  proxy staleness, inert destruction, FName absence and brush constraints.
- **Phase 1C (PR #45)**: rendering-isolation matrix confirmed pooled-capture
  staleness as the blank-preview cause (world-render suppression refuted);
  shipped the capture-respawn-per-claim fix — which created issue #47's leak.
- **Phase 1D (PR #46)**: diagnostic verbs 770–820 measured alpha/brush/show-only/
  component-visibility surfaces as non-functional through Lua; docs corrected.
- **Production gate (PR #48, `ef9190a`)**: live preview binding gated off;
  static tinted fallback declared the honest display.
- **Phase 1E (PR #49, `b647e53`)**: feasibility investigation for a native C++
  UE4SS module — four broken surfaces adjudicated feasible with managed risk;
  five-step falsifiable experiment sequence.
- **Phase 1F/1G (legacy branch, PR #51 open)**: PoC built and proven locally;
  PASS-ZERO-ORPHAN in Map_Menu (run 51276202063); matrix run 51331124327
  pending at kickoff with five confirmed measurement defects to adjudicate.
- **Dead ends preserved as knowledge**: ModMenu trial, keyboard overlay as
  primary, string material params (native crash), userdata tint/placement paths,
  world scans in the PoC, per-row preview slots (design note), world-render
  suppression hypothesis — each recorded above in §12 with its evidence.

### 14.3 What transfers to the rebuild, and what does not

**Transfers:** domain model + search/filter/sort semantics; colour-classification
rule; licence eligibility gate + unlock-audit invariant; source-finder join;
commission/inventory/facet/tool reader schemas; extraction-comparison scope and
refusals; batch planning rules; export contract; honest-degradation culture;
native interop pattern (game-thread steps, name re-resolution, lifecycle
accounting); build recipe for UE4SS C++/Rust adapters; homelab runner + fixture
discipline; simulator architecture; visual design tokens as specification.

**Does not transfer:** Lua language layer and all 29 modules' implementations;
UMG widget factory + press-sampling + fallback ladders; keyboard overlay;
ModMenu adapter; pooled-rig adoption ladder; ForEachUObject scanning; legacy CI
harness generations; text-report parsing; hash-suffixed property-name literals
(re-derive from SDK generation).

---

*End of deliverable 01. Cross-checks against deliverables 02 (resource
inventory), 03 (interop feasibility), 04 (GUI framework) and 06 (verification)
are required before any classification above is treated as final in doc 09.*