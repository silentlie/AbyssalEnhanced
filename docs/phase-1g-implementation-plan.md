# Phase 1G Implementation Plan

## Current State
- PoC at commit `84d5194` on branch `phase-1e/cpp-poc`
- Phase 1F completed: PASS-ZERO-ORPHAN in Map_Menu
- Corrections posted to PR #51 and issue #47 about hypotheses vs confirmed causes

## Phase 1G Objectives (from directive)
1. Correct Phase 1F conclusions (DONE - corrections posted)
2. Reuse existing workshop navigation from run-native.ps1:457-460
3. Implement controlled experiment matrix (A-E)
4. Ensure production equivalence
5. Implement controlled reference retention
6. Lifecycle measurement protocol
7. Distinguish destruction from GC
8. Root-cause interpretation
9. Runtime and CI efficiency
10. Smallest evidence-supported fix
11. Acceptance criteria
12. Deliverables
13. Execution constraints

## Implementation Strategy

### Phase 1G.1: World-Transition Gate
**Goal**: Get into Map_Game (workshop) instead of staying in Map_Menu

**Approach**:
- Primary: Add `-ExecCmds="open /Game/AGCMC/Maps/Map_Game"` to launch args
- Fallback: Extract click mechanism from run-native.ps1 (Bounds/ALEWin/Click)
- Gate: MOD refuses to run unless WORLD_IDENTITY confirms Map_Game

**Files to modify**:
- `.github/workflows/homelab-poc-runtime.yml` (launch args)
- `native/cpp-poc/src/dllmain.cpp` (world identity verification)

### Phase 1G.2: Experiment Matrix Infrastructure
**Goal**: Implement cells A-E with different destruction paths and reference policies

**Matrix**:
| Cell | Destroy Surface | World | References |
|------|----------------|-------|------------|
| A | Native C++ | Map_Game | Released |
| B | Lua proxy | Map_Game | Released |
| C | Native C++ | Map_Game | Retained |
| D | Lua proxy | Map_Game | Retained |
| E | Production ale_preview_host.lua | Map_Game | As-production |

**Implementation**:
- Extend PoCState with experiment profile enum
- Add per-cell spawn/destroy/verify logic
- Add reference retention tracking (raw pointers for C, Lua table for D)
- Add per-cell measurement windows (reuse Phase 1F extended windows)

**Files to modify**:
- `native/cpp-poc/src/dllmain.cpp` (experiment matrix driver)
- `native/cpp-poc/src/accounting.h` (extend with retention tracking if needed)

### Phase 1G.3: Cell E - Production Release Path
**Goal**: Exercise actual production ale_preview_host.lua release path

**Approach**:
- Investigate whether production claim/render/release can be driven without UI/catalogue state
- If blocked, degrade honestly (record gap, defer cell E)
- Measure actual accumulation behavior under Phase 1G protocol

**Files to investigate**:
- `AbyssalEnhanced/Scripts/ale_preview_host.lua` (production release path)
- Potentially create diagnostic entry point for cell E

### Phase 1G.4: Adjudication Script
**Goal**: Offline analysis of experiment results

**Implementation**:
- Create `scripts/adjudicate-phase-1g.py`
- Read per-cell verdicts from evidence artifacts
- Apply classification table from issue #47
- Output root-cause classification + evidence citations

**Files to create**:
- `scripts/adjudicate-phase-1g.py`

### Phase 1G.5: CI Integration
**Goal**: Update workflow for completion+honesty gate (not all-PASS)

**Changes**:
- Phase 1G is DIAGNOSTIC - cells may legitimately FAIL-ORPHANS
- Job gate = completion + honesty (all 5 cells verdict'd, world confirmed or INCONCLUSIVE recorded)
- Do NOT gate on all-PASS (that's for acceptance runs only)
- Step summary prints matrix + adjudication

**Files to modify**:
- `.github/workflows/homelab-poc-runtime.yml`

## Delivery Sequence (smallest first, each independently falsifiable)

1. **World-transition gate** - Stop here if neither reaches Map_Game
2. **Cells A/B (released)** - Establishes native-vs-Lua destroy baseline in Map_Game
3. **Cells C/D (retained)** - Adjudicates reference-retention hypothesis
4. **Cell E (production path)** - Adjudicates production-specific defect
5. **Adjudication script + CI verdict handling**

Stop at the first gate that fails and report.

## Risks / Open Questions

1. ExecCmds map-open UNVERIFIED without progression
2. Click fallback proven but needs window-handle extraction into PoC workflow
3. UE4SS proxy rooting UNVERIFIED from source
4. Native strong-reference simulation unavailable (no AddReferencedObject in UEPseudo)
5. Cell E entry points may require UI/catalogue state
6. Shipping churn crash risk (#1450 shape)
7. Runtime budget — N=10/cell keeps ~75–90 min within 150-min timeout

## Next Steps

1. Implement world-transition gate (ExecCmds probe → click fallback)
2. Build and test locally
3. Deploy to runner and verify Map_Game access
4. If successful, implement experiment matrix
5. Run experiments and collect evidence
6. Analyze results and adjudicate root cause
7. Implement smallest evidence-supported fix if root cause confirmed
8. Run regression tests
9. Update PR #51 and issues #47/#50 with findings