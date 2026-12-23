# Phase 1G — Production lifecycle isolation and remediation

Status: IN PROGRESS — matrix run 51331124327 executing (commit `19378a0`, binary SHA-256
`cb0f298a21946c9190dfe3c7091a9257553a6a41297d72ca7d91dbfb0955b5fc`). Results sections
below are filled from the run's evidence artifact when it completes.

Tracks: PR #51, issues #47 and #50. Runner: homelab-windows-ci. Baseline: run
51276202063 (commit `5b482ce`) — first PASS-ZERO-ORPHAN in Map_Game.

## 1. Objective

Experimentally establish why the production Lua preview lifecycle accumulates
SceneCapture2D actors while the native C++ PoC achieves zero survivors in Map_Game;
implement the smallest evidence-supported fix; validate through native regression.
The directive's pooling hypothesis (retired capture retained in the pool because
destruction is deferred and the actor still reads valid) is treated as a hypothesis,
never an established root cause.

## 2. Measurement protocol (directive §2)

The previous sequential window implementation let the frame-based 120-frame measurement
delay timed observations (+60s window actually fired at 147s). Phase 1G replaces phases
13–16 with one independent scheduler:

- The original 120-frame measurement is PRESERVED as a step-counted milestone from
  OBSERVE entry.
- Monotonic windows +60/+120/+300/+600 s are scheduled INDEPENDENTLY, counted from the
  FINAL destruction request timestamp (`steady_clock`).
- Each observation records scheduled AND actual elapsed seconds; catch-up and late
  first-observations are reported as `MISSED-SCHEDULE` explicitly, never absorbed.
- No blocking sleeps on the game thread: each observation is a forced re-verification
  pass executed inside the existing frame-step chain (~3 s polling granularity).
- Every observation re-verifies ALL capture records plus the calibrated control and
  logs the four-way tally (destroyed / pending / surviving / unobservable).

## 3. Experiment matrix (directive §4, priority E → B → D → C)

One SHA-verified binary; profile selected per fresh game process by
`Mods/AleNativePoc/experiment.txt` (absent/unknown ⇒ validated full-regression default,
logged, never guessed).

| Entry | Destruction path              | Reference policy            | Kind          |
|-------|-------------------------------|-----------------------------|---------------|
| A     | Native C++ K2_DestroyActor    | Released                    | Baseline (run 51276202063; not repeated — generic path unchanged since) |
| Ac    | Native C++ (capture rigs)     | Released                    | Acceptance — capture baseline under the new §2 scheduler |
| E     | ACTUAL production H.release   | Existing production behaviour | Acceptance — production-path reproduction (§5) |
| B     | Lua destroy ladder            | Released                    | Diagnostic — reference isolation (§6) |
| D     | Lua destroy ladder            | Deliberately retained + recovery phase | Diagnostic — retention measurement (§6) |
| C     | Native C++ (retention attempt)| Deliberately retained       | Capability check (§7) |

Each entry: fresh game process, click navigation into Map_Game (proven mechanism),
world-identity gating (MOD aborts honestly without Map_Game), same genuine workshop
fixture, production-equivalent SceneCapture2D configuration, progressive 1/10/100-cycle
workloads with cumulative gates, calibrated live-control actor, extended observation
windows, automatic environment restoration.

### Experiment E — actual production path (§5)

The E driver requires the REAL `ale_preview_host` module (staged from a SHA-pinned
release asset; no approximation per §5) and drives it through a diagnostic-only entry
point while production live previews remain disabled: `create_preview` → `render3d` →
`H.release` per cycle. Per cycle it records: stable capture actor / component /
render-target identity (pure-path tokens), host counters (created/pooled/rigSpawns/
live), pool membership before/after release, the host's own `lastReleaseDiag`
read-backs (validAfterDestroy, isValid, begin/finishDestroyed, pendingKillInternal,
hasWorld/hasLevel, surfaceUsed), and the native side's INDEPENDENT re-resolution right
after the request — Lua claims are never mistaken for verified destruction. Display
actors/lights spawned by render3d are counted in host stats but not tracked in the
native record set (scope decision, logged); the capture-rig lifecycle is the tracked
object class.

Specimen resolution: catalog mineral candidates (Agate, Amethyst, Diamond, Emerald,
Ruby, Sapphire, Garnet, Aquamarine, Citrine, Spinel) are probed at init through the
same surfaces production uses; the first resolvable `MI_<gem>` material wins. No
candidate ⇒ honest degradation (`render=degraded:no-specimen-resolved`); the capture
lifecycle is still measured.

### Experiments B/D — Lua reference isolation (§6)

IDENTICAL Lua destroy ladder in both (production DESTROY_SURFACES order with per-surface
read-backs + SetLifeSpan(0.05) deferred-arming fallback; the responding surface is
named in the evidence). The ONLY difference is post-request reference policy:

- B: nothing retained; instrumentation is name-only (no strong references introduced).
- D: actor/component/render-target proxies deliberately stashed in a module-scope table
  (category-filterable via `retain=` for per-category isolation runs), followed by a
  controlled recovery phase that releases them category by category (operations recorded)
  and re-measures whether survivors become reclaimable. Lua GC and UE GC are NOT assumed
  equivalent — the re-measurement is the evidence.

D verdict vocabulary: RECOVERED / PERMANENTLY-RETAINED / RECLAIMING-PENDING /
RECOVERY-N/A / INCONCLUSIVE (control lost).

### Experiment C — native retention control (§7)

Capability investigation recorded at init, then UNSUPPORTED verdict: the pinned
UE4SS/UEPseudo expose no strong-reference mechanism — `FField.hpp:340` FReferenceCollector
is a `void*` stub explicitly marked uncallable; UObject has no AddReferencedObject/
AddToRoot/ref-counter surface; AActor exposes only K2_DestroyActor. A held raw pointer
is not traced by engine GC and must not be misrepresented as a strong reference (§7).
This does not block E/B/D.

## 4. Verdict semantics and CI handling (directive §13)

Every terminal path (verdict AND abort) emits `ENTRY-VERDICT <id> — <value>` so CI detects
honest early exits without waiting out deadlines. Distinct outcomes: PASS-ZERO-ORPHAN,
FAIL-ORPHANS, INCONCLUSIVE, UNSUPPORTED, INFRASTRUCTURE-FAILURE (plus D's diagnostic
vocabulary). Acceptance entries (A/Ac/E) must be PASS-ZERO-ORPHAN or the job fails;
C must be UNSUPPORTED; B/D are diagnostic RESULTS that never fail the job — expected
negative controls are identified in the matrix summary, and a diagnostic result can
never certify production acceptance. Artifacts and cleanup run regardless of verdict.

## 5. Results (PENDING — filled from run 51331124327 evidence)

### Matrix outcomes
PENDING

### Per-cycle evidence highlights (E entry)
PENDING

### Scheduled vs actual observation times
PENDING

### Root-cause adjudication (directive §9 framework)
PENDING

## 6. Remediation (PENDING)

Smallest evidence-supported fix on an isolated branch per §11; prefer Lua-only; preserve
display/lighting pooling and the static fallback; keep production live previews disabled;
repeat the failing experiment + corrected lifecycle in independent processes; full
regression suites before any merge discussion.

## 7. Remaining risks and limitations (PENDING)

## 8. Recommended next engineering phase (PENDING)