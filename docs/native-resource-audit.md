# Native resource and widget audit

**Status:** Phase 1 investigation  
**Survey baseline:** December 2026 (latest available local survey)  
**Target:** Abyssal Lapidary, UE 5.7.4 / UE4SS  
**Repository baseline:** `feat/native-visual-refinement`  
**Scope:** inspect game-owned resources and widget candidates without redistributing or modifying them.

## Executive findings

The previous statement that the game had no useful gem-display resources was too broad. The loaded-object survey found **41 named gemstone-cut static meshes**, hundreds of jewellery/adornment meshes, 37 jewellery-design motif icons, and an item-preview render target. These do not yet prove that a live 3D gem preview can be embedded in our UMG window, but they provide a much stronger starting point than tinting one generic crystal icon.

The current UI also uses several resources outside their intended semantic role:

- Every catalogue row currently receives the Codex selected-row texture in its normal, hovered, and pressed button brushes. The texture is therefore not reserved for the active row.
- Every mineral row and the hero use the same generic Noble Crystal icon, tinted by mineral colour. This is not a mineral-specific image or a 3D preview.
- Four ornamental jewellery motifs are being used as navigation icons for unrelated functions.
- The body font currently prefers Averia Serif even though the loaded UI font-use survey strongly favours SourceHan Serif SC SemiBold.

**Phase 1 does not change the visual UI.** It adds a repeatable read-only runtime audit and records the evidence needed to make the next design decisions.

## Survey inventory

The latest available survey reported these loaded game-package object counts:

| Object type | Count |
|---|---:|
| Texture2D | 3,744 |
| Material | 382 |
| MaterialInstanceConstant | 991 |
| StaticMesh | 1,178 |
| SkeletalMesh | 29 |
| WidgetBlueprintGeneratedClass | 252 |
| Font | 7 |
| FontFace | 12 |
| TextureRenderTarget2D | 6 |

These are **loaded-object counts**, not a guarantee that every cooked asset in the installation was enumerated. Results can change with game version and loaded packages.

The focused UI-resource report shortlisted 300 assets:

| Shortlisted type | Count |
|---|---:|
| Texture2D | 204 |
| WidgetBlueprintGeneratedClass | 40 |
| MaterialInstanceConstant | 39 |
| Material | 17 |
| **Total** | **300** |

The texture gallery separately contained 351 UI-related texture candidates across 15 pages. The broader heuristic searches returned 459 mesh candidates, 368 gem/material candidates, and 116 mixed gem-related candidates. Those are search buckets, **not counts of unique gem models or mineral icons**.

## High-value asset families

### 1. Actual gemstone geometry

The survey identified 41 `SM_Cut_*` static meshes under:

`/Game/AGCMC/OreAndGem/Meshes/Cuts/`

Examples include:

- `SM_Cut_RoundBrilliant`
- `SM_Cut_Emerald`
- `SM_Cut_Asscher`
- `SM_Cut_Oval`
- `SM_Cut_Pear`
- `SM_Cut_Marquise`
- `SM_Cut_Briolette_Drop`
- `SM_Cut_OldEuropeanCut`

**Potential use:** real cut geometry for a selected-gem preview, where a mineral's supported cut can be resolved.

**Not yet established:** the runtime material assignment, mesh-to-mineral mapping, camera/lighting setup, render-target flow, and whether this can be safely hosted in our overlay. A static mesh being loaded does not make it a ready-made UMG image.

The 459-item mesh candidate bucket also contains jewellery settings, adornment pieces, tool parts and other nearby assets. It must not be treated as 459 gem cuts.

### 2. Gem and crystal icons

Relevant textures include:

- `T_Icon_Crystal` — generic crystal icon.
- `T_Icon_NobleCrystal` — generic Noble Crystal icon.
- `T_JustSphere` — 256 × 256 circular texture.
- `T_Hexagon512_Gradient` — 512 × 512 hexagonal gradient texture.

The current hero layers `T_JustSphere` and `T_Icon_NobleCrystal`. Both are 2D textures. The result is an illustrated symbol, **not a 3D gem render** and not a per-mineral asset.

The survey also found 37 `T_Icon_JewelryDesign_*` textures. They are jewellery-design motifs (for example, dragonfly, eye, flame, gear, lotus, crown and skull designs), not individual mineral portraits.

### 3. Jewellery component and finish controls

The following textures have a much clearer intended role:

| Resource | Dimensions | Intended use inferred from name and appearance |
|---|---:|---|
| `T_CompMaterial_Frame` | 102 × 102 | Framed material/component swatch |
| `T_CompMaterial_Content` | 102 × 102 | Content layer for the component swatch |
| `T_Choice_Antique` | 96 × 96 | Antique finish choice |
| `T_Choice_Copper` | 96 × 96 | Copper finish choice |
| `T_Choice_Enamel` | 96 × 96 | Enamel finish choice |
| `T_Choice_Gold` | 96 × 96 | Gold finish choice |
| `T_Choice_Iron` | 96 × 96 | Iron finish choice |
| `T_Choice_Lacquer` | 96 × 96 | Lacquer finish choice |
| `T_Choice_Natural` | 96 × 96 | Natural finish choice |
| `T_Choice_Polished` | 96 × 96 | Polished finish choice |
| `T_Choice_Satin` | 96 × 96 | Satin finish choice |
| `T_Choice_Silver` | 96 × 96 | Silver finish choice |

These should be used for material/finish selection, not repurposed as generic navigation or gemstone artwork.

### 4. Codex and journal artwork

| Resource | Dimensions | Recommended role |
|---|---:|---|
| `T_Codex_Background_Colorize20_2` | 2048 × 2048 | Codex page/background treatment; inspect crop and scaling before use |
| `T_Codex_ItemSelected_Background` | 539 × 46 | Selected list-row highlight only |
| `T_Codex_SideTab_Frame` | 416 × 95 | Side-tab frame, preserving its original proportions |
| `T_ItemIcon_FoldedPaper` | 256 × 256 | Journal/record icon |

The selected-row texture is a narrow horizontal strip. It should not be used as the normal background for every row. The current `textureButtonStyle` binds that same resource to all three button states (`Normal`, `Hovered`, and `Pressed`), which conflicts with the intended selected-only treatment.

### 5. Faceting and workshop tools

Faceting UI resources include:

- `T_Facet_PressButton` (244 × 273)
- `T_Facet_PressButton_Clip` (244 × 273)
- `T_Facet_ProgressFrame_Cut` (119 × 1650)
- `T_Facet_ProgressFrame_Sum` (394 × 64)
- `T_Facet_ProgressPointer` (180 × 89)

Tool icons include `T_Icon_Whetstone` and `T_ItemIcon_Sandpaper`.

The survey also found tool surface maps such as `T_Probe_CoreCrystal_BaseColor`, normal maps and ORM maps. These are material inputs, not ready-to-use UI icons. They should only be consumed through the appropriate material pipeline.

### 6. Materials and render targets

High-interest material candidates include:

- `M_JewelryCraftButton`
- `M_GradientAdjustable` and `M_GradientAdjustable_Metric`
- `M_JewelryCraftIndicator` and `M_JewelryCraftIndicator_Inst`
- `M_FinishMetalPreview`
- `M_FacetUIProgress` and its Good/Perfect/Try/Damage/Sum variants
- `M_OreStorageBackground` and `MI_OreStorageFrame_*`
- `MI_Studio_AgedBrass`, `MI_Studio_Walnut`, and leather-related studio materials

These are material assets/instances, not necessarily UMG brushes. The current widget helper only binds Texture2D resources. Material support needs a separate test using the correct Slate brush/material API; do not pass a MaterialInstanceConstant to the texture setter.

A `TextureRenderTarget2D` named `RT_ShowItem` exists at:

`/Game/AGCMC/UIMisc/Material/RT_ShowItem.RT_ShowItem`

This is a promising lead for an item-preview pipeline, but its producer, update lifecycle, and suitability for the overlay are unverified. The other render targets (anomaly camera, ore-storage mask, mini-torch, spray depth clip and atlas interaction) are not assumed to be gem-preview targets.

The earlier runtime object snapshot also shows dedicated image controls in:

- `WBP_CharacterPage_Codex`: `Image_CodexItem_ItemShow` and `Image_CodexItem_Texture`.
- `WBP_CharacterPage_Inventory`: `Image_ItemShow`.

These names, together with `RT_ShowItem`, suggest that the game already has an item-display path used by its Codex/inventory pages. This is a **trace candidate, not a confirmed binding**: the current evidence does not establish that either image uses `RT_ShowItem`, nor which actor/component renders into it. Inspect the page's widget properties, texture brush resources, and owning preview actor before building a separate 3D viewport.

## Font findings

The loaded font-use survey reported:

| Font | Observed references |
|---|---:|
| SourceHanSerifSC-SemiBold | 399 |
| AveriaSerif | 14 |
| SourceHanSerifSC-Bold | 10 |
| STZHONGS | 3 |
| Play | 2 |
| SourceHanSerifSC-Medium | 2 |
| GCMC_AlchemicalMadness | 1 |

This is evidence of in-game usage, not a readability score. The Alchemical Madness font is decorative/symbol-like and should not be used for general labels. SourceHan Serif SC SemiBold is the strongest candidate to test against the actual game UI. Averia Serif may still be useful for selected body copy, but its current use as the default for nearly every small ALE label is not supported by the frequency survey.

## Native UI framework components found in the earlier discovery snapshot

The earlier 15 December loaded-object discovery snapshot contains additional UI framework components that were not included in the 40-item scored asset shortlist. These are more relevant to the application shell and catalogue than several of the decorative candidates.

| Blueprint | Observed reflected structure | Assessment |
|---|---|---|
| `WBP_GCMCWindow` | `NamedSlot`, `Image_Rec`, `Border_44`, `BackgroundBlur_37`, `WindowStyle`, `DefaultWindowBrush`, `CopperEtchedWindowBrush`; functions `SetWindowStyle`, `RefreshWindowStyle`, `PreConstruct`, `Construct` | **Highest-priority shell candidate.** The named content slot and window-style properties suggest the game already has a reusable window frame with more authentic styling than our hand-built Border stack. |
| `WBP_CodexButton` | Child references to `WBP_GCMCText`, `WBP_GCMCButton`, a `NamedSlot`, an `Image`, and `CodexStringID`; click delegate | **High-priority navigation candidate.** This is a native composition of the game's own button/text/image controls. |
| `WBP_MineralCatalogRowBase` | A named slot `Slot_BeforeColor` was observed under its `WidgetTree` | **Highest-priority catalogue-row candidate.** It is directly associated with mineral catalogue presentation. The full row layout and inherited class still need inspection. |
| `WBP_GCMCButton` | Seen as a child component in multiple game screens, including jewellery making, workshop tools, inventory, requests and the character window | **High-priority primitive.** It appears to be the game's shared button component. Its own properties and style states need a focused inspection. |
| `WBP_GCMCWidget` | Properties include `BlockWorkpawnInput`, `SelfName`, and `HideWhileHover`; functions include Construct/Destruct, mouse enter/leave and fade callbacks | **Reference only initially.** It carries hover/fade and workpawn-input behaviour that may not belong in an independent mod window. |
| `WBP_DetailItem` | Properties include `MainText`, `Num`, `IconTexture`, `ExplicitCodexIcon`, `WBP_CurrencyCost`, `Async Task`, and Codex/display flags. It exposes `Initialize`, `ResetForReuse`, `SetTextStyle`, `SetValueColor` and related functions. | **Strong inspector-row candidate, but dependency-heavy.** The discovery snapshot also shows a GameInstanceSubsystem lookup in its generated graph. Do not instantiate until the dependency and initialization contract are understood. |

### Revised inspection order

1. `WBP_GCMCWindow` — determine whether it can host our existing page canvas through its named slot and whether its style enum/brushes can be set safely.
2. `WBP_CodexButton` and `WBP_GCMCButton` — identify the minimum properties required to create authentic navigation controls.
3. `WBP_MineralCatalogRowBase` — inspect its widget-tree children, named slots, selection states and any parent row classes.
4. `WBP_CharacterPage_Codex` — trace `Image_CodexItem_ItemShow` and `Image_CodexItem_Texture` back to the preview texture/producer.
5. `WBP_DetailItem` — inspect its initializer and GameInstanceSubsystem dependency before considering it for the inspector.
6. Small jewellery controls such as `WBP_CompMaterialButton` and `WBP_JewelryDesignColorUnit` — use as component references for the crafting-related pages.

This changes the likely implementation strategy: reuse the game's window, button, Codex row and detail-row components where safe, then compose them with our existing data model. Do not recreate these controls merely because UMG can draw a rectangle.

## Widget Blueprint candidates

The focused report shortlisted 40 of the 252 loaded WidgetBlueprintGeneratedClass objects. Names and package paths are confirmed; the role descriptions below are **inferences from naming and package location**, not proof that the widgets are standalone or safe to instantiate.

### Adornment and jewellery (19)

- `WBP_CompMaterialButton`
- `WBP_JewelryBackgroundOption`
- `WBP_JewelryDesignIconPicker`
- `WBP_JewelryDesignIconUnit`
- `WBP_JewelryFunctionToggleButton`
- `WBP_CompAdjust`
- `WBP_DesignUnit`
- `WBP_JewelryCompitem`
- `WBP_JewelryCraft`
- `WBP_JewelryDesignColorUnit`
- `WBP_JewelryDesigns`
- `WBP_JewelryFunctionSelector`
- `WBP_JewelryMaking`
- `WBP_JewelryModifier`
- `WBP_JewelryPhotoMode`
- `WBP_JewelryResult`
- `WBP_MetricMeter`
- `WBP_SaveJewelryDesign`
- `WBP_WorkshopUpload`

### Display cabinet (7)

- `WBP_DisplayUnitIcon`
- `WBP_DisplayCabinetUnlock`
- `WBP_DisplayExhibitInspection`
- `WBP_DisplayItemNameAndQuality`
- `WBP_DisplayTypeChoice`
- `WBP_DisplayUnitInfo`
- `WBP_ShopAttraction`

### Faceting (5)

- `WBP_FacetEstimateInfo`
- `WBP_Facet_SelectMethod`
- `WBP_FacetedDisplay`
- `WBP_Faceting`
- `WBP_FreeFacet`

### Workbench tools (2)

- `WBP_DrillModePanel`
- `WBP_ToolAdjustPanel`

### Merchant UI (2)

- `WBP_BazaarHoverOre`
- `WBP_CurrencyCost`

### Player and interaction UI (4)

- `WB_Controls`
- `WB_PlayerHud`
- `UI_CanInteractButton`
- `UI_InteractableInRadiusIcon`

### Unrelated UI (1)

- `Door_Widget`

Six widgets were previously singled out for further preview/investigation:

- `WBP_CompMaterialButton`
- `WBP_JewelryDesignColorUnit`
- `WBP_JewelryDesignIconPicker`
- `WBP_JewelryDesignIconUnit`
- `WBP_JewelryDesigns`
- `WBP_SaveJewelryDesign`

**Initial reuse shortlist:** `WBP_CompMaterialButton`, `WBP_JewelryBackgroundOption`, `WBP_JewelryDesignIconUnit`, `WBP_JewelryDesignColorUnit`, `WBP_JewelryFunctionToggleButton`, `WBP_MetricMeter`, `WBP_CurrencyCost`, `WBP_DisplayUnitIcon`, `WBP_DisplayItemNameAndQuality`, and `WBP_FacetEstimateInfo`.

These look like the most promising leaf/component candidates. They still require dependency inspection before construction. Larger workflow widgets (JewelryMaking, JewelryCraft, Faceting, FreeFacet, PhotoMode, SaveJewelryDesign, WorkshopUpload, DisplayCabinetUnlock and ShopAttraction) should initially be treated as **reference implementations**, because they are more likely to depend on game state, managers, actors, delegates or other widgets. Player HUD and interaction widgets are not candidates for embedding into the mod window.

## Existing ALE implementation: findings to correct in Phase 2

| Current implementation | Evidence-based conclusion |
|---|---|
| Same Noble Crystal icon for every mineral | Keep only as a generic fallback/category symbol. Investigate cut meshes and a real preview pipeline. |
| `T_JustSphere` plus Noble Crystal overlay | 2D illustration, not a 3D render. Do not describe it as a live gemstone preview. |
| Selected Codex texture bound to all catalogue row states | Fix the state mapping: ordinary rows should be plain readable parchment; selected row alone gets the Codex selection treatment. |
| Ornament A/B/C/E used as navigation icons | Reserve for decoration. Use semantically relevant game icons for tools, journal, crystal and faceting functions. |
| Averia Serif used for almost all small text | Re-test font hierarchy against SourceHan Serif SC, which dominates observed game UI references. |
| Codex background stretched behind broad content panels | Verify the image's intended crop/aspect and compare against a simple parchment panel. Do not assume every Codex texture is a general-purpose panel skin. |
| Materials treated as if they were textures | Keep Material and MaterialInstanceConstant separate from Texture2D in the resource resolver. |

## New runtime audit command

This branch adds:

`ale_ui_audit`

Run it manually from the in-game console in a stable workshop session. It writes a timestamped `runtime-ui-audit-*.json` file to the mod's `output` directory and reports the output path in the console.

The scan:

- enumerates loaded game-package objects;
- counts supported resource classes;
- records relevant asset paths in the OreAndGem, Codex, Merchant, Display Cabinet, UIMisc, Hyper UI and Inventory UI packages;
- inventories loaded WidgetBlueprintGeneratedClass objects;
- records widget class parent, reflected properties, function names, flags and parameter metadata where UE4SS exposes them;
- records loaded objects under `:WidgetTree.<MemberName>` as widget-tree node type/name entries grouped by owning blueprint;
- does not call `LoadAsset`, `StaticConstructObject`, widget constructors, or game functions;
- does not export texture bytes, meshes, materials, saves or other proprietary game assets.

The scan may hitch because `ForEachUObject` traverses the loaded object set. Run it manually, not on startup or a repeating timer.

**Known limitation:** the scan captures loaded `:WidgetTree.<MemberName>` children, but this is not a complete visual-tree export. It does not prove layout geometry, slot padding/alignment, brush state appearance, animation bindings, delegate wiring, runtime dependencies or safe standalone construction. Unloaded widgets are absent. Those require a separate native inspection/controlled preview after the metadata results have been reviewed.

## Real-game CI evidence (18 December 2026)

The existing Windows Proxmox WARP runner executed the production command at licence 1 in [run 50280409368](https://github.com/silentlie/AbyssalEnhanced/actions/runs/50280409368), candidate `ba5c231810b456882183da057054c085d3197134`. The [native evidence artifact](https://github.com/silentlie/AbyssalEnhanced/actions/runs/50280409368/artifacts/17219082686) contains the fresh `ui-native-audit.json`.

- 110,511 visited objects; 252 widget blueprint classes; 250 widget-tree owners; 9,833 tree entries (including slots); 1,938 selected assets; no candidates omitted.
- 3,829 property records and 3,411 function records, with 9,456 parameter records. No scan/property/function enumeration errors; two widget property lists, two function lists and 91 function parameter lists reached their configured caps.
- All 3,829 property records carried a native full name whose prefix identified their property kind, but the optional `GetClass` type field was absent on this real UE4SS build. Record the prefix as an explicitly sourced fallback; it does not identify the concrete referenced UObject or struct class.
- Confirmed loaded `RT_ShowItem`, Codex `Image_CodexItem_ItemShow` / `Image_CodexItem_Texture`, and Inventory `Image_ItemShow`. The audit cannot prove a live data binding between these objects or safe widget instantiation.
- 335 gameplay acceptance milestones passed and 78 screenshots were captured; recovery was complete. The separate final image integrity step initially failed because its expected candidate SHA was stale, not because the production audit failed.

## Phase 1 exit criteria

- [x] Record the loaded resource counts and focused UI candidate counts.
- [x] Identify the most relevant gem, Codex, jewellery, faceting, tool and font asset families.
- [x] List the 40 highest-scored widget blueprint candidates and a cautious reuse shortlist.
- [x] Add higher-value framework candidates from the earlier discovery snapshot: GCMCWindow, CodexButton, GCMCButton, MineralCatalogRowBase and DetailItem.
- [x] Extend the runtime audit to capture loaded WidgetTree child types/names by owning blueprint.
- [x] Identify concrete mismatches in the current ALE resource usage.
- [x] Add a repeatable read-only runtime audit command and synthetic regression tests.
- [x] Run `ale_ui_audit` in the current game installation and inspect the generated JSON for widget properties/functions and package coverage.
- [ ] Inspect the `RT_ShowItem` producer/consumer path and prove whether it can display a cut mesh in a mod-owned preview.
- [ ] Safely preview the best leaf widgets in-game, one at a time, without modifying their defaults or gameplay state.

No UI styling or gameplay logic is changed by Phase 1. Phase 2 begins only after the runtime metadata and preview feasibility checks are complete.
