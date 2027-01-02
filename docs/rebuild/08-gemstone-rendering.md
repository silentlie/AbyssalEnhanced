# 08 — Gemstone rendering: can the SceneCapture2D architecture be avoided? (Phase 1H §11)

Status: INVESTIGATION RECORD. Every external claim cites a primary source (crates.io /
GitHub API metadata fetched 2026-12-24, official docs); every in-repo claim cites a file,
run id or doc readable on the checked-out branches (`phase-1h/rust-rebuild`). Items that
could not be verified are marked **UNVERIFIED** and collected in §7 with the evidence
that would resolve them. No results are invented; measurements that do not exist are
recorded as unavailable. Per directive §11/§3 this document does **not** propose repairs
to the legacy rendering path; its findings feed the rebuild architecture only.

Target stack (from `00-status.md`): Abyssal Lapidary (project GCMC), UE 5.7.4 Shipping,
UE4SS 4.0.0, Windows x64, self-hosted CI under **WARP software rendering**. Consistent
with doc 03's recommended Architecture A (Rust staticlib core + minimal handwritten C++
cppmod adapter [R3]) and doc 02's reuse hierarchy T1–T4 [R2].

---

## 1. Executive summary

**Recommendation: yes — avoid the SceneCapture2D architecture entirely for the rebuild's
gemstone presentation.** Present gems through an independent Rust renderer (procedural
cut geometry + approximate material response) whose pixels are blitted into a
mod-owned `UTextureRenderTarget2D` and displayed by the UI surface chosen in doc 04;
keep the static mineral-tinted icon path as the standing fallback until the live path
passes the same acceptance gate the capture path never passed.

The deciding evidence is in-repo, not hypothetical:

1. **The dedicated capture path has never produced specimen-specific pixels on this
   build.** Four placement designs, two world-rendering modes, pooling on and off:
   specimen A/B deltas 0.12–1.34%, always below the 2% silhouette floor; fresh captures
   render world-level content only, and test-mesh pixels never reached the render target
   under any design (§5, [R6][R7]). The production live-preview gate is OFF for exactly
   this reason (`LIVE_PREVIEW_ENABLED=false`, commit `ef9190a`, PR #48 [R1]).
2. **The capture-rig lifecycle is the leak class, measured.** Destroy surfaces inert on
   this build (run 50653198981 [R4]); cumulative transient growth +1 actor per cycle over
   100 cycles (1910→2010, run 50957916841 verb 820 [R6]); pooled captures no-op across
   verbs (Phase 1C confirmed cause [R5]); uniform-zero-alpha RT exports (verb 770
   `alpha-unmoved` [R6]). The native C++ PoC fixed destruction (100/100
   destroyed-verified, run 51276202063 [R8]) but is still the legacy architecture — and
   fixed lifecycle does not fix the unproven pixels.
3. **Reusing the game's own preview system does not avoid SceneCapture2D either.** The
   game's item-preview producer is `BP_ItemCamera_C` feeding `RT_ShowItem` through its
   own `SceneCaptureComponent2D` (audit run 50759149690 [R9]) — capture-based by
   construction — and binding that shared target is forbidden by the standing invariant
   [R2], with an unverifiable draw path (flat-region verdict) and FName absent from the
   Lua surface [R9][R6].
4. **A compliant independent path exists.** Procedural cut geometry following the game's
   `SM_Cut_*` convention is original work (T4, allowed [R2]); Rust tooling for it is
   mature enough to prototype (pleochroma prior art [E5]); pixel upload into a
   mod-owned RT via `UpdateTextureRegions`/`UpdateTexture2D` is a working primitive on
   this build [R2 §7]; and the whole render path is offline-testable, which the capture
   path can never be (§10 same-UI mandate [R10]).

**Confidence: medium.** Avoidance is strongly supported by the negative evidence against
the capture path (points 1–3). The replacement path carries two UNVERIFIED critical
unknowns shared with doc 04 — the in-game blit/display path under the C++ adapter, and
WARP frame cost for gem shading — both resolvable by the prototypes in §8 before
commitment. If doc 09 rules that *in-world* authenticity (game-rendered pixels inside the
world) is a hard product requirement, then engine-side capture is the only route to it —
and §5 shows even that route has never proven specimen-specific rendering here. That
ruling belongs to doc 09, not to this document.

---

## 2. What the game itself uses for item previews (evidence base)

Investigated per directive §11 from repo evidence only; no game install exists locally
(all discovery runs on the homelab runner [R2 §2]).

- **Producer named.** Run 50759149690 (`previewaudit` verb 740, [R9]): the native
  producer is `BP_ItemCamera_C`, placed in Map_Game's PersistentLevel, feeding
  `/Game/AGCMC/UIMisc/Material/RT_ShowItem.RT_ShowItem` through its own
  `SceneCaptureComponent2D`. The game's item-preview system is therefore a
  blueprint-owned camera writing a shared target.
- **Consumers loaded-confirmed.** Run 50280409368 (`ui-native-audit.json` [R11]):
  `RT_ShowItem`, Codex `Image_CodexItem_ItemShow`/`Image_CodexItem_Texture` and
  Inventory `Image_ItemShow` confirmed loaded; the audit cannot prove a live binding
  between them.
- **Display materials.** `MI_ItemShow_Plain/CodexMineral/Sketch` all resolve and parent
  to `M_ItemShow` [R9]. FName is absent from this engine's Lua surface, so texture-parameter
  writes stay impossible [R9]; `SetBrushFromMaterial` on a throwaway UMG image calls ok,
  but reading the brush back raises on `SlateBrush.Material`, and whether Slate draws its
  content was not proven [R9]. Verb 780's known-opaque-material test presented a flat
  region [R6 §4].
- **Gem artwork.** The game ships no per-mineral gem artwork: generic crystal icons plus
  one material instance per mineral (`MI_<name>`) used for mesh binding, not UI art [R9].
  The catalogue detail panel's static display is a mineral-tinted sphere + faceted icon
  path today [R1][R9].
- **Cut geometry exists in-engine.** 41 `SM_Cut_*` static meshes under
  `/Game/AGCMC/OreAndGem/Meshes/Cuts/` (RoundBrilliant, Emerald, Asscher, Oval, Pear,
  Marquise, Briolette_Drop, OldEuropeanCut…) — discovered (L0); mesh-to-mineral mapping
  unestablished [R2][R12]. The legacy host binds `SM_Cut_RoundBrilliant` + `MI_<gem>`
  through the same resolver convention [R4].

Consequence for §11: the game's own preview system *is* SceneCapture2D-based, so
"reuse the native system" cannot answer "avoid SceneCapture2D"; it can only inherit it —
plus the shared-resource and unverifiable-draw problems above.

---

## 3. Options evaluated

Scores use: **VA** visual authenticity · **GR** existing game-resource reuse ·
**RQ** rendering quality · **LC** resource lifecycle complexity (low = good; the legacy
leak class) · **RP** runtime performance · **CP** compatibility across game updates ·
**MT** maintenance · **IE** implementation effort (low = good). Cells are terse verdicts;
the consolidated matrix is §4.

### 3.1 Reuse the game's native preview system (`BP_ItemCamera_C` → `RT_ShowItem`)

**Mechanism.** Bind the game's shared `RT_ShowItem` (via its `MI_ItemShow_*` material
brush) into the mod panel and let the game's own camera render selections into it; zero
mod-spawned actors.

**Evidence.** Producer/consumer confirmed loaded [R9][R11]; but (a) binding the shared
target for mod-owned preview is forbidden at every reuse tier by the standing invariant
[R2 §6]; (b) the brush bind is unverifiable from the available surfaces (read-back
raises; flat-region presentation measured [R9][R6]); (c) FName absence blocks texture-
parameter writes [R9]; (d) the shared target only updates when the game's own
item-show flow runs, not on mod catalogue selection — there is no verified surface to
drive `BP_ItemCamera_C` from the mod on demand (**UNVERIFIED**); (e) it is still
SceneCapture2D internally (§2).

**Scores:** VA high-in-principle / unproven-drawable · GR high (but forbidden) · RQ
inherits game quality · LC low (no actors) but shared-resource contention · RP negligible
· CP fragile (shared resource, FName gap) · MT medium (unverifiable bind) · IE low *if*
it worked — it does not. **Rejected** as a primary path; revisit only if a future engine
surface exposes brush read-back or FName [R9].

### 3.2 Dedicated Unreal capture resources (mod-owned SceneCapture2D + RT — the legacy path)

**Mechanism.** Mod-owned `SceneCaptureComponent2D` + `TextureRenderTarget2D` per slot;
specimen mesh (`SM_Cut_*`, T1) and material (`MI_<gem>`, T1) bound to display actors;
`CaptureScene` per claim; pixels displayed through a dynamic material sampling the RT.
This is exactly `ale_preview_host.lua` today [R4] and the native PoC's E4 shape [R8].

**Evidence.** The full cost ledger is §5. Key measured facts: world-level pixels only
across four placement designs (A/B delta ≤1.34% vs the 2% floor [R6][R7]); pooled
captures no-op across verbs — confirmed cause of blank exports [R5]; destroy surfaces
inert → +1 actor/cycle cumulative growth over 100 cycles [R6 §5]; uniform-zero-alpha RT
exports, every Lua forcing surface unmoved [R6 §4]; raw RT brushes draw flat in UMG,
material brushes need FName [R4][R9]. The native C++ route dissolves the lifecycle half
(ShowOnlyActors/ClearColor writable via SDK struct offsets; 100/100 destroyed-verified
rigs, run 51276202063 [R8][R13]) — but the pixel half was never proven natively either:
no run has shown specimen-specific content reaching a capture RT on this build.

**Scores:** VA high-in-principle, unproven-here · GR high (T1 meshes/materials) · RQ
world-only pixels measured · LC **worst — this option *is* the leak class** · RP extra
actors + capture passes under WARP · CP fragile (per-build surface behaviour: inert
destroy, TrivialObject setters, stale proxies) · MT heavy (Phase 1C/1D/1G history) · IE
already spent, still gated off in production [R1]. **Avoided for the rebuild**; retained
as last-resort fallback only if doc 09 rules in-world authenticity mandatory (§6).

### 3.3 Independent Rust rendering (wgpu / CPU raster, offscreen → blit into mod-owned RT)

**Mechanism.** A Rust renderer draws the gem offscreen (wgpu or pure-CPU raster); pixels
are uploaded via `UpdateTextureRegions`/`UpdateTexture2D` into a mod-owned
`UTextureRenderTarget2D`; a UMG image widget (or whatever doc 04 selects) displays it.
No engine actors, no capture component, no world interaction for the render itself.

**Evidence.** Doc 04 establishes the substrate facts [R10]: wgpu enumerates WARP as a
normal adapter on headless boxes (wgpu issue #2010 [E1]); `egui_wgpu` logs
"Software rasterizer detected" for CPU adapters [E2]; a real eframe app ran
`egui_wgpu` on D3D12-over-WARP on a GPU-less Windows Server at pixel-proportional CPU
cost (issue #476 table — app-specific, not a benchmark [E3]); the glow/OpenGL backend
fails on GPU-less Windows (system OpenGL 1.1 [E3]) — never use it here; the CPU-blit-
into-RT path is engine-side and WARP-safe, with `UpdateTexture2D` recorded as a working
pixel-write primitive on this build [R2 §7]. The Lua-surface alpha/brush failures
(§3.2) are marshalling artifacts of the UE4SS Lua binding; native struct-offset writes
bypass them (Phase 1E §C analysis [R13]) — **UNVERIFIED natively** until a prototype
runs (§8 P-G2). Direct GPU texture sharing between wgpu and UE RHI: UNVERIFIED [R10];
CPU blit is the honest first path.

**Scores:** VA medium (our renderer, not the game's — closable via §3.5/§3.6 material
work) · GR low for the gem itself (no game mesh bytes; T4 geometry), UI-chrome reuse per
doc 04 · RQ controllable, WARP cost unmeasured on this runner · LC **best — zero engine
actors for the render path**; one mod-owned RT + blit · RP CPU-bound under WARP,
pixel-proportional [E3] · CP immune to game updates for geometry/materials; only the
blit/display surface depends on engine quirks · MT strong — Rust-native, offline-
testable by construction (§10 fit [R10]) · IE medium-high (renderer + harness shared
with doc 04's P1/P2). **Primary candidate**, combined with §3.5.

### 3.4 Direct rendering of compatible game mesh data (.psk/.pskx/.uasset in Rust)

**Mechanism.** Read the game's cooked cut meshes outside the engine and render them with
the §3.3 substrate, keeping true mesh authenticity without capture.

**Evidence.** Licensing first: extracting, decrypting or redistributing pak contents is
forbidden at every tier [R2 §6; directive §5]. So offline extraction of `SM_Cut_*` bytes
into the repo is out of scope by rule, not by tooling. Runtime read-back of loaded
`UStaticMesh` render data through the C++ adapter (no extraction, objects already
loaded) is conceivable but **UNVERIFIED deep adapter work** — doc 04 marks runtime
pixel/glyph read-back from loaded UE objects UNVERIFIED for textures [R10]; mesh vertex
data is a harder surface still. Tooling survey (crates.io metadata fetched 2026-12-24
[E4]): `uasset` 0.6.0 (MIT OR Apache-2.0, updated 2025-06-24) parses `.uasset` headers
but its README targets assets "as old as 4.10… intended to be updated to… 4.26" — UE 5.7
cooked content support unproven; `unreal_asset` 0.1.16 (2023) older still; `uesave`
0.7.1 is save-file (GVAS) only, not meshes; `unrealfs` 0.1.0 (MIT, created 2026-10-16,
153 downloads) has a `static_mesh` reader and an `is_ue5` flag but is weeks old with no
evidence against UE 5.7 cooked packages. glTF: the exporter plugin ships with the engine
since 5.1 and exports via the **editor** (Content Browser / Python / C++), with runtime
export requiring editor-pre-baked proxy materials [E6][E7] — unavailable for a shipped
title without engine source/project access (Phase 1E: "requires source access… not
available" [R8]). `.psk/.pskx`: no evidence such files exist in this installation; the
pak-listing procedure's layout is unconfirmed on the runner [R2 §3] — **UNVERIFIED**, and
UE5 ships cooked StaticMesh in `.uasset/.ubulk`, not legacy psk formats.

**Scores:** VA high *if* data obtainable · GR high-in-intent, blocked by licensing +
tooling immaturity · RQ = §3.3 · LC same as §3.3 · RP same · CP fragile (cooked-format
drift per UE version; young parsers) · MT heavy (parser maintenance or read-back
adapter) · IE high. **Rejected** as a rebuild path; note for doc 09 only if a future
runner pak survey changes the licensing picture (it cannot — extraction stays forbidden).

### 3.5 Procedural gemstone geometry in Rust

**Mechanism.** Generate faceted gem geometry from cut-pattern tables matching the game's
`SM_Cut_*` naming convention (RoundBrilliant, Emerald, Asscher, Oval, Pear, Marquise,
Briolette_Drop, OldEuropeanCut — 41 meshes [R2][R12]); render with the §3.3 substrate.
Material response: fake dispersion/specular (cheap, WARP-safe) versus physically-based
(refractive facet transport — heavier; see pleochroma's path-traced vs ray-traced split
[E5]).

**Evidence.** Prior art exists in-crate: `pleochroma` (MIT, 0.12.4, updated 2026-12-06,
repo pushed 2026-12-06, 10 stars [E5]) implements the 57-facet Standard Round Brilliant
as a plane B-rep (`StandardGemCuts::standard_round_brilliant`: crown table, star, kite,
upper-girdle, girdle, pavilion, culet planes [E5b]) plus path-traced spectral fire and a
lighter ray-traced RGB approximation. It is a candidate dependency or reference, not a
commitment — young crate (450 downloads), and the directive's ponytail rule prefers the
smallest thing that works: the round-brilliant plane set alone is ~60 lines of facet math
if we own it. This is T4 original creation — justified because T1–T3 fail for
out-of-engine rendering (no redistributable mesh bytes [R2 §6]; §3.4 rejected). Geometry
is pure data: deterministic, offline-testable, zero lifecycle.

**Scores:** VA medium (approximates cut silhouettes; the game's exact meshes stay
in-engine-only) · GR none (T4, compliant) · RQ good with facet shading; spectral fire
possible but WARP-heavy [E5] · LC trivial (pure data, no actors) · RP cheap geometry;
shading cost = §3.3's · CP immune to game updates · MT low (own code or one MIT dep) ·
IE medium (start with round brilliant + a few families; the 41-mesh convention maps to
well-known cuts). **Adopt** as the geometry layer of the recommendation.

### 3.6 Independent lighting and material approximation

**Mechanism.** Approximate the game's `MI_<gem>` material response without loading them:
per-mineral colour from catalogue data (the static path already tints by recorded mineral
colour [R9][R14]) + approximate gem material response (specular/dispersion model per
§3.5). Not a standalone option — it is the material layer that must accompany §3.3/§3.5
(there is nothing to light without geometry, and no renderer without materials).

**Evidence.** The catalogue carries per-mineral colour (`P.colour(r)` in
`ale_catalogue.lua` [R14]); `MI_<name>` instances exist per mineral under
`/Game/AGCMC/OreAndGem/Material/` [R4] but loading their parameters would couple the
renderer back to the engine (and FName/parameter-write surfaces are the measured weak
spots [R9]). Higher-authenticity alternative: resolve `MI_<gem>` at runtime through the
Architecture A adapter and read parameters natively (FName is native in C++ [R13]) —
keeps T1 authenticity but reintroduces engine coupling; **UNVERIFIED** whether MIC
parameter read-back is exposed on this build's reflection surface.

**Scores:** folded into §3.3/§3.5 rows. VA medium-high (colour-true, response
approximate) · GR low (catalogue data, not game assets) · LC/RP/CP/MT same as substrate ·
IE low-medium (tint table + one BRDF approximation). **Adopt** as the material layer;
defer physically-based dispersion until WARP cost is measured (§8 P-G3).

### 3.7 Static game-icon fallback

**Mechanism.** Display the game's mineral-tinted icon path (`T_Icon_Crystal` /
`T_Icon_NobleCrystal`, tinted by recorded mineral colour) — no capture, no actors, no
FName. This is the current production behaviour with the live gate off [R1][R9].

**Evidence.** Icons are L2 runtime-resolved today (ALE consumes them via the
`ale_resources.lua` resolver [R2 §2]); the honest-unavailable doctrine already certifies
this display ("Private 3D preview honestly unavailable" milestone, check-visual-evidence
gate [R9]); zero lifecycle, zero FName dependency. Limits: generic icon standing in for
per-mineral portraits is a documented anti-pattern at T3 [R2 §6] — acceptable only as an
explicit fallback role record, and it is not a 3D render (never describe it as one [R12]).

**Scores:** VA low-medium (illustrated symbol, not specimen-specific 3D) · GR high (T1,
proven today) · RQ fixed 2D · LC trivial · RP trivial · CP robust (path revalidation per
session [R2 §4]) · MT trivial · IE near-zero (already shipped). **Keep as the standing
fallback / default display** until a live path passes the acceptance gate (§6).

---

## 4. Trade-off matrix (eight criteria × seven options)

Direction note: for LC, RP, CP, MT, IE — lower/better is stronger; for VA, GR, RQ —
higher is stronger. G = good, F = fair, P = poor.

| Option | VA | GR | RQ | LC | RP | CP | MT | IE |
|---|---|---|---|---|---|---|---|---|
| 3.1 native preview reuse | F (unproven draw) | G* (forbidden) | F | G | G | P | F | G |
| 3.2 dedicated capture (legacy) | F (world-only pixels) | G | F | **P (leak class)** | F | P | P | P (spent, gated off) |
| 3.3 independent Rust render + blit | F→G (with 3.5/3.6) | P (gem), G (chrome via 04) | F→G (measurable) | **G** | F (WARP cost unmeasured) | G | G | F |
| 3.4 game mesh data in Rust | G (if obtainable) | P (licensing/tooling) | = 3.3 | = 3.3 | = 3.3 | P | P | P |
| 3.5 procedural geometry | F | — (T4 compliant) | G (facet shading) | G | G | G | G | F |
| 3.6 material approximation | F→G | P | = substrate | = substrate | = substrate | G | G | G |
| 3.7 static icon fallback | P | G | P (2D) | G | G | G | G | G |

\* 3.1's GR is nominally high but the binding is forbidden by the standing invariant
[R2 §6] and the draw path is unverifiable [R9] — it does not survive contact with the
rules or the measurements.

Reading: no single option wins everywhere; 3.3+3.5+3.6 together cover every criterion
except VA-closed-by-authenticity, and 3.7 covers the honesty gap until 3.3 is proven.
3.2 dominates every "avoid" column and loses every "keep" column — it is the option the
rebuild exists to leave behind.

---

## 5. Legacy-path cost analysis (what Phase 1C/1D/1G history proves)

The capture-rig complexity ledger, measured — each row is a defect class the rebuild's
architecture must not inherit:

| Defect class | Measured evidence | Where |
|---|---|---|
| Stale cross-verb proxies | Held `SceneCaptureComponent2D` proxies go functionally stale across verbs (`IsValid()` true yet methods raise / read zeros); adoption must re-resolve by full name per session | [R4] resolver comments; [R2 §7]; run 365f33d cited in-host |
| Pooled captures never adopted | Pooled/adoption path reuses a held capture component; `CaptureScene` no-ops → every pooled claim exported a blank RT, in BOTH world-rendering modes; fresh per-verb captures render non-blank with proven material binds | Phase 1C matrix: A/B7 blank vs C/D non-blank, confirmed cause [R5] |
| Inert destroy surfaces | All four destroy surfaces (`K2_DestroyActor`/`DestroyActor`/`Destroy`/`SetLifeSpan`) callable, zero destruction flags afterwards; released geometry retained pooled, never freed | Run 50653198981 [R4]; [R9] |
| Cumulative actor growth | +1 transient actor per lifecycle cycle over 100 cycles (1910→2010); per-cycle spawn bounded at 1 after warm pool, cumulative growth unbounded because destroy is inert | Run 50957916841 verb 820 [R6 §5]; issue #47 [R9] |
| Uniform-zero-alpha RT exports | Alpha measures 0 for all 65536 exported pixels (`preview-rt-a.png` et al.); every Lua-reachable forcing surface (ClearColor write, `SetClearColor`, Format, widget ColorAndOpacity) leaves it unmoved (`alpha-unmoved`) | Run 50957916841 verb 770 [R6 §4] |
| World-level pixels only | Dedicated rig renders world content, nothing specimen-specific: A/B delta 0.12–1.34% vs the 2% silhouette floor across four placement designs; fair-geometry cooked-mesh re-test shows scattered ±1-channel jitter (249 clusters ≤6 px), not contiguous gem pixels | [R6 §1][R7]; runs through 50736854262 [R9] |
| UMG display path broken | Raw RT brush: `SetBrushFromTexture` succeeds natively but Slate draws empty; material brushes draw but need FName (absent); throwaway-widget `SetBrushFromMaterial` presents a flat region | [R9][R6 §4][R4] |
| Isolation surfaces unwritable | ShowOnlyActors/bUseShowOnlyList/ShowOnlyList reads as userdata, rejects writes (`write-not-reflected`); component visibility writes not reflected (`hiddenCount=0`) | Run 50957916841 verbs 750/810 [R6 §3] |
| Camera placement inert | `SetActorLocation`/rotation surfaces are TrivialObjects or silent; spawn transform arguments may be ignored; placement must be proven by read-back per surface | [R4][R6 §2] |

What the native C++ PoC changed and what it did not: destruction became verifiable
(100/100 destroyed-verified capture rigs in Map_Game, run 51276202063 [R8]; SDK struct
offsets make ShowOnlyActors/ClearColor writable where Lua could not [R13]) — but no run
has shown specimen-specific pixels reaching a capture RT, and Phase 1G's retention
matrix (run 51331124327, artifacts pending per `00-status.md`) tests lifecycle variants
of the same architecture, with known observation defects already adjudicated [R8]. The
cost of the legacy path is therefore not "bugs to fix" — it is an architecture that has
never met its own acceptance gate on this build. Per §11, this document does not propose
repairing it.

---

## 6. Recommendation for the rebuild (with fallback chain)

**Primary: independent Rust rendering (3.3 + 3.5 + 3.6).** Procedural cut geometry
following the `SM_Cut_*` convention, approximate material response driven by catalogue
mineral colour (+ optional fake dispersion/specular), rendered offscreen by a Rust
renderer (wgpu or pure-CPU raster — doc 04's framework decision governs the substrate),
blitted via `UpdateTextureRegions`/`UpdateTexture2D` into a **mod-owned**
`UTextureRenderTarget2D`, displayed by the doc 04 UI surface. This shape:

- avoids SceneCapture2D entirely — no capture actors, no capture components, no world
  interaction for the render path, dissolving every defect class in §5 except the blit
  surface itself;
- satisfies §10's same-UI-offline mandate by construction (the renderer runs offline
  with identical code; the capture path can never satisfy it [R10]);
- keeps T4 licensing clean (original geometry; no pak bytes [R2 §6]);
- is immune to game-update drift for everything except the display blit.

**Fallback chain (ordered):**

1. **Static mineral-tinted icon (3.7)** — the standing honest display until the live
   path passes the gate below; already the production behaviour [R1][R9].
2. **Live procedural preview (primary)** — flips on only when it meets the same
   acceptance doctrine the capture path never met: specimen A/B RT/pixel delta ≥ 2%
   silhouette floor, non-blank content regions, zero orphan growth [R9]. Measurable
   *offline* now — a first for this product.
3. **Dedicated native SceneCapture2D rig (3.2)** — last resort, only if doc 09 rules
   in-world authenticity mandatory. Shape: Architecture A adapter owning the capture
   lifecycle natively (PoC-proven destruction [R8], SDK-writable ShowOnlyActors/ClearColor
   [R13]), with the honest-unavailable doctrine still applying because specimen-specific
   pixels remain unproven on this build (§5).

**On the directive's conditional:** SceneCapture2D is *not* unavoidable for the rebuild's
gemstone presentation — §5's measured record shows the capture path cannot deliver
specimen-specific rendering here, and §3.1/§3.4 show the "reuse" routes do not dissolve
it. It *is* the only route to in-world authenticity (game-rendered pixels inside the
world), and that requirement — if it exists — is doc 09's ruling, not this document's.

---

## 7. Open questions for doc 09

| # | Question | Resolving evidence |
|---|---|---|
| 1 | Does §10's same-UI-offline mandate bind gem-preview pixels too? (Procedural renderer satisfies it by construction; capture never can.) | Doc 09 ruling on [R10] §5 vs product needs. |
| 2 | Is in-world authenticity a hard requirement (doc 01 capability classification), or is UI-panel presentation sufficient? Decides whether fallback 3 re-enters. | Doc 01 cross-check + doc 09 ruling. |
| 3 | Native blit path: does `UpdateTextureRegions`/`UpdateTexture2D` from the C++ adapter upload and display correctly under WARP (Lua-surface writes measured inert/alpha-unmoved; struct-offset writes bypass marshalling per Phase 1E §C)? | §8 P-G2 prototype run. |
| 4 | WARP frame budget for procedural gem shading at panel resolutions (only third-party app-specific numbers exist [E3]). | §8 P-G3 measurement. |
| 5 | pleochroma as dependency vs owned facet math: maturity (0.12.4, ~450 downloads, 10 stars [E5]) vs control; licensing clean (MIT) either way. | Prototype comparison (§8 P-G1). |
| 6 | Mineral colour source for material approximation: catalogue fixture data (`P.colour` [R14]) vs runtime `MI_<gem>` parameter read-back through the adapter (higher authenticity, engine coupling; exposure UNVERIFIED). | Adapter spike; registry entry decision. |
| 7 | Which `SM_Cut_*` families need procedural equivalents first, and does mesh-to-mineral mapping (unestablished [R2 §8]) gate it? | Product decision + data-side survey of catalogue fixtures. |
| 8 | Does the ≥2% silhouette-floor doctrine apply to offline-rendered procedural output (it should — now measurable without a game process)? | Harness design in §8 P-G1; doc 09 confirmation. |

---

## 8. Prototype plan for the top option (smallest first, each independently falsifiable)

Runner access is blocked until the Phase 1G run completes (`00-status.md` Blockers);
P-G1 needs no runner at all.

### P-G1 — offline procedural round brilliant (~1 dev-day, no runner)

**Build:** Rust module generating the 57-facet Standard Round Brilliant plane set (own
math or pleochroma-derived [E5b]) + facet-shaded raster (CPU or wgpu-CPU) rendering one
gem per mineral tint from catalogue colour data; A/B two specimens; screenshot + pixel
assertions offline (§10 path).

**Measure:** (1) A/B pixel delta fraction against the 2% silhouette floor; (2) render
time per frame at 256×256 and panel resolution; (3) geometry closure (watertight solid,
no degenerate facets); (4) whether pleochroma-as-dep or owned math is smaller.

**Falsifiable outcome:** if delta < floor or geometry fails closure, record and stop —
the procedural path does not meet the doctrine either, and doc 09 falls back to 3.7 with
that evidence.

### P-G2 — native blit/display slice (~1 dev-day + 1 runner window, shared with doc 04 harness)

**Build:** mod-owned `UTextureRenderTarget2D`; C++ adapter uploads a test pattern via
`UpdateTextureRegions`/`UpdateTexture2D`; UMG image widget displays it; existing
screen-region pixel measurement (the deterministic proof method [R13 §D]).

**Measure:** displayed region shows content under WARP (distinct colours ≥ 2 where the
Lua path measured flat); upload cost per frame recorded. This resolves open question 3
and doc 04 Q7's display half.

**Falsifiable outcome:** flat region after verified native upload ⇒ escalate to
game-side investigation (binding verified + pixels flat = fault in the UMG/Slate or
capture pipeline, per Phase 1E §D discipline), not more mod code.

### P-G3 — WARP frame-cost measurement (~0.5 dev-day + runner window)

**Build:** P-G1 renderer inside the P-G2 harness at 256×256 and at least one panel
resolution; fake-dispersion/specular material on vs off.

**Measure:** CPU cores / ms per frame under WARP (compare against the 15 fps cap context
from `00-status.md` defect notes and issue #476's app-specific table [E3]); decide
fake-vs-physically-based material response on measured cost, not assumption.

**Decision gate:** P-G1 ∧ P-G2 ∧ P-G3 all green ⇒ primary path confirmed for doc 09;
any red ⇒ record, stop, fall back per §6 chain (PoC evidence culture [R3 §7]).

---

## 9. What was skipped / not checked (ponytail note)

- Did **not** run any builds, game processes or prototypes; all runtime claims rest on
  recorded CI/run evidence re-read from the branch, not re-execution.
- Did **not** verify that `unrealfs`/`uasset` can parse UE 5.7 cooked packages (marked
  UNVERIFIED; rejection of §3.4 rests on licensing + editor-dependency, not a failed
  parse).
- Did **not** test pleochroma's renderer directly; its geometry/optics claims are cited
  from its published docs/source, and its maturity judged from crates.io/GitHub metadata
  only.
- Did **not** confirm whether `.psk/.pskx` files exist in this installation (pak
  listing layout unconfirmed on the runner [R2 §3]); UE5 cooking format reasoning is
  from general engine knowledge, marked as such where it matters (§3.4).
- Did **not** adjudicate Phase 1G results (run 51331124327 artifacts pending per
  `00-status.md`); §5 uses only already-recorded runs.
- Crate/repo metadata fetched 2026-12-24 via crates.io/GitHub APIs [E4][E5]; versions
  move — re-verify at prototype time.

## 10. Sources

In-repo (read on `phase-1h/rust-rebuild` / referenced branches, verified 2026-12-24):
- [R1] `docs/rebuild/01-existing-product.md` §2.7–2.8 (live-preview gate OFF,
  `ef9190a`, PR #48; preview pipeline model) and §1 (command surface).
- [R2] `docs/rebuild/02-game-resource-inventory.md` (reuse tiers T1–T4, §6 forbidden
  list incl. shared `RT_ShowItem` invariant, §7 engine constraints, `SM_Cut_*` family,
  icon L2 entries, `UpdateTexture2D` precedent).
- [R3] `docs/rebuild/03-rust-interop-feasibility.md` (Architecture A recommendation;
  §6.14 graphics integration; evidence culture).
- [R4] `AbyssalEnhanced/Scripts/ale_preview_host.lua` @ this branch (capture rig:
  pooling, adoption-by-name, destroy-surface ladder, run 50653198981 inert-destroy
  comment, `MI_<gem>`/`SM_Cut_RoundBrilliant` convention, mip-less-RT-flat-black note).
- [R5] `docs/phase-1c-rendering-isolation.md` (matrix A/B7 blank vs C/D non-blank;
  confirmed cause: pooled capture no-op; refuted world-render hypothesis).
- [R6] `docs/phase-1d-capture-isolation.md` (§1 four placement designs + run
  50964358443 fair-geometry jitter analysis; §2 camera surfaces; §3 show-only/visibility
  unwritable; §4 alpha-unmoved + flat-region + undecodable native export; §5 100-cycle
  bound, 1910→2010 growth; P2 native-integration gaps).
- [R7] `docs/native-preview-decisions.md` (established engine facts through run
  50736854262: world-level pixels only, A/B 2-of-4096; acceptance doctrine; production
  gate reasons; audit results run 50759149690; native outcome run 50802323227
  `unproven-engine-limitation`).
- [R8] `docs/phase-1e-native-cpp-feasibility.md` (merged at `b647e53`; §§A–D surfaces;
  source-access constraint) + `docs/rebuild/00-status.md` (run 51276202063 baseline
  PASS-ZERO-ORPHAN; run 51331124327 in progress; Phase 1G defect adjudication).
- [R9] `docs/native-preview-decisions.md` §Audit results (run 50759149690:
  `BP_ItemCamera_C` producer, MI_ItemShow parents, brush read-back raise, no per-mineral
  artwork) + §Static fallback + §Production gate.
- [R10] `docs/rebuild/04-gui-framework-evaluation.md` (§5 WARP section: wgpu #2010,
  egui-wgpu software warning, issue #476, glow/OpenGL 1.1, kittest #8918; §6 asset-reuse
  UNVERIFIED read-back; blit harness; §7 offline mandate per `07-offline-simulation.md`
  §5).
- [R11] `docs/native-resource-audit.md` (loaded-object counts; RT_ShowItem lead;
  `Image_ItemShow`/`Image_CodexItem_*` trace-candidate status; run 50280409368 audit).
- [R12] `docs/native-resource-audit.md` §1 (41 `SM_Cut_*` meshes; "a static mesh being
  loaded does not make it a ready-made preview").
- [R13] `docs/phase-1e-native-cpp-feasibility.md` §B/§C/§D (SDK struct-offset writes for
  ShowOnlyActors/ClearColor; native FName dissolves material-parameter writes;
  compositing-proof discipline).
- [R14] `AbyssalEnhanced/Scripts/ale_catalogue.lua` (per-mineral colour via `P.colour(r)`
  used by the static tinted path).

External (primary; fetched/cited 2026-12-24):
- [E1] wgpu issue #2010 "How is WARP activated?" (maintainer: WARP is just another
  adapter, incl. headless CI) — https://github.com/gfx-rs/wgpu/issues/2010 (via doc 04).
- [E2] egui-wgpu source: "Software rasterizer detected" warning for `DeviceType::Cpu` —
  https://docs.rs/egui-wgpu/latest/src/egui_wgpu/lib.rs.html (via doc 04).
- [E3] misterdownloadmanager issue #476 (eframe/egui_wgpu on D3D12-over-WARP without
  GPU; glow fails on OpenGL 1.1; CPU-cost table) —
  https://github.com/anefzaoui/misterdownloadmanager/issues/476 (via doc 04).
- [E4] crates.io metadata fetched 2026-12-24: `uasset` 0.6.0 (MIT OR Apache-2.0,
  updated 2025-06-24, README: assets from 4.10, "intended to be updated to… 4.26");
  `unreal_asset` 0.1.16; `uesave` 0.7.1 (GVAS saves only); `unrealfs` 0.1.0 (MIT,
  created/updated 2026-10-16, 153 downloads; `static_mesh`/`skeletal_mesh`/`texture`
  readers, `is_ue5` flag — https://github.com/lmmtrr/unrealfs,
  https://docs.rs/unrealfs/latest/unrealfs/all.html); `wgpu` 31.0.1 (updated 2026-12-05).
- [E5] pleochroma: https://crates.io/crates/pleochroma (0.12.4, MIT, updated
  2026-12-06, 450 downloads) + https://github.com/suitable-name/pleochroma (pushed
  2026-12-06, 10 stars, MIT; path-traced spectral fire / ray-traced approximation /
  solid views; `.asc` faceting designs) — fetched via crates.io/GitHub APIs 2026-12-24.
- [E5b] pleochroma round-brilliant source (57-facet plane set: table/star/kite/upper-
  girdle/girdle/pavilion/culet) —
  https://docs.rs/pleochroma/latest/src/pleochroma/geometry/cuts/round_brilliant.rs.html
- [E6] glTF Exporter plugin listing (ships with engine since 5.1; exports static/skeletal
  meshes, materials, levels via editor Content Browser / Python / C++) —
  https://www.fab.com/listings/ca4cc53a-8ff5-47b0-9715-b7cf4daa6a14
- [E7] Epic docs "Exporting Unreal Engine Content to glTF" + "Scripting glTF Exports"
  (editor-based export; runtime export requires editor-pre-baked proxy materials) —
  https://dev.epicgames.com/documentation/unreal-engine/exporting-unreal-engine-content-to-gltf ,
  https://dev.epicgames.com/documentation/en-us/unreal-engine/scripting-gltf-exports-in-unreal-engine
- [E8] UE4SS v4.0.0 release notes (UE 5.7 support; SDK generator/LayoutAsserts) —
  https://github.com/UE4SS-RE/RE-UE4SS/releases/tag/v4.0.0 (via doc 03).

Cross-references: `docs/rebuild/00-status.md` (status row for this doc),
`02-game-resource-inventory.md` (reuse tiers, invariants),
`03-rust-interop-feasibility.md` (Architecture A boundary),
`04-gui-framework-evaluation.md` (WARP/blit substrate, Q7 hand-off),
`07-offline-simulation.md` (§5 same-UI mandate),
`docs/native-preview-decisions.md` + `docs/phase-1c/1d` (legacy evidence base).