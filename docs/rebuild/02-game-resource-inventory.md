# Phase 1H — 02: Game resource inventory

**Status:** complete (deliverable for directive §15 parallel track; consistency enforced at 09)
**Target:** Abyssal Lapidary (UE 5.7.4, UE4SS 4.0.0 pinned), ground-up Rust rebuild
**Evidence base:** `docs/native-resource-audit.md`, run 50280409368 `ui-native-audit.json`,
`AbyssalEnhanced/Scripts/ale_resources.lua`, `tools/native_research/*`
**Hard constraint (§5):** proprietary game assets are referenced by path/name only. This
document and the registry design it specifies contain no extracted asset bytes, and none
may ever be committed or redistributed.

## 1. Purpose

The rebuild's priority list (§2) demands extensive game-resource reuse. This document
answers three questions:

1. **Discovery** — where game resources are found, by which read-only procedures, and
   what evidence each discovery produces.
2. **Reuse hierarchy** — the ordered preference for how the rebuild consumes a discovered
   resource, so reuse decisions are made on stated rules instead of case-by-case taste.
3. **Registry design** — the machine-readable artifact that records every resource the
   rebuild intends to use, its verification level, and its evidence, so Rust code,
   offline checks and native CI all consume one source of truth.

Every claim below is tagged with its verification level (§4). Inferences from naming and
package location are labeled as such; they are not proof.

## 2. What is already known (evidence base)

Loaded-object survey (December 2026 baseline; counts are loaded objects, not a guarantee
that every cooked asset in the installation was enumerated):

| Object type | Count |
|---|---:|
| Texture2D | 3,744 |
| Material | 382 |
| MaterialInstanceConstant | 991 |
| StaticMesh | 1,178 |
| SkeletalMesh | 29 |
| WidgetBlueprintGeneratedClass | 252 |
| Font / FontFace | 7 / 12 |
| TextureRenderTarget2D | 6 |

Real-game confirmation: run 50280409368 (licence 1, candidate `ba5c231`) visited 110,511
objects, inventoried 252 widget blueprint classes, 250 widget-tree owners and 9,833 tree
entries; `RT_ShowItem`, Codex `Image_CodexItem_ItemShow`/`Image_CodexItem_Texture` and
Inventory `Image_ItemShow` were confirmed loaded.

Confirmed high-value families (full detail in `docs/native-resource-audit.md`):

| Family | Path / example | Level |
|---|---|---|
| Gemstone-cut geometry, 41 meshes | `/Game/AGCMC/OreAndGem/Meshes/Cuts/SM_Cut_*` (RoundBrilliant, Emerald, Asscher, Oval, Pear, Marquise, Briolette_Drop, OldEuropeanCut…) | discovered |
| Crystal/gem icons | `T_Icon_Crystal`, `T_Icon_NobleCrystal`, `T_JustSphere`, `T_Hexagon512_Gradient` | runtime-resolved (ALE uses them today) |
| Jewelry motif icons, 37 | `T_Icon_JewelryDesign_*` | discovered |
| Finish/material swatches | `T_CompMaterial_Frame/_Content`, `T_Choice_{Gold,Silver,Copper,Iron,Antique,Lacquer,Natural,Polished,Satin,Enamel}` | discovered |
| Codex artwork | `T_Codex_Background_Colorize20_2`, `T_Codex_ItemSelected_Background`, `T_Codex_SideTab_Frame`, `T_ItemIcon_FoldedPaper` | runtime-resolved (ALE uses them today) |
| Faceting/workshop tools | `T_Facet_PressButton(_Clip)`, `T_Facet_ProgressFrame_*`, `T_Facet_ProgressPointer`, `T_Icon_Whetstone`, `T_ItemIcon_Sandpaper` | discovered / partially resolved |
| Item-preview render target | `/Game/AGCMC/UIMisc/Material/RT_ShowItem.RT_ShowItem` | loaded-confirmed; producer unverified |
| Fonts | SourceHanSerifSC-SemiBold (399 observed UI references), AveriaSerif, SourceHanSerifSC-Bold/Medium | runtime-resolved (heading font resolves in ALE today) |
| Shell/widget blueprints | `WBP_GCMCWindow`, `WBP_CodexButton`, `WBP_GCMCButton`, `WBP_MineralCatalogRowBase`, `WBP_DetailItem`, … (252 classes total) | discovered; instantiation unproven |

**No local game install exists on this machine.** All discovery runs on the homelab
runner (`homelab-windows-ci`) against `C:\UnrealCI\Games\AbyssalLapidary\GCMC\Binaries\Win64`,
or against licence fixtures under `C:\UnrealCI\Fixtures\Workshop*\SaveGames`.

## 3. Discovery sources and procedure

Ordered by cost; each step is read-only and produces a citable artifact. None modifies
the game binary, paks or saves.

1. **Offline header-declaration survey** (game closed; cheapest, no runtime risk).
   `tools/native_research/api-discovery.ps1` and `ui-resource-contract.ps1` scan the
   UE4SS UHT header dump (`…\Binaries\Win64\ue4ss\UHTHeaderDump`) and emit
   `save-api-index.json` / `ui-resource-contract.json`. These prove API *presence*
   (declared symbols), never semantics, and enumerate no cooked asset paths.
2. **Pak listing** (offline; names only). Enumerate the installation's cooked-content
   `.pak` archives read-only and record contained object paths/names. Exact pak layout
   under the install tree must be confirmed on the runner before this becomes a standing
   procedure — do not assume a layout. Output: path/name lists only (§5).
3. **Runtime loaded-object survey** (in-game; bounded, manual). The mod's `ale_ui_audit`
   console command enumerates loaded game-package objects, widget classes, reflected
   properties/functions and widget-tree entries, writing `runtime-ui-audit-*.json`.
   Known limits: it hitches (`ForEachUObject` traversal); run it manually, never at
   startup or on a timer; never inside the F1 native viewport experiment path, where
   `ForEachUObject` world scans have crashed the viewport 5 consecutive runs vs 2 passes.
   Artifact precedent: run 50280409368 `ui-native-audit.json`.
4. **Existing mod path table.** `ale_resources.lua` already resolves and revalidates 16
   texture paths plus 2 font paths per use via `StaticFindObject` → `LoadAsset` fallback
   with class+path verification. Its table is a verified starting inventory (level L2
   entries), not a complete one.
5. **Native CI artifacts.** Every gameplay/audit run's artifacts (`ui-preview-*.json`,
   `acceptance-evidence.json`, audit JSONs) are evidence for promotion/demotion of
   registry entries (§4).

Procedure rule: discovery feeds the registry (§5) with an evidence citation per entry;
the registry, not memory or chat, is what downstream code consumes.

## 4. Verification ladder (discovered vs experimentally verified)

The directive requires the discovered-vs-verified distinction to be explicit. Four levels;
each promotion requires a cited artifact:

| Level | Meaning | Promotion evidence |
|---|---|---|
| **L0 discovered** | Name/path recorded from a survey, pak listing or header dump; never loaded | survey/pak/header artifact reference |
| **L1 loaded-confirmed** | Object present in a loaded-object survey | audit JSON + run id |
| **L2 runtime-resolved** | `StaticFindObject`/`LoadAsset` returns the object; class+path check passes; running code consumes it without error | resolution log / production use |
| **L3 experimentally-verified** | A native run proves the intended behavior (render, bind, instantiate) with non-vacuous evidence | run id + gate verdict in artifacts |

Rules:

- Levels only rise with cited evidence; a demotion (game update, failed re-resolution)
  gets a note explaining why. Silent demotion is forbidden — same principle as honest
  counters elsewhere in this project.
- L2 resolution must revalidate on each use, as `ale_resources.lua` does today: a game
  update or GC must not crash the UI. Cached handles are untrusted across engine
  boundaries (held UE4SS proxies go functionally stale across verbs even when
  `IsValid()` reports true); resolve by path per session, trust read-backs, never setter
  return values.
- "A static mesh being loaded does not make it a ready-made preview" (audit §1): L1 is
  never sufficient to claim a resource works for a purpose; that claim needs L3.

## 5. Machine-readable resource registry

### Location and format

One JSON file: `rebuild/resource-registry.json` at repo root (09 may relocate it into the
crate layout; the schema is location-independent). JSON because every existing project
artifact (`result.json`, `state.json`, audit JSONs) is JSON and the Rust side consumes it
with serde + `include_str!` — no new tooling.

```json
{
  "schemaVersion": 1,
  "game": { "name": "Abyssal Lapidary", "engine": "UE 5.7.4", "modLoader": "UE4SS 4.0.0" },
  "resources": [ /* entries below */ ]
}
```

### Entry schema

| Field | Required | Meaning |
|---|---|---|
| `id` | yes | Stable slug, e.g. `gem-cut.round-brilliant`, `ui.icon.noble-crystal`. Never reused for a different asset. |
| `role` | yes | What the rebuild uses it for, e.g. `preview.gem-mesh`, `ui.icon.crystal`, `ui.font.body`, `shell.window-frame`. Role is the contract; code references roles, not ids. |
| `class` | yes | UE class token: `Texture2D`, `StaticMesh`, `Material`, `MaterialInstanceConstant`, `Font`, `WidgetBlueprintGeneratedClass`, `TextureRenderTarget2D`, … Kept separate (audit §6: materials are not textures). |
| `objectPath` | yes | UE object path `/Game/…/Name.Name`. The only asset identifier — no filesystem paths, no bytes. |
| `level` | yes | `L0`–`L3` per §4. |
| `evidence` | yes (≥1 for L1+) | Artifact references: run ids, doc sections, audit file names. |
| `fallback` | no | What the rebuild uses if resolution fails (role-scoped, e.g. a generated placeholder). Absent = hard failure. |
| `notes` | no | Limits, anti-pattern history, demotion reasons. |

Seed example (levels as of this document):

```json
{ "id": "gem-cut.round-brilliant", "role": "preview.gem-mesh", "class": "StaticMesh",
  "objectPath": "/Game/AGCMC/OreAndGem/Meshes/Cuts/SM_Cut_RoundBrilliant.SM_Cut_RoundBrilliant",
  "level": "L0", "evidence": ["docs/native-resource-audit.md §1"],
  "notes": "Family of 41 SM_Cut_* meshes; material assignment and mesh-to-mineral mapping unestablished." },
{ "id": "ui.icon.noble-crystal", "role": "ui.icon.crystal-fallback", "class": "Texture2D",
  "objectPath": "/Game/AGCMC/UIMisc/Texture/T_Icon_NobleCrystal.T_Icon_NobleCrystal",
  "level": "L2", "evidence": ["ale_resources.lua paths.nobleGem", "run 50280409368"] },
{ "id": "rt.show-item", "role": "preview.render-target", "class": "TextureRenderTarget2D",
  "objectPath": "/Game/AGCMC/UIMisc/Material/RT_ShowItem.RT_ShowItem",
  "level": "L1", "evidence": ["run 50280409368 ui-native-audit.json"],
  "notes": "Producer/consumer path unverified; native runs show the game's own BP_ItemCamera_C feeds it via SceneCaptureComponent2D in Map_Game." }
```

### Invariants (enforced by a lint script before any consumer trusts the file)

1. `objectPath` matches `^/Game/[A-Za-z0-9_/]+(?:\.[A-Za-z0-9_]+)?$`; no absolute
   filesystem paths, no base64 blobs, no binary content of any kind (§5 directive).
2. Every entry at level ≥ L1 cites at least one evidence reference that exists in-repo
   or names a run id.
3. `class` token in the entry equals the class prefix reported by resolution read-backs
   when L2+ (the `scalar(o)` check in `ale_resources.lua` is the precedent).
4. A role used by rebuild code must exist in the registry; a registry entry at L2+ with
   no known consumer is flagged, not deleted (it may be pending work).
5. Levels are monotonic per id unless a `notes` demotion record exists.

### Consumption by the rebuild

- Rust: `include_str!` the registry, deserialize with serde; an unknown required field or
  malformed path fails the build — compile-time correctness (§2) applied to data.
- Offline verification: the lint script runs in CI before expensive native execution
  (§2 priority) and checks invariants 1–5 plus path-existence against the latest survey
  artifact when available.
- Native runtime: the resolver consumes `objectPath` strings only (string paths, never
  `FName` — FName is absent from this engine's Lua/reflection surface and passing plain
  strings where FName is expected crashes the process natively; this constraint shapes
  the whole registry design).
- Game updates: re-run discovery (§3); entries whose paths fail to resolve are demoted
  with a note; the build keeps working on `fallback` roles until re-verified. The
  registry is revalidated per session, mirroring the resolve-per-use rule.

## 6. Reuse hierarchy

Ordered; first applicable tier wins. Tier assignment is recorded per registry entry.

| Tier | Strategy | Acceptance criteria |
|---|---|---|
| **T1 direct reference** | Resolve the game asset by path at runtime and use it as-is (`StaticFindObject`/`LoadAsset`, class+path verified, revalidated per use). No extraction, no copies, no redistribution. | L2+; read-back proof; works on the Shipping build's quirks (§7). **Default for textures, meshes, materials, fonts.** |
| **T2 component reuse** | Instantiate the game's own widget blueprints (`WBP_GCMCWindow`, `WBP_GCMCButton`, `WBP_CodexButton`, `WBP_MineralCatalogRowBase`, …) inside mod-owned UMG. | Leaf-first inspection order from the audit (window → buttons → row → detail); dependency inspection before construction (e.g. `WBP_DetailItem`'s GameInstanceSubsystem lookup); L3 safety proof per widget. Heavier workflow widgets are reference implementations, not candidates. |
| **T3 repurposing** | Use an asset outside its intended semantic role (tint, stretch, restyle). | Allowed only with an explicit role record + notes; every instance is a deliberate deviation. Documented anti-patterns to avoid: Codex selected-row texture bound to all button states; ornament icons used as navigation; generic Noble Crystal icon standing in for per-mineral portraits; decorative Alchemical Madness font for labels. |
| **T4 original creation** | The rebuild creates its own assets where nothing suitable exists. | Original work only — no byte-level derivation from proprietary assets; justified when T1–T3 fail or the asset does not exist. Last resort. |

**Forbidden at every tier:** extracting, decrypting or redistributing pak contents;
committing game asset bytes to the repo; modifying game files or saves; binding the
game's shared `RT_ShowItem` for mod-owned preview (the mod owns its preview camera and
render target — existing invariant).

## 7. Known engine constraints that shape reuse

Verified natively (see `abyssal-native-ci` skill and Phase 1C–1E docs):

- String paths only; FName absent from the reflection surface — registry entries are
  path strings by necessity, not just convention.
- Held UE4SS proxies go functionally stale across verbs even when `IsValid()` is true;
  resolve by stored full name per verb, trust read-backs.
- Runtime-spawned components may not register (`AddComponentByClass` + capture renders
  nothing on this build); resolve owned properties first, add last, record which source
  proved it.
- `SetStaticMesh`/`SetMaterial` can report success while no-op'ing on owned-component
  proxies; verify every bind by read-back at bind time.
- Cross-verb capture-rig reuse is partially dead (stale component proxies); pooled rigs
  adopt display roots and lights by name and respawn the capture per claim.
- The Shipping build cannot prove specimen-specific rendering deltas above noise with
  every proving surface clean; treat such claims as L0/unproven, never promote them.

These constraints are why the registry records *how* a resource was proven (evidence +
resolution route), not just that it exists.

## 8. Open questions for 09

- Does the Rust side resolve assets through the same UE4SS surface (Lua-hosted adapter)
  or a C++ adapter (Architecture A)? The registry schema is independent of the answer;
  only the resolver implementation changes.
- Whether `RT_ShowItem`'s producer path (`BP_ItemCamera_C` in Map_Game) can be adopted
  as T1 for gem presentation, or whether the rebuild must own its preview pipeline
  (§11 asks whether SceneCapture2D is avoidable entirely).
- Pak-listing procedure (§3 step 2) needs runner confirmation of layout before it becomes
  a standing discovery source.
- Mesh-to-mineral mapping for the 41 `SM_Cut_*` meshes is unestablished; it likely needs
  a data-side survey (game save/catalogue fixtures) rather than asset inspection.