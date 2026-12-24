# 04 — GUI framework evaluation (Phase 1H §7)

Status: INVESTIGATION RECORD. Every external claim cites a primary source (framework
docs, crates.io metadata, GitHub issues/releases, official UE/UE4SS references);
in-repo claims cite files readable on the checked-out branches. Items that could not
be verified are marked **UNVERIFIED** and collected in §11 with the evidence that
would resolve them. No benchmarks were invented; measurements that exist are cited
with their provenance, and measurements that do not exist are recorded as unavailable.

Scope: evaluate GUI options for a ground-up Rust rebuild of the Abyssal Lapidary
workshop/catalogue mod **without premature commitment**. Consistent with doc 03's
recommended Architecture A (Rust `staticlib` core + minimal handwritten C++ UE4SS
cppmod adapter): the UI question is orthogonal to the integration architecture — any
option below sits behind the same boundary, except native UMG, which moves UI
construction into the C++ adapter itself (§4.1).

Target stack (from `00-status.md`, `.github/workflows/homelab-native-smoke.yml` [C20]):
UE 5.7.4 Shipping (`GCMC-Win64-Shipping.exe`), UE4SS 4.0.0, Windows x64, self-hosted
CI under **WARP software rendering** (game launched `-d3d11 -AllowSoftwareRendering`;
`d3d10warp.dll` load asserted in artifacts; runner preflight checks WARP runtime).
Design resolutions: 1280×720, 1440×900, 1920×1080, 2560×1440, 3840×2160.

Citation keys `[Cn]` resolve in §12. Crate/repo metadata was fetched live from the
crates.io and GitHub APIs on 2026-12-24 [C17][C18].

---

## 1. Executive summary

**Recommendation: no commitment. Two-track prototype, one shared integration harness.**

- **P1 — egui thin slice** (Rust-owned UI, `egui_wgpu` offscreen render → CPU pixel
  buffer → blit into a `UTextureRenderTarget2D` → displayed by a UMG image widget;
  offline snapshots via `egui_kittest`).
- **P2 — Slint thin slice** (same blit harness; Slint **software renderer**, pure CPU,
  headless screenshot pipeline via the testing backend).

Both share one risky unknown that neither framework answers alone: the **in-game
display path** (offscreen render → pixel upload → UMG widget) and **input forwarding**
(mouse/keyboard from UE into a Rust-owned UI). Whichever slice survives that path with
acceptable WARP frame cost and a working offline-screenshot pipeline wins §7.

If forced to name a default today: **egui** edges ahead on ecosystem maturity, clean
licensing (MIT OR Apache-2.0), and text shaping (recent CJK fixes [C6]); **Slint's
software renderer** edges ahead on CI safety (never touches D3D [C7]) and §10 offline
fidelity. The tie-breakers are exactly what the prototypes measure (§10). Native UMG
remains the asset-reuse and visual-quality fallback, but it **cannot satisfy §10's
pixel-level same-UI-offline mandate** as written (§8) — doc 09 must decide whether that
mandate binds, or UMG is excluded as the sole UI.

**Confidence: low-to-medium.** Every candidate has at least one UNVERIFIED critical
unknown; the two hard gates (WARP, §10 offline) are not yet jointly satisfied by any
option demonstrated in this repo.

---

## 2. Hard constraints that decide this evaluation

1. **WARP (critical).** CI has no GPU. UE itself renders fine under WARP (proven in
   this repo [C20]). Any framework needing hardware D3D features fails in CI; anything
   pure-CPU is immune by construction. wgpu-on-WARP works but is slow and has known
   crash reports (§5).
2. **§10 same-UI-offline** (`07-offline-simulation.md` §5 [C22]): the production UI
   implementation must render offline through the same code path, with screenshot and
   pixel assertions ("NO separate test-only UI implementation"). This excludes options
   whose rendering exists only inside the engine (native UMG, UE4SS ImGui tab) unless
   doc 09 relaxes the mandate.
3. **Architecture A boundary** (doc 03): Rust core + thin C++ adapter. UI options that
   push substantial UI construction into C++ (native UMG, UE4SS ImGui) grow the adapter
   beyond the "few hundred lines" shape doc 03 recommends.
4. **Game-resource reuse** (§2 priorities; doc 02 tiers T1–T4 [C21]): native UMG can
   consume game textures/fonts/widget-blueprints directly (T1/T2); Rust-owned renderers
   need pixel/glyph data they cannot currently prove they can obtain at runtime (§6).
5. **Professional visual quality (VQ gate)**: the game's own UI is UMG and looks the
   part; a Rust-owned UI must be styled to match. Doc 05 (visual design) needs GUI
   prototype screenshots first (`00-status.md`), so this evaluation feeds §8/§12.

---

## 3. Options evaluated

### 3.1 Native Unreal UMG/Slate controlled through the cppmod adapter

**Mechanism.** The C++ adapter constructs/updates UMG widgets (via UEPseudo/generated
SDK — the same surface the existing Lua mod uses today: 252 widget-blueprint classes
observed, `WBP_GCMCWindow` family [C21]); the Rust core owns state and produces UI
events/data; the adapter binds them.

**Evidence.**
- Engine rendering under WARP is proven in this exact CI ([C20]); UMG inherits that —
  zero GPU-compatibility risk by construction.
- T1/T2 reuse is native: resolve game `Texture2D`/`Font`/`WidgetBlueprintGeneratedClass`
  by path and use as-is (doc 02 tiers [C21]). The existing mod already does exactly this
  via Lua; a C++ adapter reproduces it with stronger typing.
- Input routing, focus handling vs gameplay, DPI scaling, and resolution independence
  are engine-native (UMG DPI curves, Slate input). No forwarding layer needed.
- Animation/transitions are engine-native (UMG animations, transitions).

**Weaknesses.**
- **§10 conflict (decisive):** UMG cannot render without the engine. Offline
  verification would be state-level only — no pixels, no screenshots, no pixel
  assertions from the same code path [C22]. This violates §10 as written unless doc 09
  reinterprets it.
- Grows the C++ adapter: widget construction/binding is substantial C++ surface, in
  tension with Architecture A's "minimal adapter" goal (doc 03 §3.1).
- Rust-first priority weakened: UI definition lives in C++, not Rust.
- VQ ceiling is good (matches the game's native look) but the rebuild's stated aim is
  to *reconsider* the existing UI, not clone it; UMG styling discipline is the same
  work either way.

**Verdict:** strongest on asset reuse + WARP safety + input/DPI; fails §10 pixel
mandate and enlarges the adapter. Fallback candidate contingent on a doc 09 ruling.

### 3.2 egui (immediate mode, `egui_wgpu` / vello_cpu text stack)

**Mechanism.** Rust-owned immediate-mode UI. Offscreen render via `egui_wgpu` into a
wgpu texture → CPU readback → blit into a `UTextureRenderTarget2D` → UMG image widget
displays it. Offline snapshots via `egui_kittest`. No engine windowing involved.

**Evidence.**
- Maturity/maintenance: 0.38.1 published 2026-12-15, repo pushed 2026-12-18, 33.0k
  stars, 38.4M downloads [C17][C18]. License MIT OR Apache-2.0 [C17].
- Text: epaint replaced `ab_glyph` with Skrifa + vello_cpu in 0.34 (PR #7694, merged
  2025-12-06); 0.38 changelog lists CJK fixes (#8849 fullwidth forms/CJK punctuation,
  #8804 CJK glyph clipping, #8688 missing Chinese characters from system fonts on
  Windows) [C6]. Shaping is harfrust-based with CJK-aware line breaking
  (`text_layout.rs`) [C25]. Strong typography story for a UI that may need CJK.
- WARP: `egui_wgpu` explicitly handles software adapters — it logs "Software rasterizer
  detected - loss of performance expected" when `DeviceType::Cpu` [C2]; wgpu treats WARP
  as just another adapter, including on headless CI boxes (wgpu issue #2010, maintainer
  comment) [C1]. Real-world proof: an eframe app ran `egui_wgpu` on D3D12-over-WARP on
  a GPU-less Windows Server (issue #476), with CPU cost scaling with pixel count
  (≈7 cores at 1800×1000 idle in that app — app-specific, not a benchmark) [C3]. Note:
  the *glow* (OpenGL) backend fails on GPU-less Windows (system OpenGL is 1.1; glow
  requires 2.0+ [C3]) — use the wgpu backend, never glow, on this CI.
- Offline: `egui_kittest` 0.38.1 exists for headless snapshot testing [C17]. **Risk:**
  open issue #8918 — concurrent kittest rendering on Windows WARP intermittently crashes
  with access violation (created 2026-11-21) [C4]. Single-threaded kittest on this
  runner: **UNVERIFIED**. There is no merged pure-CPU epaint rasterizer yet (issue
  #1129 open since 2022, last updated 2026-12-08 [C5]), so offline pixels go through
  wgpu-on-WARP — same stack as production, which is consistent but carries #8918 risk.

**Weaknesses.**
- In-game display path (offscreen wgpu render → pixel upload → UMG widget) is custom
  integration work; per-frame CPU blit cost at target resolutions under WARP is
  **UNVERIFIED** (prototype P1 measures it).
- Input forwarding (UE mouse/keyboard/controller → egui) is custom; UE4SS keydown
  events exist (doc 03 §6.13 [C23]); mouse/controller into a blitted UI is
  **UNVERIFIED**.
- Immediate-mode styling for "professional visual quality" is manual work (the directive
  forbids assuming IM is visually inferior — and it need not be — but it is effort).
- No engine-side accessibility bridge verified for egui in this stack (**UNVERIFIED**;
  `accesskit` 0.25.2 exists [C17] but egui integration status not checked here).

### 3.3 Slint (software renderer backend)

**Mechanism.** Declarative `.slint` UI compiled by `slint-build`; rendered with the
**software renderer** (pure CPU, no GPU) into an offscreen buffer; same blit harness as
§3.2 for in-game display. Headless/offline via `SLINT_BACKEND=headless` and the testing
backend.

**Evidence.**
- Maturity/maintenance: 1.19.1 published 2026-11-24, repo pushed 2026-12-23, 25.1k
  stars, 3.56M downloads [C17][C18].
- Software renderer: "Runs anywhere, highly portable, and lightweight… Software
  rendering, no GPU acceleration… Public Rust and C++ API" [C7]. Pure CPU → immune to
  WARP/hardware-D3D failures by construction; identical code path offline and in CI.
- Headless/offline: `SLINT_BACKEND=headless` runs a windowless software-rasterized
  backend; automatic fallback to headless when the graphical backend fails (no display)
  [C8]. Screenshot-comparison test infrastructure exists (`test-driver-screenshots`,
  `SLINT_CREATE_SCREENSHOTS=1`) [C9]. Slint's own Windows CI exercises FemtoVG screenshot
  tests on WARP with per-case `SKIP_WARP` skips [C9] — evidence WARP-on-FemtoVG has
  known gaps, another reason to prefer the software renderer here.
- Accessibility: first-class `accessible-role`/`accessible-label`/action callbacks
  documented [C24] — the strongest a11y story of the Rust options.
- Custom backend support: "You can configure Slint without any built-in backends, and
  instead develop your own backend by implementing Slint's platform abstraction and
  window adapter interfaces" [C7] — relevant for offscreen rendering inside UE without
  a window.

**Weaknesses.**
- **Software renderer limitations [C7]:** no rotations/scaling, no `inner-shadow-*`,
  no text stroking/outlining in bitmap fonts, and **"Text rendering currently limited
  to western scripts."** If the rebuild UI needs CJK glyphs (the game's fonts include
  SourceHanSerifSC [C21]), the software renderer is at risk — whether CJK is actually
  required is an open question (§11).
- **Licensing (§8):** GPL-3.0-only OR royalty-free license OR commercial [C17]. The
  royalty-free route requires attribution (an `AboutSlint` widget reachable from top
  level, or a badge on the download page) and excludes embedded systems [C10b]; GPLv3
  imposes source-disclosure obligations on a distributed mod DLL. Either is workable
  but it is a real project decision, unlike egui/Iced's MIT.
- Testing backend is an **internal crate**: "does not follow the semver convention… can
  only be used with `version = "=x.y.z"`" [C8] — pinning friction for the offline
  pipeline.
- Offscreen-into-custom-buffer API for the blit harness: **UNVERIFIED** (prototype P2
  confirms the exact call shape; custom-backend route documented [C7]).

### 3.4 Iced (retained mode, wgpu + vello_cpu)

**Mechanism.** Rust-owned retained-mode UI; `iced_wgpu` (GPU/wgpu) or `vello_cpu`
(pure-CPU software renderer, merged from tiny-skia in PR #3306, 2026-11-19 [C11]);
headless mode for `iced_wgpu` (PR #2857, merged 2025-03-28 [C14]); `iced_test`
`Simulator`/`Snapshot`/`screenshot` for offline assertions [C14].

**Evidence.**
- License MIT [C17]; text via cosmic-text (HarfRust shaping, swash rasterization,
  fontdb fallback, bidi [C16]) — strong typography story, CJK-capable in principle
  (**UNVERIFIED** for Iced's exact pipeline).
- Headless screenshot support exists in both renderers [C14][C11].

**Weaknesses.**
- **Release cadence:** latest release 0.14.0 published 2025-12-07 — over a year old at
  evaluation time; 0.13.x was 2024-09 [C15]. Repo is active (pushed 2026-12-23 [C18])
  but the software-renderer migration is *in flight*: issue #3554 (2026-11-20) reports
  14 bugs/parity/performance issues moving off tiny-skia to vello_cpu, including backend
  name confusion and headless-screenshot context rebuilds [C12].
- **WARP behavior unsettled:** PR #3365 (open) proposes *rejecting* software wgpu
  adapters to allow renderer fallback [C13] — i.e., current selection behavior on a
  WARP-only machine is not settled upstream. Which backend Iced picks on this runner:
  **UNVERIFIED**.
- Same in-game display/input unknowns as §3.2/§3.3 (shared blit harness).

**Verdict:** credible third track; not a prototype candidate today because its
software-renderer story is mid-migration with open bug reports and slow release
cadence. Re-evaluate if 0.15 lands with vello_cpu stabilized.

### 3.5 Custom Rust UI system (established layout/text libraries)

**Mechanism.** Build the widget set ourselves on: `cosmic-text` 0.19.0 (HarfRust
shaping, swash rasterization, fontdb fallback, bidi, MSRV 1.89 [C16]); `taffy` 0.17.0
(flexbox/grid layout, MIT, 28.1M downloads [C17]); glyph rasterization via `fontdue`
0.9.5 or `ab_glyph` 0.2.33 (**not** `rusttype` 0.9.3 — last updated 2022-11-02 [C17]);
software rasterization via `tiny-skia` 0.12.0 (BSD-3 [C17]) or vello_cpu; PNG output via
`image` 0.25.10 [C17]. Pure CPU → WARP-immune; offline screenshots trivial (render to
buffer → PNG); §10 fit is perfect by construction.

**Weaknesses (decisive for now).**
- Largest effort by far: widgets, focus, input routing, animation, accessibility all
  handwritten. Accessibility would need manual `accesskit` wiring (0.25.2 exists [C17],
  integration work unverified).
- Game-asset reuse is the hardest problem of any option (§6): runtime pixel/glyph
  extraction from loaded UE objects is UNVERIFIED deep C++ adapter work.
- Only justified if both P1 and P2 fail VQ or integration — i.e., it is the last
  resort, not a starting point.

### 3.6 Hybrid: native-resource + custom-rendering architecture

**Mechanism.** Engine renders asset-heavy content (gemstone presentation already goes
through SceneCapture2D → render target, doc 03 §6.14 / doc 02 `RT_ShowItem` [C21][C23]);
a Rust renderer draws dynamic UI around/over it, composited via the same blit harness.

**Analysis.** This is not a separate framework choice — it is the *integration shape*
for §3.2/§3.3/§3.5: gem preview stays engine-side (proven capture path), UI chrome is
Rust-owned. The open question is whether game fonts/textures can be consumed inside the
Rust renderer at all (§6): if not, the hybrid degrades to "bundled/open-license assets +
engine-captured gem preview," which is still viable but loses T1 reuse for UI chrome.

### 3.7 Other candidates surveyed (primary-source status)

| Candidate | Status (verified 2026-12-24) | Verdict |
|---|---|---|
| UE4SS built-in ImGui GUI tab | Proven in this exact stack (`add_gui_tab`, `get_current_imgui_context`, `UE4SS_ENABLE_IMGUI`; doc 03 §2.4/§6.14 [C19][C23]) | Zero-dependency fallback; visual ceiling and §10 offline story weak; adapter-neutral. Keep as emergency path only. |
| floem | crates.io 0.2.0, last updated 2024-11-14 [C17] | Stale; not evaluated further. |
| makepad | crates.io 0.1.0, last updated 2019-12-09 [C17] | Dead on crates.io; repo exists but crate abandoned. Excluded. |
| imgui-rs | crates.io 1.47.0, last updated 2016-01-06 [C17] | Abandoned binding. Excluded. |
| accesskit | 0.25.2, 2026-10-25 [C17] | Relevant only as an a11y bridge for custom UI (§3.5); egui/Iced integration status not checked here. |

---

## 4. Evaluation matrix (§7 considerations)

Cells are terse verdicts; citation keys in §12. "—" = not applicable/observed.

| §7 consideration | UMG via adapter | egui | Slint (software) | Iced | Custom Rust UI | Hybrid |
|---|---|---|---|---|---|---|
| DirectX 11 support | yes (engine; CI uses `-d3d11` [C20]) | via wgpu D3D11 backend | n/a (CPU renderer [C7]) | via wgpu / vello_cpu | n/a if CPU raster | engine-side capture |
| DirectX 12 support | yes (engine) | via wgpu D3D12 (WARP = software adapter [C1][C3]) | n/a | via wgpu / vello_cpu | n/a | engine-side |
| **WARP compatibility (critical)** | **proven in this CI** [C20] | works, warns + slow [C2][C3]; kittest crash risk #8918 [C4] | **immune (pure CPU)** [C7]; FemtoVG-on-WARP has CI skips [C9] | unsettled (#3365 open [C13]); vello_cpu pure CPU [C11] | immune if CPU raster | immune (CPU UI + engine capture) |
| Game texture/font/widget reuse | **native T1/T2** [C21] | UNVERIFIED runtime readback (§6); fallback bundled fonts | same UNVERIFIED | same UNVERIFIED | same UNVERIFIED (hardest) | gem mesh via engine capture; UI assets UNVERIFIED |
| Animation & transitions | native (UMG/Slate) | egui animations (manual styling) | states/transitions built-in | limited (verify per version) | DIY | engine-side for captured content |
| Custom drawing | UMG/Slate custom widgets | yes (immediate-mode drawing API) | yes (`.slint` + custom components) | yes | yes (full control) | yes |
| GPU texture interop (render INTO engine RT) | n/a (is the engine) | CPU blit into `UTextureRenderTarget2D` (UpdateTextureRegions precedent [C21]); direct GPU share UNVERIFIED | same CPU-blit path (API shape UNVERIFIED) | same CPU-blit path | same CPU-blit path | same |
| Text shaping / typography | engine fonts (game fonts reusable) | harfrust/skrifa + vello_cpu; recent CJK fixes [C6][C25] | **software renderer: western scripts only [C7]** | cosmic-text (harfrust/swash [C16]) | cosmic-text directly [C16] | engine fonts for captured content |
| Input routing (mouse/kb/controller, focus vs gameplay) | **native** | forwarding layer custom; keydown exists [C23]; mouse/controller UNVERIFIED | same | same | same (DIY) | same |
| DPI scaling | native (UMG DPI curves) | pixels_per_point (manual mapping to UE DPI) | scale factor property | scale factor | DIY | engine-side |
| Resolution independence | native | yes (logical points) | yes | yes | DIY | yes |
| Accessibility | partial (engine-level) | no verified bridge (UNVERIFIED; accesskit exists [C17]) | **first-class `accessible-*` [C24]** | none built-in found (UNVERIFIED) | manual accesskit wiring | engine-side for captured content |
| Offline simulation (§10 same-UI, headless screenshots) | **fails pixel mandate** [C22] | kittest via wgpu-on-WARP; #8918 risk [C4][C5] | **headless software raster + screenshot tests [C8][C9]**; internal-crate pinning friction | iced_test + headless [C14]; vello_cpu bugs #3554 [C12] | **trivial by construction** (buffer → PNG) | UI part per chosen framework |
| Licensing / distribution | n/a (engine) | MIT OR Apache-2.0 [C17] | GPL-3.0 OR royalty-free (attribution req.) OR commercial [C10a][C10b][C17] | MIT [C17] | permissive (cosmic-text/taffy/tiny-skia/fontdue all permissive [C16][C17]) | per framework |
| Development effort | moderate (C++ adapter growth) | moderate (blit + input harness) | moderate (blit + licensing decision) | moderate | **high** | high+ |
| Long-term maintenance (verified 2026-12-24) | engine-bounded | 0.38.1, pushed 2026-12-18, 33k★ [C17][C18] | 1.19.1, pushed 2026-12-23, 25.1k★ [C17][C18] | 0.14.0 (2025-12-07), pushed 2026-12-23, 32.4k★; slow releases [C15][C18] | library-level: cosmic-text 0.19 (2026-04), taffy 0.17 (2026-12), fontdue 0.9.5 (2026-10); rusttype stale (2022) [C17] | — |

---

## 5. WARP compatibility (critical section)

The runner has no GPU; the game launches `-d3d11 -AllowSoftwareRendering` and CI asserts
`d3d10warp.dll` loaded [C20]. Consequences per option:

- **UE/UMG:** proven under WARP in this repo — every native run to date rendered under
  WARP [C20]. Zero risk.
- **wgpu-based options (egui `egui_wgpu`, Iced `iced_wgpu`):** wgpu enumerates WARP as a
  normal adapter; on a headless/GPU-less box "WARP will just be the only adapter you
  get" (wgpu maintainer, issue #2010 [C1]). `egui_wgpu` explicitly supports it and logs
  `"Software rasterizer detected - loss of performance expected"` for `DeviceType::Cpu`
  [C2]. Real-world precedent: an eframe application ran `egui_wgpu` on D3D12-over-WARP
  on Windows Server with no GPU (issue #476), at heavy CPU cost proportional to pixel
  count [C3]. Two cautions: (a) the **glow/OpenGL backend fails** on GPU-less Windows
  (system OpenGL 1.1 < required 2.0 [C3]) — never use glow here; (b) **egui_kittest
  concurrent rendering on Windows WARP has an open access-violation crash report**
  (#8918, 2026-11-21 [C4]) — single-threaded use on this runner is UNVERIFIED and is a
  P1 measurement. Iced's software-adapter selection is unsettled upstream (PR #3365
  open [C13]).
- **Pure-CPU renderers (Slint software renderer, Iced vello_cpu, custom tiny-skia/
  vellos):** never touch D3D; WARP-immune by construction [C7][C11]. Slint additionally
  auto-falls back to its headless backend when no display exists [C8]. Note Slint's own
  CI skips some FemtoVG screenshot cases on WARP (`SKIP_WARP` [C9]) — another reason the
  software renderer, not FemtoVG, is the Slint option here.
- **In-game blit path:** CPU pixel upload via `UpdateTextureRegions`/`UpdateTexture2D`
  into a `UTextureRenderTarget2D` is engine-side and WARP-safe; doc 02 records
  pixel-level writes via `UpdateTexture2D` as a working primitive on this build [C21].
  Direct GPU texture sharing between wgpu and UE RHI: **UNVERIFIED**, out of prototype
  scope (CPU blit is the honest first path).

**Frame-cost reality check (no invented benchmarks):** the only measured WARP UI costs
found are app-specific (issue #476's table: ≈0.29–7.17 CPU cores depending on window
size for that application [C3]). They prove WARP UI rendering is *expensive and
pixel-proportional*, which is why P1 must measure blit+render cost at 1280×720 and
1920×1080 on the actual runner before any commitment.

---

## 6. Game-asset reuse analysis (cross-reference doc 02 [C21])

Doc 02's reuse hierarchy: T1 direct reference (resolve game asset by path, use as-is —
default for textures/meshes/materials/fonts), T2 component reuse (instantiate game
widget blueprints), T3 repurposing, T4 original creation. Extraction/redistribution of
pak contents is forbidden at every tier (§5 of the directive; doc 02 §6).

| Option | Textures/icons | Fonts | Widget blueprints | Gem meshes |
|---|---|---|---|---|
| UMG via adapter | T1 native | T1 native (SourceHanSerifSC etc. resolve today, L2 [C21]) | T2 native (`WBP_GCMCWindow` family) | engine SceneCapture path (proven) |
| egui / Slint / Iced / custom | **runtime pixel readback from loaded `UTexture2D`: UNVERIFIED** (deep C++ adapter work; no pak extraction needed since objects are loaded, but feasibility unproven) | **glyph access from cooked `UFont`: UNVERIFIED**; fallback = bundle open-license equivalents (the observed families correspond to publicly available typefaces — verify exact license/version before bundling) or T4 recreation | not consumable outside UMG | engine SceneCapture path regardless of UI framework |
| Hybrid | per chosen renderer | per chosen renderer | n/a | engine capture composited |

Key point: **T1/T2 reuse is the single strongest argument for native UMG**, and it is
exactly what Rust-owned renderers cannot currently prove. If prototypes show the blit
path viable but asset reuse impossible, the honest outcome is a hybrid: UMG chrome for
asset-heavy surfaces + Rust-rendered dynamic regions, or bundled-font T4 styling — a
doc 09 decision, not a framework decision.

---

## 7. Offline-simulation / screenshot capability (§10 [C22])

§10 requires the SAME UI implementation offline, emitting screenshots and pixel
assertions (non-empty regions; regression #9 in doc 07 §6). Per option:

- **UMG / UE4SS ImGui tab:** cannot render without the engine → pixel-level §10
  unsatisfiable. Offline verification would be state-only. **Decisive weakness** unless
  doc 09 relaxes §10.
- **egui:** `egui_kittest` headless snapshots [C17]; renders via wgpu-on-WARP (no merged
  CPU rasterizer, #1129 open [C5]) → subject to #8918 crash risk [C4]. P1 measures
  single-threaded kittest stability on the runner.
- **Slint:** `SLINT_BACKEND=headless` software-rasterized backend with automatic
  fallback when no display exists [C8]; screenshot-comparison test infrastructure
  exists [C9]; testing backend is internal and non-semver (`=x.y.z` pinning) [C8].
  Cleanest §10 story among frameworks, with the western-scripts text caveat [C7].
- **Iced:** `iced_test` `Simulator`/`Snapshot::matches_image` + headless mode [C14];
  vello_cpu headless screenshots exist but #3554 item 14 reports per-call context
  rebuilds [C12]. Workable, young.
- **Custom:** render to RGBA buffer → PNG via `image` [C17]; trivially satisfies §10 —
  the option's only decisive advantage.

---

## 8. Licensing and distribution

- **egui / eframe / egui-wgpu / egui_kittest / egui_extras:** MIT OR Apache-2.0 [C17].
  No obligations beyond notice. Clean for a distributed mod DLL.
- **Iced / iced_wgpu / iced_test:** MIT [C17]. Clean.
- **Slint:** triple-licensed — GPL-3.0-only, Royalty-free License 2.0, or commercial
  [C17][C10a]. The royalty-free license requires attribution (an `AboutSlint` widget
  reachable from top-level UI, or a badge on the download page) and excludes embedded
  systems; the free tier covers proprietary desktop apps with a device allowance, paid
  tiers from €720/dev/year [C10a][C10b]. For a freely distributed game mod: either
  accept in-UI attribution (awkward inside a game UI) or GPLv3 source obligations on the
  mod. **A project decision, not a technical blocker** — but it must be made before
  committing to Slint.
- **Custom stack:** cosmic-text (MIT OR Apache-2.0), taffy (MIT), tiny-skia (BSD-3),
  fontdue (MIT OR Apache-2.0 OR Zlib), ab_glyph (Apache-2.0), image (MIT OR Apache-2.0)
  [C16][C17] — all permissive. Bundled fonts must carry their own licenses (verify any
  bundled typeface; do not extract game pak font data [C21]).
- **Distribution shape:** unchanged by framework choice — one `main.dll` + `mods.txt`
  (doc 03 §6.15); Rust staticlib folds the framework in. No Epic launcher integration,
  no source distribution requirement except under Slint/GPLv3.

---

## 9. Prototype plan (top 2 candidates)

Both prototypes share one harness; build it once. Runner access is blocked until the
Phase 1G run completes (`00-status.md` Blockers) — schedule accordingly.

### Shared harness (built once, ~1 day)

C++ adapter slice: create a `UTextureRenderTarget2D` owned by the mod (never bind the
game's shared `RT_ShowItem` — doc 02 invariant [C21]); expose a pixel-upload function
(`UpdateTextureRegions`/`UpdateTexture2D` — working primitive on this build [C21]);
display it via a minimal UMG image widget in a mod-owned window; forward UE4SS keydown
events (doc 03 §6.13 [C23]) and attempt mouse-position/click forwarding into the UI
region. Success criterion: a colored quad rendered by the framework appears in-game
under WARP at 1280×720 and the blit cost per frame is recorded.

### P1 — egui thin slice (~1–2 dev-days + 1–2 runner windows)

**Build:** egui panel (catalogue-style list + detail pane) rendered offscreen via
`egui_wgpu` (wgpu backend, D3D12-on-WARP accepted) → CPU readback → shared harness;
`egui_kittest` snapshot of the same panel offline.

**Measure:**
1. Frame cost (render + readback + blit) at 1280×720 and 1920×1080 under WARP on the
   runner — compare against the 15 fps cap context from doc 00 defect notes.
2. `egui_kittest` stability: run the snapshot suite single-threaded N=50 on the runner;
   record any access violations (issue #8918 risk [C4]).
3. Input forwarding: keydown + mouse click reaches the egui panel (hit test changes
   state visibly in a screenshot).
4. Text: render a CJK sample string with a bundled font; record glyph fidelity
   (epaint CJK fixes are recent [C6] — verify, do not assume).
5. VQ proxy: styled panel screenshot for doc 05 (§8 needs these first).

**Falsifiable outcome:** if (1) exceeds the frame budget or (2) crashes, egui is out
unless a CPU rasterizer lands upstream (#1129 [C5]) — record and stop (PoC evidence
culture, doc 03 §7).

### P2 — Slint software-renderer slice (~1–2 dev-days + 1–2 runner windows)

**Build:** equivalent panel in `.slint` (software renderer feature); offscreen render
into a pixel buffer (custom-backend or headless route — confirm exact API first, §3.3);
shared harness; `SLINT_BACKEND=headless` screenshot offline via the testing backend
(pinned `=x.y.z` [C8]).

**Measure:**
1. Same frame-cost measurements at both resolutions.
2. Headless screenshot pipeline end-to-end on the runner (no display required).
3. Text fidelity: western script baseline, then a CJK sample against the documented
   "western scripts" limitation [C7] — if CJK is required (§11 Q5) and fails, Slint
   software renderer is out; FemtoVG-on-WARP is the only alternative and carries its own
   CI-skip history [C9].
4. Licensing attribution placement feasibility (where an `AboutSlint` widget would live
   inside a game UI) — decision input for §8.
5. Build integration: `slint-build` in the cargo build within the proven MSVC/CMake
   chain (doc 03 §2.2 toolchain).

**Falsifiable outcome:** same rule — first failure recorded, stop.

**Decision gate:** P1 vs P2 compared on (frame cost, offline stability, text fidelity,
input forwarding, licensing acceptability). If both fail the shared harness, escalate to
doc 09 with the UMG-fallback recommendation (§3.1) and the §10-relaxation question.

---

## 10. Why not commit now (evidence discipline)

- The in-game display path (offscreen render → blit → UMG widget) is **UNVERIFIED for
  every Rust option**; it is the shared critical unknown and no framework's docs answer
  it. Prototyping before committing is the only honest order.
- WARP frame costs are unmeasured on this runner; the only measured numbers found are
  third-party and app-specific [C3].
- §10's pixel mandate excludes UMG as written [C22], but doc 09 owns that ruling — this
  document must not pre-empt it.
- Asset-reuse feasibility for Rust-owned UIs (§6) is UNVERIFIED; it may force a hybrid
  outcome regardless of which framework wins.

---

## 11. Open questions for doc 09

| # | Question | Resolving evidence |
|---|---|---|
| 1 | Does §10's same-UI-offline mandate bind at pixel level? If yes, native UMG/ImGui are excluded as sole UI; if no, they re-enter. | Doc 09 ruling (directive §10 vs §7 trade-off). |
| 2 | Does the rebuild UI require CJK glyphs? Decides Slint software-renderer viability [C7] and weights egui's CJK stack [C6]. | Product decision + P1/P2 text-fidelity measurements. |
| 3 | Can game fonts/textures be consumed by a Rust renderer at runtime (readback from loaded UE objects, no pak extraction)? | Spike: C++ adapter reading mip data from a resolved `UTexture2D` / glyph data from a cooked `UFont`; currently UNVERIFIED (§6). |
| 4 | Input routing: how do mouse/controller events reach a blitted Rust UI, and who owns focus vs gameplay input? | P1/P2 forwarding results; doc 03 §6.13 left gamepad/viewport input UNVERIFIED [C23]. |
| 5 | Slint licensing choice: GPLv3 source obligations vs royalty-free attribution vs commercial — acceptable for this mod? | Project/legal decision (§8); needed before any Slint commitment. |
| 6 | Is the CPU-blit frame budget acceptable at 2560×1440 / 3840×2160 under WARP, or must the UI render at reduced resolution and upscale? | P1/P2 measurements extended to high-res targets. |
| 7 | Gemstone presentation ownership: SceneCapture2D RT composited into the UI surface regardless of framework — confirm mod-owned RT invariant (doc 02) and interaction with doc 08. | Doc 08 (gemstone rendering) + harness results. |
| 8 | egui_kittest single-threaded stability on this runner (#8918 risk). | P1 measurement (2). |

---

## 12. What was skipped / not checked (ponytail note)

- Did **not** run any builds, game processes, or framework prototypes; all runtime
  claims rest on cited primary sources and recorded in-repo evidence, not re-execution.
- Did **not** verify Iced's exact backend selection on a WARP-only machine (marked
  UNVERIFIED; PR #3365 is open upstream [C13]).
- Did **not** check egui/accesskit or Iced accessibility integrations beyond noting
  `accesskit` exists [C17].
- Did **not** verify Slint's offscreen-into-custom-buffer API shape (P2 confirms it);
  the software renderer's public API and headless fallback are documented [C7][C8].
- Did **not** investigate runtime font/texture readback feasibility beyond marking it
  UNVERIFIED (§6, Q3).
- Crate metadata fetched 2026-12-24 via crates.io/GitHub APIs [C17][C18]; versions move —
  re-verify at prototype time.

## 13. Sources

In-repo (read on checked-out branches / scratch trees, per doc 03 §2):
- `docs/rebuild/00-status.md`, `02-game-resource-inventory.md`,
  `03-rust-interop-feasibility.md`, `07-offline-simulation.md`
- `.github/workflows/homelab-native-smoke.yml` (`-d3d11 -AllowSoftwareRendering`,
  warp-module assertion), `homelab-runner-preflight.yml` (WARP runtime check) [C20]
- doc 03 §2.4/§6.13/§6.14 (UE4SS ImGui GUI surface, input API, graphics integration)

External (primary), fetched/cited 2026-12-24:
- [C1] wgpu issue #2010 "How is WARP activated?" (maintainer: WARP is just another
  adapter, incl. headless CI) — https://github.com/gfx-rs/wgpu/issues/2010
- [C2] egui-wgpu source: "Software rasterizer detected" warning for `DeviceType::Cpu` —
  https://docs.rs/egui-wgpu/latest/src/egui_wgpu/lib.rs.html
- [C3] misterdownloadmanager issue #476 (eframe/egui_wgpu on D3D12-over-WARP without
  GPU; glow fails on OpenGL 1.1; CPU-cost table) —
  https://github.com/anefzaoui/misterdownloadmanager/issues/476
- [C4] egui issue #8918 (concurrent egui_kittest rendering on Windows WARP crashes,
  open, 2026-11-21) — https://github.com/emilk/egui/issues/8918
- [C5] egui issue #1129 "epaint software renderer" (open since 2022, updated
  2026-12-08) — https://github.com/emilk/egui/issues/1129
- [C6] epaint CHANGELOG 0.34.0/0.38.0 (Skrifa+vello_cpu replacement PR #7694; CJK fixes
  #8849/#8804/#8688); epaint Cargo.toml (vello_cpu/skrifa deps) —
  https://github.com/emilk/egui/blob/main/crates/epaint/CHANGELOG.md
- [C7] Slint "Backends & Renderers" docs (software renderer: portable, no GPU, western
  scripts text limit, custom-backend support) —
  https://docs.slint.dev/latest/docs/slint/guide/backends-and-renderers/backends_and_renderers/
- [C8] Slint testing backend README (headless, `SLINT_BACKEND`, internal/non-semver,
  screenshot tooling) —
  https://github.com/slint-ui/slint/blob/master/internal/backends/testing/README.md
- [C9] Slint custom-renderer dev docs (screenshot tests, `SKIP_WARP` on Windows CI WARP)
  — https://github.com/slint-ui/slint/blob/master/docs/development/custom-renderer.md
- [C10a] Slint pricing/licensing tiers — https://slint.dev/pricing
- [C10b] Slint Royalty-free License 2.0 (attribution condition, embedded exclusion) —
  https://slint.dev/legal/royalty-free/2.0/
- [C11] Iced PR #3306 "Goodbye tiny-skia, Hello vello_cpu" (merged 2026-11-19) —
  https://github.com/iced-rs/iced/pull/3306
- [C12] Iced issue #3554 (14 vello_cpu bugs/parity issues, open 2026-11-20) —
  https://github.com/iced-rs/iced/issues/3554
- [C13] Iced PR #3365 "Reject software wgpu adapters to allow renderer fallback" (open)
  — https://github.com/iced-rs/iced/pull/3365
- [C14] Iced PR #2857 headless mode (merged 2025-03-28); iced_test docs (Simulator,
  Snapshot, screenshot) — https://github.com/iced-rs/iced/pull/2857 ,
  https://docs.rs/iced_test/latest/
- [C15] Iced releases (0.14.0 2025-12-07; 0.13.x 2024-09) via GitHub API
- [C16] cosmic-text (pop-os): 0.19.0, HarfRust shaping, swash rasterization, fontdb
  fallback, bidi, MSRV 1.89 — https://crates.io/crates/cosmic-text ,
  https://github.com/pop-os/cosmic-text
- [C17] crates.io metadata (versions, updated_at, downloads, licenses), fetched
  2026-12-24: egui/eframe/egui-wgpu/egui_kittest/egui_extras 0.38.1 (MIT OR Apache-2.0);
  slint/slint-build 1.19.1 (GPL-3.0-only OR Royalty-free-2.0 OR Software-3.0);
  iced/iced_wgpu/iced_test 0.14.0 (MIT); tiny-skia 0.12.0 (BSD-3); cosmic-text 0.19.0;
  ab_glyph 0.2.33; fontdue 0.9.5; rusttype 0.9.3 (2022-11-02); taffy 0.17.0 (MIT);
  wgpu 31.0.1; softbuffer 0.4.8; image 0.25.10; accesskit 0.25.2; floem 0.2.0
  (2024-11-14); makepad 0.1.0 (2019-12-09); imgui-rs 1.47.0 (2016-01-06)
- [C18] GitHub repo activity (pushed_at/stars), fetched 2026-12-24: emilk/egui
  (2026-12-18, 33.0k★); slint-ui/slint (2026-12-23, 25.1k★); iced-rs/iced (2026-12-23,
  32.4k★); gfx-rs/wgpu (2026-12-23, 18.9k★)
- [C19] UE4SS ImGui GUI surface — in-repo evidence via doc 03 §2.4
  (`UE4SSProgram.hpp:266-268`) and v4.0.0 release notes (`UE4SS_ENABLE_IMGUI`)
- [C20] CI WARP facts — `.github/workflows/homelab-native-smoke.yml`,
  `homelab-runner-preflight.yml` (this repo)
- [C21] `docs/rebuild/02-game-resource-inventory.md` (reuse tiers T1–T4, font families,
  `UpdateTexture2D` pixel-write precedent §7, RT_ShowItem invariant)
- [C22] `docs/rebuild/07-offline-simulation.md` §5 (same-UI-offline mandate)
- [C23] `docs/rebuild/03-rust-interop-feasibility.md` §6.13 (input API; gamepad
  UNVERIFIED), §6.14 (graphics integration, SceneCapture path)
- [C24] Slint accessibility reference (`accessible-role` etc.) —
  https://docs.slint.dev/latest/docs/slint/reference/common/
- [C25] egui epaint text layout source (harfrust-based shaping, CJK line-breaking) —
  https://github.com/emilk/egui/blob/master/crates/epaint/src/text/text_layout.rs

Cross-references: `docs/rebuild/00-status.md` (status row for this doc),
`03-rust-interop-feasibility.md` (Architecture A boundary),
`02-game-resource-inventory.md` (reuse tiers), `07-offline-simulation.md` (§10 mandate).