// AleNativePoc — native C++ UE4SS proof of concept for the actor-destruction
// surfaces (issue #50; feasibility record: docs/phase-1e-native-cpp-feasibility.md).
//
// Phase 1E directive §1 P0 fix — lifecycle accounting defect corrected:
//   The previous churn loop incremented spawnedTotal and called K2_DestroyActor()
//   but never recorded per-actor destruction evidence, so the final orphan
//   calculation could not distinguish successful from failed destruction during
//   churn. This revision tracks EVERY mod-owned actor as a value-type record
//   (accounting.h): spawn, destruction request and verified destruction are
//   recorded separately; a destruction request is NEVER counted as destruction.
//   No raw AActor* is held across a settle window — actors are re-resolved by
//   captured full name inside each game-thread step, so nothing can dangle.
//   States are classified destroyed / pending / surviving / unobservable, and an
//   unavailable resolver yields an INCONCLUSIVE verdict rather than a guess.
//
// Experiment sequence (Phase 1E directive §5):
//   E1  DLL load/init: reflection probe + world bootstrap + fresh baseline.
//   E2  Single-actor destruction: spawn one identifiable mod-owned actor, verify
//       existence, request destruction, observe immediate AND settled states,
//       independently verify removal by name re-resolution.
//   E3  Progressive lifecycle stress: cumulative 1 / 10 / 100 cycles with a
//       never-destroyed CONTROL actor calibrating the name resolver at each gate.
//   E4  Production-equivalent SceneCapture2D lifecycle (phases 10-12): runs only after
//       E3's generic adjudication returns PASS-ZERO-ORPHAN (§5 gate). The rig mirrors
//       ale_preview_host.lua's production call shapes (capture actor class, RT creation,
//       component order, TextureTarget binding) so the destroyed configuration is the one
//       issue #47 accumulates. Generic AActor success alone does not resolve issue #47.
//
// Game-thread architecture (VERIFIED from UE4SS source, not guessed):
//   - on_update fires from UE4SS's event-loop thread (UE4SSProgram.cpp process_events,
//     ~5ms sleep) — NOT the game thread. SpawnActor/Destroy must NOT run there.
//   - ExecuteInGameThreadAfterFrames(frames, callback) is registered per Lua mod state
//     (LuaMod.cpp:4676) and queues the callback on the game thread via the engine-tick
//     hook. LuaMadeSimple::Lua::execute_string (LuaMadeSimple.hpp:503) runs it.
//   - on_lua_start hands the mod the Lua states (CppUserModBase.hpp); register_function
//     (LuaMadeSimple.hpp:513) installs a native C++ step callable from Lua.
//   So: the mod registers __ale_native_poc_step on a Lua state, then chains
//   ExecuteInGameThreadAfterFrames(N, step) calls; every engine touch happens inside
//   the native step ON THE GAME THREAD.
//
// §2 destruction-path finding (source-verified, adjudicated empirically by E2):
//   AActor::K2_DestroyActor() (deps/first/Unreal/src/AActor.cpp:56-61) expands via
//   UE_BEGIN_NATIVE_FUNCTION_BODY("/Script/Engine.Actor:K2_DestroyActor") to
//   StaticFindObject<UFunction*>(...) + ProcessEvent(Function, ParamData)
//   (BPMacros.hpp:83). That is the SAME UFunction-call mechanism UE4SS uses for Lua
//   proxy calls, so the native call does NOT take a different engine path. Whether the
//   surface is effective on this build is measured, not assumed: E2 records immediate
//   and settled flags plus name-table removal, and the control actor calibrates the
//   resolver so a broken surface yields INCONCLUSIVE, never a fabricated pass.
//
// Safety constraints honoured here (Phase 1E directive §2):
//   - Destruction is restricted to actors THIS MOD spawned (tracked value records only);
//     no name-based resolution or destruction of arbitrary world actors.
//   - Invalid/unavailable measurements are rejected with a recorded reason; dependent
//     phases abort instead of fabricating verdicts.
//   - A FRESH baseline is measured immediately before the lifecycle loop.
//   - Deferred destruction / GC: settle windows between destroy and verify; the
//     post-settle re-resolution is authoritative. Raw read-backs are recorded
//     UNCONDITIONALLY (a succeed-but-inert call raises nothing).
//   - DLL compatibility: build against RE-UE4SS v4.0.0 (commit 30afe5ff) — the exact
//     revision installed on the runner (evidence: UE4SS.log "v4.0.0 - Git SHA #30afe5ff").
//   - Crash diagnostics: run with the UE4SS crash dumper enabled; harness save-restoration
//     and process cleanup are untouched by this mod. Rollback = uninstall the cppmod and
//     restore mods.txt (deployment workflow), not something this DLL does itself.
//
// Evidence culture: surfaces not yet verified on this build carry [ASSUMPTION-PSEUDO]
// markers and log their observed reasons at runtime instead of asserting verdicts.

#include <DynamicOutput/Output.hpp>
#include <Mod/CppUserModBase.hpp>
// Complete Lua type required for method calls (execute_string/register_function/get);
// CppUserModBase.hpp only forward-declares it (C2027 build evidence).
#include <LuaMadeSimple/LuaMadeSimple.hpp>
#include <Unreal/UObjectGlobals.hpp>
#include <Unreal/UObject.hpp>
// Verified against the UEPseudo tree at the v4.0.0 pin (deps/first/Unreal @ 6f8683f,
// pinned by RE-UE4SS 30afe5ff): engine classes are flat PascalCase .hpp headers
// directly under include/Unreal/. Flag enum, FTransform and TArray::Num verified
// in-place before this rewrite; no include path here is a guess.
#include <Unreal/AActor.hpp>
#include <Unreal/World.hpp>
#include <Unreal/UnrealFlags.hpp>
#include <Unreal/Transform.hpp>
// GlobalMemoryStatusEx for the §5 E3 "available memory" measurement. kernel32 is a
// standard UE4SS dependency (Windows.h is included across UE4SS sources), so this adds
// no new link target; if the symbol were unavailable the build would say so.
#include <Windows.h>

#include "accounting.h"

#include <string>
#include <vector>
#include <chrono>

namespace AleMods
{
    using namespace RC;
    using namespace Unreal;

    // Frame pacing (engine-frame truth, wall-clock independent under WARP).
    constexpr int kStartDelayFrames = 60;   // settle after world load before first probe
    constexpr int kSettleFrames = 60;       // deferred destruction / GC settle window
    constexpr int kCycleSettleFrames = 30;  // per-cycle settle inside the churn loop
    constexpr int kFinalSettleFrames = 120; // authoritative post-loop rescan window
    constexpr int kCycleCount = 100;
    // Cumulative stage boundaries for §5 E3 progressive stress (1, then 10, then 100).
    constexpr int kStageTargets[3] = { 1, 10, 100 };
    // §5 E4 production-equivalent capture stress: same cumulative boundaries. Capture
    // records use stage >= kCaptureStageBase, so TallyUpTo(target <= 100) never mixes
    // them into the generic tallies and the two experiments adjudicate independently.
    constexpr int kCaptureTargets[3] = { 1, 10, 100 };
    constexpr int kCaptureStageBase = 1000;
    // Phase 1F §1: extended measurement windows (seconds after the FINAL destruction request).
    // The original 120-frame measurement (kFinalSettleFrames) is preserved as-is in phase 12;
    // these windows are ADDITIONAL wall-clock observations for GC-latency characterisation (§3).
    constexpr int kExtendedWindowsSec[4] = { 60, 120, 300, 600 };
    constexpr int kExtendedPollFrames = 10; // ~3 s under WARP; poll interval for time checks

    // File-scope state: LuaFunction is a raw function pointer (no captures allowed).
    struct PoCState {
        LuaMadeSimple::Lua* mainLua = nullptr;      // attached Lua state (on_lua_start)
        bool luaReady = false;                       // step registered + machine armed
        bool dormant = false;                        // attached mod stopped / aborted / complete
        int phase = 0;                               // state-machine phase (see RunPhase)
        UWorld* world = nullptr;                     // bootstrapped via UEHelpers route (case 0)
        FString worldName;                           // full name captured at bootstrap (logging)
        bool bootstrapTried = false;                 // one-shot bootstrap guard
        // P0 accounting: every mod-owned actor is a value record keyed by its captured
        // full name. NO raw AActor* is stored here — actors are re-resolved by name
        // inside each step, so a purged actor can never be dereferenced.
        std::vector<ActorRecord> records;            // control + E2 test + all churn actors
        bool controlCalibrated = false;              // control resolved as alive => resolver trusted
        int churnStage = 0;                          // index into kStageTargets
        int churnDone = 0;                           // churn cycles spawned+requested so far
        int pendingRecordIdx = -1;                   // record index spawned in the current cycle
        bool pendingStageVerify = false;             // settle elapsed; verify this stage next
        int cyclePhase = 0;                          // 0=spawn-wait, 1=destroy-wait
        int captureDone = 0;                         // §5 E4 capture cycles spawned+requested so far
        int captureStage = 0;                        // index into kCaptureTargets (E4 escalation)
        // Phase 1F: time-based extended measurement windows (60/120/300/600 s after the
        // final destruction request). steady_clock gives wall-clock truth regardless of
        // WARP frame rate; the step machine polls every ~3 s and fires at each threshold.
        std::chrono::steady_clock::time_point finalDestroyTime{}; // when the last capture destroy was requested
        bool finalDestroyRecorded = false;           // guard: only the LAST destroy request stamps this
        int extendedWindowIdx = 0;                   // index into kExtendedWindows (0=60s … 3=600s)
        // Phase 1F item 5: Lua-route comparison experiment state.
        int luaRouteDone = 0;                        // Lua-route capture cycles completed
        int luaRouteStage = 0;                       // Lua-route escalation stage (reuse kCaptureTargets)
        bool luaRoutePhaseActive = false;            // true while the Lua-route churn is running
    };
    static PoCState g_state;

    // World actor count surface: verified ABSENT — UEPseudo's UWorld exposes no
    // GetActorCount, and its only actor collection (GetNetworkActorsBase) holds
    // network-replicated actors only, so it is not an authoritative world total.
    // Directive section 4 rejects unavailable measurements rather than fabricating
    // them: the per-actor value-record accounting is the definitive orphan metric;
    // the network-actor size below is logged as explicitly non-authoritative secondary
    // evidence. No ForEachUObject-style world scans: harness evidence says they crash
    // the F1 native viewport on this build.
    static int NetworkActorCountSecondary() {
        // C2248 build evidence: GetNetworkActorsBase is a PRIVATE member of the
        // generated UWorld wrapper — inaccessible from mod code. Per directive
        // section 4 this measurement is recorded as unavailable (-1), never
        // fabricated; the value-record accounting carries the verdict.
        (void)g_state.world;
        return -1;
    }

    // §5 E3 "available memory" measurement. Returns MiB of physical memory available,
    // or -1 if the surface is unavailable (recorded, never fabricated).
    static long long AvailableMemoryMB() {
        MEMORYSTATUSEX msx{};
        msx.dwLength = sizeof(msx);
        if (GlobalMemoryStatusEx(&msx))
            return static_cast<long long>(msx.ullAvailPhys / (1024 * 1024));
        return -1;
    }

    // Re-resolve a mod-owned actor by its captured full name. This is the ONLY way this
    // mod obtains an AActor* after spawn: transient, within the current game-thread step,
    // never stored. Returns null if the object no longer resolves (purged / unregistered).
    static AActor* ResolveByName(const std::wstring& fullName) {
        return UObjectGlobals::StaticFindObject<AActor*>(nullptr, nullptr, fullName.c_str());
    }

    // Map a freshly-resolved actor to verification evidence. Null => purged from the
    // object table. Otherwise destruction flags decide destroyed vs pending vs surviving.
    static ActorRecord::VerifyResult VerifyResultFromActor(AActor* a) {
        if (!a) return ActorRecord::VerifyResult::Purged;
        if (a->HasAnyFlags(RF_FinishDestroyed)) return ActorRecord::VerifyResult::ResolvedDestroyedFlags;
        if (a->HasAnyFlags(RF_BeginDestroyed))  return ActorRecord::VerifyResult::ResolvedPendingFlags;
        return ActorRecord::VerifyResult::ResolvedSurviving;
    }

    static const wchar_t* StateName(LifecycleState s) {
        switch (s) {
        case LifecycleState::Spawned:           return L"SPAWNED";
        case LifecycleState::DestroyedVerified: return L"DESTROYED-VERIFIED";
        case LifecycleState::PendingDestruction:return L"PENDING";
        case LifecycleState::Surviving:         return L"SURVIVING";
        case LifecycleState::Unobservable:      return L"UNOBSERVABLE";
        }
        return L"?";
    }

    static const wchar_t* VerifyName(ActorRecord::VerifyResult v) {
        switch (v) {
        case ActorRecord::VerifyResult::NotVerified:           return L"NOT-VERIFIED";
        case ActorRecord::VerifyResult::ResolvedDestroyedFlags:return L"RESOLVED-FINISH-FLAG";
        case ActorRecord::VerifyResult::ResolvedPendingFlags:  return L"RESOLVED-BEGIN-FLAG";
        case ActorRecord::VerifyResult::ResolvedSurviving:     return L"RESOLVED-ALIVE";
        case ActorRecord::VerifyResult::Purged:                return L"PURGED-FROM-TABLE";
        case ActorRecord::VerifyResult::ResolutionFailed:      return L"RESOLUTION-FAILED";
        }
        return L"?";
    }

    // Unconditional read-back of a transiently-resolved actor (fresh pointer only).
    static void LogFlags(const wchar_t* when, AActor* a) {
        if (!a) {
            Output::send<LogLevel::Warning>(STR("[AleNativePoc]: {} readback — actor does not resolve (purged/unregistered)"), when);
            return;
        }
        bool begin = a->HasAnyFlags(RF_BeginDestroyed);
        bool finish = a->HasAnyFlags(RF_FinishDestroyed);
        Output::send<LogLevel::Warning>(STR("[AleNativePoc]: {} readback — {} beginDestroyed={} finishDestroyed={} (isValid surface absent from pseudo headers)"),
            when, a->GetFullName(), begin ? STR("true") : STR("false"), finish ? STR("true") : STR("false"));
    }

    // Verify one record in place via name re-resolution only (never a stored pointer).
    static void VerifyRecordInPlace(ActorRecord& rec, bool force) {
        if (!force && rec.verify != ActorRecord::VerifyResult::NotVerified) return;
        AActor* a = ResolveByName(rec.fullName);
        rec.verify = VerifyResultFromActor(a);
        Output::send<LogLevel::Warning>(STR("[AleNativePoc]: verify {} — evidence={} state={}"),
            rec.fullName, VerifyName(rec.verify), StateName(Classify(rec)));
    }

    // Cumulative tally of churn records with stage < target (control excluded).
    static StageTally TallyUpTo(int target) {
        StageTally t{};
        for (const auto& r : g_state.records) {
            if (r.isControl || r.stage < 0 || r.stage >= target) continue;
            ++t.spawned;
            if (r.destroyRequested && r.resolvedAtRequest) ++t.requests;
            switch (Classify(r)) {
            case LifecycleState::DestroyedVerified: ++t.destroyed; break;
            case LifecycleState::PendingDestruction: ++t.pending; break;
            case LifecycleState::Surviving: ++t.surviving; break;
            default: ++t.unobservable; break;
            }
        }
        return t;
    }

    // Mod-owned actors still present (not verified destroyed), excluding the control.
    static int ModOwnedLive() {
        int live = 0;
        for (const auto& r : g_state.records) {
            if (r.isControl) continue;
            auto s = Classify(r);
            if (s == LifecycleState::Spawned || s == LifecycleState::PendingDestruction || s == LifecycleState::Surviving)
                ++live;
        }
        return live;
    }

    // Queue the next game-thread step. Re-entrant queuing from inside a tick callback
    // is [ASSUMPTION] safe (UE4SS queues under m_thread_actions_mutex); the first run
    // settles it — a failure here logs its reason rather than guessing.
    static void ArmNextStep(int frames) {
        if (!g_state.mainLua || g_state.dormant) return;
        g_state.mainLua->execute_string(std::string("ExecuteInGameThreadAfterFrames(") + std::to_string(frames)
            + ", function() return __ale_native_poc_step() end)");
    }

    // Terminate the experiment with a recorded inconclusive verdict (§1: "Return an
    // inconclusive verdict when evidence is unavailable"). Every abort path logs the
    // ACCEPTANCE VERDICT line so the evidence collector gets a definitive result
    // instead of waiting out the poll timeout.
    static void AbortInconclusive(const wchar_t* reason) {
        Output::send<LogLevel::Warning>(STR("[AleNativePoc]: aborting — {}\n"), reason);
        Output::send<LogLevel::Warning>(STR("[AleNativePoc]: ACCEPTANCE VERDICT — INCONCLUSIVE (evidence unavailable; reason recorded above)\n"));
        g_state.dormant = true;
    }

    // World bootstrap via the production-proven UEHelpers route (UEHelpers.lua:96:
    // PlayerController:GetWorld(), GameInstance:GetWorld() fallback; bundled as the
    // shared UEHelpers mod). The snippet runs INSIDE a game-thread step; the world's
    // full name is handed back through a registered callback and re-resolved with
    // StaticFindObject so no stale proxy is held across steps. 'OK:'/'ERR:' payload
    // prefixes separate outcomes without heuristics.
    static int ReportWorld(const LuaMadeSimple::Lua& lua) {
        // Canonical registered-callback argument read — evidence: UE4SS's own
        // LuaLibrary.cpp LoadExport (stack-position based; the single argument sits
        // at the top of the stack when the callback fires; no indexed get<T>).
        if (!lua.is_string()) {
            Output::send<LogLevel::Warning>(STR("[AleNativePoc]: world bootstrap FAILED — payload is not a string (reason recorded)\n"));
            AbortInconclusive(L"world bootstrap payload is not a string");
            return 0;
        }
        const std::string payload(lua.get_string()); // copy: the view borrows stack memory
        if (payload.rfind("OK:", 0) == 0) {
            std::wstring wname(payload.begin() + 3, payload.end()); // world paths are ASCII
            auto world = UObjectGlobals::StaticFindObject<UWorld*>(nullptr, nullptr, wname.c_str());
            if (world) {
                g_state.world = world;
                g_state.worldName = FString(wname.c_str());
                Output::send<LogLevel::Warning>(STR("[AleNativePoc]: world bootstrapped via UEHelpers route: {}\n"), world->GetFullName());
                // Phase 1F §4: log world identity for Map_Game vs Map_Menu discrimination.
                Output::send<LogLevel::Warning>(STR("[AleNativePoc]: WORLD_IDENTITY — {} (Phase 1F §4: Map_Game repetition requires this world or a transition mechanism)\n"), world->GetFullName());
                return 0;
            }
            Output::send<LogLevel::Warning>(STR("[AleNativePoc]: world bootstrap FAILED — StaticFindObject returned null for {} (reason recorded)\n"), wname);
            AbortInconclusive(L"world name did not re-resolve via StaticFindObject");
        } else {
            // Evidence: FString.hpp:35 takes const TCHAR* (wchar on Windows); payload is a
            // narrow std::string — ASCII-only reason strings convert to wide first.
            const std::wstring wreason(payload.begin(), payload.end());
            Output::send<LogLevel::Warning>(STR("[AleNativePoc]: world bootstrap FAILED — reason recorded: {}\n"), wreason);
        }
        AbortInconclusive(L"world bootstrap reported an error (reason recorded above)");
        return 0;
    }

    // Phase 1G §2: verify world identity matches expected map (Map_Game for experiments).
    // Returns true if world name contains the expected substring, false otherwise.
    static bool VerifyWorldIdentity(const wchar_t* expectedSubstring) {
        if (g_state.worldName.IsEmpty()) {
            Output::send<LogLevel::Warning>(STR("[AleNativePoc]: world identity verification FAILED — world name unavailable\n"));
            return false;
        }
        // Use FString's native Contains() method instead of converting to std::wstring.
        if (g_state.worldName.Contains(expectedSubstring)) {
            // Dereference FString to get const wchar_t* for formatting.
            Output::send<LogLevel::Warning>(STR("[AleNativePoc]: world identity VERIFIED — {} contains '{}'\n"), *g_state.worldName, expectedSubstring);
            return true;
        }
        Output::send<LogLevel::Warning>(STR("[AleNativePoc]: world identity MISMATCH — {} does not contain '{}' (expected workshop/Map_Game for Phase 1G experiments)\n"), *g_state.worldName, expectedSubstring);
        return false;
    }

    static void BootstrapWorld() {
        if (g_state.bootstrapTried || !g_state.mainLua) return;
        g_state.bootstrapTried = true;
        g_state.mainLua->execute_string(std::wstring(
            L"local ok, payload = pcall(function() "
            L"  local helpers = UEHelpers "
            L"  if type(helpers) ~= 'table' and type(require) == 'function' then helpers = require('UEHelpers') end "
            L"  if type(helpers) ~= 'table' or type(helpers.GetWorld) ~= 'function' then return 'ERR:UEHelpers.GetWorld unavailable' end "
            L"  local w = helpers.GetWorld() "
            L"  if not w then return 'ERR:GetWorld returned nil' end "
            L"  local nameOk, name = pcall(function() return w:GetFullName() end) "
            L"  if not nameOk then return 'ERR:GetFullName failed: '..tostring(name) end "
            L"  return 'OK:'..name end); "
            L"if ok then __ale_native_poc_report_world(payload) else __ale_native_poc_report_world('ERR:snippet raised: '..tostring(payload)) end"));
    }

    // Spawn one mod-owned throwaway actor and record it as a value-type record.
    // Returns the record index on success, -1 on failure (reason logged).
    static int SpawnOwnedActor(int stage) {
        auto world = g_state.world;
        if (!world) {
            Output::send<LogLevel::Warning>(STR("[AleNativePoc]: world unavailable at spawn — aborting (bootstrap evidence recorded above)\n"));
            AbortInconclusive(L"world unavailable at spawn");
            return -1;
        }
        // Verified surface (World.hpp): class AActor* SpawnActor(UClass*, FTransform const*);
        // the default-constructed FTransform is identity (Transform.hpp:75-76).
        FTransform identity;
        auto spawned = world->SpawnActor(AActor::StaticClass(), &identity);
        if (!spawned) {
            Output::send<LogLevel::Warning>(STR("[AleNativePoc]: SpawnActor surface failed at stage {} — reason recorded; cannot proceed\n"), stage);
            AbortInconclusive(L"SpawnActor surface failed");
            return -1;
        }
        ActorRecord rec;
        rec.fullName = spawned->GetFullName(); // StringType == std::wstring; value copy, no pointer kept
        rec.stage = stage;
        rec.spawnSucceeded = true;
        g_state.records.push_back(rec);
        Output::send<LogLevel::Warning>(STR("[AleNativePoc]: spawned mod-owned actor [stage {}]: {}\n"), stage, rec.fullName);
        return static_cast<int>(g_state.records.size()) - 1;
    }

    // Request destruction of the record at idx by name re-resolution (fresh pointer, used
    // only within this step). Records the request separately from any destruction claim.
    static void RequestDestroy(int idx) {
        ActorRecord& rec = g_state.records[idx];
        AActor* victim = ResolveByName(rec.fullName);
        if (!victim) {
            // Vanished before the request could be delivered: unobservable, NOT destroyed.
            rec.destroyRequested = false;
            rec.resolvedAtRequest = false;
            Output::send<LogLevel::Warning>(STR("[AleNativePoc]: destroy request UNDELIVERED — {} does not resolve before request (recorded unobservable)\n"), rec.fullName);
            return;
        }
        rec.resolvedAtRequest = true;
        victim->K2_DestroyActor(); // only destroy surface in UEPseudo's AActor
        rec.destroyRequested = true;
        Output::send<LogLevel::Warning>(STR("[AleNativePoc]: destroy REQUESTED for {} (request is not evidence of destruction)\n"), rec.fullName);
        // Immediate read-back via a fresh resolve (object still alive until GC); evidence only.
        LogFlags(L"immediate", ResolveByName(rec.fullName));
    }

    // Verify a stage window: re-verify the control (must remain alive) and every churn
    // record with stage < target that is not yet verified; log cumulative tally + memory.
    static void VerifyStageUpTo(int target) {
        for (auto& r : g_state.records)
            if (r.isControl) VerifyRecordInPlace(r, true);
        for (auto& r : g_state.records) {
            if (r.isControl || r.stage < 0 || r.stage >= target) continue;
            VerifyRecordInPlace(r, false);
        }
        const StageTally t = TallyUpTo(target);
        int secondary = NetworkActorCountSecondary();
        Output::send<LogLevel::Warning>(STR("[AleNativePoc]: STAGE GATE cumulative={} — spawned={} requested={} destroyed={} pending={} surviving={} unobservable={} modOwnedLive={} availMem={}MB networkActors={}\n"),
            target, t.spawned, t.requests, t.destroyed, t.pending, t.surviving, t.unobservable, ModOwnedLive(), AvailableMemoryMB(), secondary);
    }

    static void RunChurnStep() {
        auto world = g_state.world;
        if (!world) {
            Output::send<LogLevel::Warning>(STR("[AleNativePoc]: world unavailable mid-churn — aborting (bootstrap evidence recorded above)\n"));
            AbortInconclusive(L"world unavailable mid-churn");
            return;
        }
        // Settle elapsed at a stage boundary: verify this window, then escalate or advance.
        if (g_state.pendingStageVerify) {
            g_state.pendingStageVerify = false;
            const int target = kStageTargets[g_state.churnStage];
            VerifyStageUpTo(target);
            // Escalation gate (§5 E3): an unmeasurable window or a lost control calibration
            // is an INVALID measurement — stop escalation rather than accumulate more orphans.
            bool anyUnobservable = false;
            for (const auto& r : g_state.records)
                if (!r.isControl && Classify(r) == LifecycleState::Unobservable) anyUnobservable = true;
            if (!g_state.controlCalibrated || anyUnobservable) {
                Output::send<LogLevel::Warning>(STR("[AleNativePoc]: escalation STOPPED at cumulative {} — invalid measurement (control calibrated={}, unobservable present={}); final verdict will be inconclusive\n"),
                    target, g_state.controlCalibrated ? STR("true") : STR("false"), anyUnobservable ? STR("true") : STR("false"));
                g_state.phase = 9;
                ArmNextStep(kFinalSettleFrames);
                return;
            }
            ++g_state.churnStage;
            if (g_state.churnStage >= 3 || g_state.churnDone >= kCycleCount) {
                g_state.phase = 9;
                ArmNextStep(kFinalSettleFrames);
                return;
            }
            g_state.cyclePhase = 0;
            ArmNextStep(kCycleSettleFrames);
            return;
        }
        if (g_state.cyclePhase == 0) {
            // Spawn the next churn actor.
            int idx = SpawnOwnedActor(g_state.churnDone);
            if (idx < 0) return; // failure already logged + dormant
            g_state.pendingRecordIdx = idx;
            ++g_state.churnDone;
            g_state.cyclePhase = 1;
            ArmNextStep(kCycleSettleFrames);
            return;
        }
        // cyclePhase == 1: request destruction of the actor spawned in the previous step.
        RequestDestroy(g_state.pendingRecordIdx);
        g_state.pendingRecordIdx = -1;
        g_state.cyclePhase = 0;
        const int target = kStageTargets[g_state.churnStage];
        if (g_state.churnDone >= target) {
            // Stage boundary reached: settle, then verify this window on the next step.
            g_state.pendingStageVerify = true;
            ArmNextStep(kSettleFrames);
            return;
        }
        ArmNextStep(kCycleSettleFrames);
    }

    // ---- §5 E4: production-equivalent SceneCapture2D lifecycle -------------------------
    // Gate (§5): entered only from case 9 after E3's generic adjudication returned
    // PASS-ZERO-ORPHAN. The rig mirrors ale_preview_host.lua's production call shapes
    // verbatim (StaticFindObject class resolution with raw-path fallback,
    // world:SpawnActor(cls, vantage, rotation), the seven-argument CreateRenderTarget2D,
    // owned-property -> GetComponentByClass -> AddComponentByClass component order, and
    // the TextureTarget binding) so what is destroyed is the configuration issue #47
    // accumulates, not a generic stand-in. Every engine call inside the snippet is
    // pcall-wrapped; reasons travel in the payload instead of guesses (§1 culture).

    // Build the capture-rig snippet for cycle `cycleIdx`. ASCII-only (execute_string's
    // narrow overload); all Lua strings use single quotes, so no C++ escapes are needed.
    static std::string BuildCaptureSnippet(int cycleIdx) {
        const int yaw = (cycleIdx * 37) % 360; // per-cycle facing variation (production uses per-slot angles)
        std::string s;
        s += "local ok, payload = pcall(function()\n";
        s += "  local function try1(fn) local o, v, e = pcall(fn); if o then return v, e end return nil, tostring(v) end\n";
        s += "  local function findObj(path)\n";
        s += "    if type(StaticFindObject) ~= 'function' then return nil end\n";
        s += "    return try1(function() return StaticFindObject(path) end)\n";
        s += "  end\n";
        s += "  local helpers = UEHelpers\n";
        s += "  if type(helpers) ~= 'table' and type(require) == 'function' then helpers = require('UEHelpers') end\n";
        s += "  if type(helpers) ~= 'table' or type(helpers.GetWorld) ~= 'function' then return 'ERR:UEHelpers.GetWorld unavailable' end\n";
        s += "  local w = helpers.GetWorld()\n";
        s += "  if not w then return 'ERR:GetWorld returned nil' end\n";
        // capture actor class (production createCapture: resolve, fall back to raw path)
        s += "  local cls = findObj('/Script/Engine.SceneCapture2D') or '/Script/Engine.SceneCapture2D'\n";
        s += "  local vantage = { X = " + std::to_string(-512 + cycleIdx * 8) + ", Y = 0, Z = 64 }\n";
        s += "  local actor, aerr = try1(function() return w:SpawnActor(cls, vantage, { Pitch = 0, Yaw = " + std::to_string(yaw) + ", Roll = 0 }) end)\n";
        s += "  if not actor then return 'ERR:capture spawn failed: ' .. tostring(aerr) end\n";
        // dedicated render target (production createTarget: seven arguments, RTF_RGBA8, mips on)
        s += "  local lib = findObj('/Script/Engine.Default__KismetRenderingLibrary')\n";
        s += "  if not lib and type(LoadAsset) == 'function' then lib = try1(function() return LoadAsset('/Script/Engine.Default__KismetRenderingLibrary') end) end\n";
        s += "  local rt = nil\n";
        s += "  if lib then rt = try1(function() return lib:CreateRenderTarget2D(w, 256, 256, 2, { R = 0, G = 0, B = 0, A = 1 }, true, false) end) end\n";
        // component (production attachCapture order: owned property -> lookup -> add)
        s += "  local scCls = findObj('/Script/Engine.SceneCaptureComponent2D') or '/Script/Engine.SceneCaptureComponent2D'\n";
        s += "  local comp, source = nil, 'none'\n";
        s += "  local owned = try1(function() return actor.SceneCaptureComponent2D end)\n";
        s += "  if owned then comp, source = owned, 'owned' end\n";
        s += "  if not comp then\n";
        s += "    local looked = try1(function() return actor:GetComponentByClass(scCls) end)\n";
        s += "    if looked then comp, source = looked, 'owned-lookup' end\n";
        s += "  end\n";
        s += "  if not comp then\n";
        s += "    local added, addErr = try1(function() return actor:AddComponentByClass(scCls, false, { X = 0, Y = 0, Z = 0 }, true) end)\n";
        s += "    if added then comp, source = added, 'added' else source = 'add-failed:' .. tostring(addErr) end\n";
        s += "  end\n";
        s += "  local rtStatus = 'rt-unavailable'\n";
        s += "  if rt and comp then\n";
        s += "    local bound = try1(function()\n";
        s += "      comp.TextureTarget = rt\n";
        s += "      return true\n";
        s += "    end)\n";
        s += "    rtStatus = bound and 'bound' or 'bind-failed'\n";
        s += "  end\n";
        s += "  local name = try1(function() return actor:GetFullName() end)\n";
        s += "  if not name then return 'ERR:GetFullName failed' end\n";
        // GetFullName can stringify as "ClassName /Game/..." on this surface (proxy
        // __tostring quirk seen on SceneCapture2D actors, run 51092415392); extract
        // the pure full-path token (always starts with '/') so the recorded name
        // resolves through StaticFindObject like every other actor. If no '/' token
        // exists the raw value travels on and adjudicates honestly downstream.
        s += "  local pure = tostring(name)\n";
        s += "  for tok in string.gmatch(pure, '%S+') do\n";
        s += "    if string.sub(tok, 1, 1) == '/' then pure = tok break end\n";
        s += "  end\n";
        s += "  return 'OK|name=' .. pure .. '|comp=' .. tostring(source) .. '|rt=' .. tostring(rtStatus)\n";
        s += "end)\n";
        s += "__ale_native_poc_report_capture(ok and payload or ('ERR:snippet raised: ' .. tostring(payload)))\n";
        return s;
    }

    // Capture report callback (synchronous, same shape as ReportWorld): parse the snippet
    // payload, register the value record, log the proving routes. ERR => abort with the
    // recorded reason (§1: capability gaps travel as artifacts, never silent passes).
    static int ReportCapture(const LuaMadeSimple::Lua& lua) {
        if (!lua.is_string()) {
            Output::send<LogLevel::Warning>(STR("[AleNativePoc]: capture report FAILED — payload is not a string (reason recorded)\n"));
            AbortInconclusive(L"capture report payload is not a string");
            return 0;
        }
        const std::string payload(lua.get_string()); // copy immediately: the view borrows stack memory
        // Unconditional raw-payload diagnostic: the parsing below is evidence, and the
        // raw bytes are the ground truth if a future surface quirk distorts a field.
        const std::wstring wraw(payload.begin(), payload.end());
        Output::send<LogLevel::Warning>(STR("[AleNativePoc]: capture report raw payload: {}\n"), wraw);
        if (payload.rfind("OK|", 0) != 0) {
            const std::wstring wreason(payload.begin(), payload.end()); // reasons are ASCII-only
            Output::send<LogLevel::Warning>(STR("[AleNativePoc]: capture rig creation FAILED — reason recorded: {}\n"), wreason);
            AbortInconclusive(L"capture rig creation failed (reason recorded above)");
            return 0;
        }
        // Marker-delimited fields: OK|name=<path>|comp=<source>|rt=<status>. Unreal
        // full names contain neither '|' nor '=', so marker search is unambiguous.
        auto field = [&payload](const char* key) -> std::string {
            const std::string pat(key);
            const std::string needle = pat + "=";
            const size_t p = payload.find(needle);
            if (p == std::string::npos) return std::string();
            const size_t s = p + needle.size();
            const size_t e = payload.find('|', s);
            return payload.substr(s, (e == std::string::npos) ? std::string::npos : e - s);
        };
        const std::string nameStr = field("name");
        const std::string compStr = field("comp");
        const std::string rtStr = field("rt");
        ActorRecord rec;
        rec.fullName = std::wstring(nameStr.begin(), nameStr.end());
        rec.stage = kCaptureStageBase + g_state.captureDone; // E4 stage encoding (>= 1000)
        rec.spawnSucceeded = true;
        g_state.records.push_back(rec);
        Output::send<LogLevel::Warning>(STR("[AleNativePoc]: spawned production-equivalent capture rig [cycle {}]: name={} comp={} rt={}\n"),
            g_state.captureDone, rec.fullName,
            std::wstring(compStr.begin(), compStr.end()), std::wstring(rtStr.begin(), rtStr.end()));
        return 0;
    }

    // Spawn one production-equivalent capture rig via the Lua route. execute_string from a
    // game-thread step runs inline (proven by BootstrapWorld/ReportWorld), so the record is
    // registered synchronously before this returns. Returns the record index, or -1 on a
    // recorded failure (already logged + dormant).
    static int SpawnCaptureRig(int cycleIdx) {
        if (!g_state.world) {
            Output::send<LogLevel::Warning>(STR("[AleNativePoc]: world unavailable at capture spawn — aborting (bootstrap evidence recorded above)\n"));
            AbortInconclusive(L"world unavailable at capture spawn");
            return -1;
        }
        const size_t before = g_state.records.size();
        g_state.mainLua->execute_string(BuildCaptureSnippet(cycleIdx));
        if (g_state.dormant) return -1; // snippet reported ERR — abort reason already logged
        if (g_state.records.size() == before) {
            Output::send<LogLevel::Warning>(STR("[AleNativePoc]: capture rig snippet registered no record — surface failed (reason recorded above)\n"));
            AbortInconclusive(L"capture rig snippet registered no record");
            return -1;
        }
        return static_cast<int>(g_state.records.size()) - 1;
    }

    struct CaptureTally { int spawned = 0, requests = 0, destroyed = 0, pending = 0, surviving = 0, unobservable = 0; };
    static CaptureTally TallyCaptures() {
        CaptureTally t{};
        for (const auto& r : g_state.records) {
            if (r.isControl || r.stage < kCaptureStageBase) continue;
            ++t.spawned;
            if (r.destroyRequested && r.resolvedAtRequest) ++t.requests;
            switch (Classify(r)) {
            case LifecycleState::DestroyedVerified: ++t.destroyed; break;
            case LifecycleState::PendingDestruction: ++t.pending; break;
            case LifecycleState::Surviving: ++t.surviving; break;
            default: ++t.unobservable; break;
            }
        }
        return t;
    }

    // Verify one capture window: control (forced) + unverified capture records; log the gate.
    static void VerifyCaptureGate(int target) {
        for (auto& r : g_state.records)
            if (r.isControl) VerifyRecordInPlace(r, true);
        for (auto& r : g_state.records) {
            if (r.isControl || r.stage < kCaptureStageBase || r.stage >= kCaptureStageBase + target) continue;
            VerifyRecordInPlace(r, false);
        }
        const CaptureTally t = TallyCaptures();
        Output::send<LogLevel::Warning>(STR("[AleNativePoc]: CAPTURE STAGE GATE cumulative={} — spawned={} requested={} destroyed={} pending={} surviving={} unobservable={} modOwnedLive={} availMem={}MB\n"),
            target, t.spawned, t.requests, t.destroyed, t.pending, t.surviving, t.unobservable, ModOwnedLive(), AvailableMemoryMB());
    }

    // E4 churn mirror: spawn rig -> settle -> request destruction via the validated native
    // surface -> settle; gates at cumulative 1/10/100 with control calibration re-proved.
    static void RunCaptureStep() {
        if (!g_state.world) {
            Output::send<LogLevel::Warning>(STR("[AleNativePoc]: world unavailable mid-capture — aborting (bootstrap evidence recorded above)\n"));
            AbortInconclusive(L"world unavailable mid-capture");
            return;
        }
        if (g_state.pendingStageVerify) {
            g_state.pendingStageVerify = false;
            const int target = kCaptureTargets[g_state.captureStage];
            VerifyCaptureGate(target);
            bool anyUnobservable = false;
            for (const auto& r : g_state.records)
                if (!r.isControl && r.stage >= kCaptureStageBase && Classify(r) == LifecycleState::Unobservable) anyUnobservable = true;
            if (!g_state.controlCalibrated || anyUnobservable) {
                Output::send<LogLevel::Warning>(STR("[AleNativePoc]: capture escalation STOPPED at cumulative {} — invalid measurement (control calibrated={}, unobservable present={}); final verdict will be inconclusive\n"),
                    target, g_state.controlCalibrated ? STR("true") : STR("false"), anyUnobservable ? STR("true") : STR("false"));
                g_state.phase = 12;
                ArmNextStep(kFinalSettleFrames);
                return;
            }
            ++g_state.captureStage;
            if (g_state.captureStage >= 3 || g_state.captureDone >= kCycleCount) {
                g_state.phase = 12;
                ArmNextStep(kFinalSettleFrames);
                return;
            }
            g_state.cyclePhase = 0;
            ArmNextStep(kCycleSettleFrames);
            return;
        }
        if (g_state.cyclePhase == 0) {
            const int idx = SpawnCaptureRig(g_state.captureDone);
            if (idx < 0) return; // failure already logged + dormant
            g_state.pendingRecordIdx = idx;
            ++g_state.captureDone;
            g_state.cyclePhase = 1;
            ArmNextStep(kCycleSettleFrames);
            return;
        }
        // cyclePhase == 1: request destruction of the rig spawned in the previous step.
        RequestDestroy(g_state.pendingRecordIdx);
        // Phase 1F §1: stamp wall-clock time of the FINAL destruction request (last rig
        // of the last stage). Extended measurement windows count from this instant.
        if (g_state.captureStage >= 2 && g_state.captureDone >= kCaptureTargets[2] && !g_state.finalDestroyRecorded) {
            g_state.finalDestroyTime = std::chrono::steady_clock::now();
            g_state.finalDestroyRecorded = true;
        }
        g_state.pendingRecordIdx = -1;
        g_state.cyclePhase = 0;
        const int target = kCaptureTargets[g_state.captureStage];
        if (g_state.captureDone >= target) {
            g_state.pendingStageVerify = true;
            ArmNextStep(kSettleFrames);
            return;
        }
        ArmNextStep(kCycleSettleFrames);
    }

    static void RunPhase() {
        switch (g_state.phase) {
        case 0: { // E1: reflection probe (game-thread context) + world bootstrap.
            auto probe = UObjectGlobals::StaticFindObject<UObject*>(nullptr, nullptr, STR("/Script/CoreUObject.Object"));
            if (probe) {
                Output::send<LogLevel::Warning>(STR("[AleNativePoc]: StaticFindObject probe ok: {}\n"), probe->GetFullName());
            } else {
                Output::send<LogLevel::Warning>(STR("[AleNativePoc]: StaticFindObject probe returned null — reflection unavailable; aborting (reason recorded)\n"));
                AbortInconclusive(L"StaticFindObject probe returned null — reflection unavailable");
                return;
            }
            BootstrapWorld();
            if (!g_state.world) {
                Output::send<LogLevel::Warning>(STR("[AleNativePoc]: world bootstrap did not yield a world — lifecycle cannot proceed (reason recorded above)\n"));
                AbortInconclusive(L"world bootstrap did not yield a world");
                return;
            }
            // Phase 1G §2: verify world identity for Map_Game experiments.
            // If ExecCmds map-open failed and we're still in Map_Menu, abort honestly.
            if (!VerifyWorldIdentity(L"Map_Game")) {
                Output::send<LogLevel::Warning>(STR("[AleNativePoc]: Phase 1G experiment aborted — world transition to Map_Game failed (ExecCmds map-open insufficient or click fallback required)\n"));
                AbortInconclusive(L"world transition to Map_Game failed — Phase 1G experiments require workshop world");
                return;
            }
            g_state.phase = 1;
            ArmNextStep(kSettleFrames);
            break;
        }
        case 1: { // E1: pre-test baseline must be fresh; spawn the CONTROL actor.
            if (!g_state.records.empty()) {
                Output::send<LogLevel::Warning>(STR("[AleNativePoc]: pre-test mod-owned state not fresh ({} records) — lifecycle aborted\n"), g_state.records.size());
                AbortInconclusive(L"pre-test mod-owned state not fresh");
                return;
            }
            int secondary = NetworkActorCountSecondary();
            Output::send<LogLevel::Warning>(STR("[AleNativePoc]: pre-test baseline — mod-owned live = 0 (authoritative orphan metric); networkActors = {} (secondary, non-authoritative); availMem={}MB\n"),
                secondary, AvailableMemoryMB());
            // Control actor: spawned, NEVER destroyed; calibrates the name resolver so a
            // broken surface yields INCONCLUSIVE instead of a fabricated pass.
            int cidx = SpawnOwnedActor(-2); // stage -2 marks the control
            if (cidx < 0) return;
            g_state.records[cidx].isControl = true;
            g_state.phase = 2;
            ArmNextStep(kSettleFrames);
            break;
        }
        case 2: { // E1/E2: verify the control resolves alive => resolver is trusted.
            ActorRecord& ctrl = g_state.records[0];
            VerifyRecordInPlace(ctrl, true);
            g_state.controlCalibrated = (ctrl.verify == ActorRecord::VerifyResult::ResolvedSurviving);
            if (!g_state.controlCalibrated) {
                Output::send<LogLevel::Warning>(STR("[AleNativePoc]: CONTROL did not resolve alive ({}) — name-resolution surface unavailable; lifecycle verification cannot proceed (reason recorded)\n"), VerifyName(ctrl.verify));
                AbortInconclusive(L"control did not resolve alive — name-resolution surface unavailable");
                return;
            }
            Output::send<LogLevel::Warning>(STR("[AleNativePoc]: control calibrated — resolver resolves live mod-owned actors\n"));
            g_state.phase = 3;
            ArmNextStep(kCycleSettleFrames);
            break;
        }
        case 3: { // E2: spawn the single identifiable mod-owned test actor (stage -1).
            int idx = SpawnOwnedActor(-1);
            if (idx < 0) return;
            g_state.pendingRecordIdx = idx;
            g_state.phase = 4;
            ArmNextStep(kCycleSettleFrames);
            break;
        }
        case 4: { // E2: verify existence BEFORE destruction (independent, by name).
            ActorRecord& rec = g_state.records[g_state.pendingRecordIdx];
            VerifyRecordInPlace(rec, true);
            // Pre-request Classify() would be UNOBSERVABLE by design (no request yet);
            // the existence evidence is the resolution result itself.
            Output::send<LogLevel::Warning>(STR("[AleNativePoc]: E2 pre-destroy existence check — {}{}\n"),
                VerifyName(rec.verify),
                rec.verify == ActorRecord::VerifyResult::ResolvedSurviving ? STR(" (exists)") : STR(" (existence NOT confirmed)"));
            if (rec.verify != ActorRecord::VerifyResult::ResolvedSurviving) {
                AbortInconclusive(L"freshly spawned test actor could not be resolved alive before its destruction request");
                return;
            }
            g_state.phase = 5;
            ArmNextStep(kCycleSettleFrames);
            break;
        }
        case 5: { // E2: request destruction + immediate read-back (the surface under test).
            RequestDestroy(g_state.pendingRecordIdx);
            g_state.phase = 6;
            ArmNextStep(kSettleFrames);
            break;
        }
        case 6: { // E2: settled verification — authoritative post-GC evidence for the test actor.
            int idx = g_state.pendingRecordIdx;
            VerifyRecordInPlace(g_state.records[idx], true);
            g_state.pendingRecordIdx = -1;
            int secondary = NetworkActorCountSecondary();
            Output::send<LogLevel::Warning>(STR("[AleNativePoc]: E2 settled outcome — state={} networkActors={} (secondary)\n"),
                StateName(Classify(g_state.records[idx])), secondary);
            g_state.phase = 7;
            ArmNextStep(kSettleFrames);
            break;
        }
        case 7: { // E3: FRESH baseline immediately before the lifecycle loop (§2).
            int secondary = NetworkActorCountSecondary();
            Output::send<LogLevel::Warning>(STR("[AleNativePoc]: fresh churn baseline — modOwnedLive={} (authoritative; control excluded); networkActors={} (secondary, non-authoritative); availMem={}MB\n"),
                ModOwnedLive(), secondary, AvailableMemoryMB());
            g_state.phase = 8;
            ArmNextStep(kCycleSettleFrames);
            break;
        }
        case 8: { // E3: progressive 1/10/100 churn with control-calibrated stage gates.
            RunChurnStep();
            break;
        }
        case 9: { // Authoritative generic final measurement (§6) + the §5 E4 gate.
            // Re-verify EVERY mod-owned record after the generous settle window: late GC may
            // purge more, and the control must still be alive for the verdict to be trusted.
            for (auto& r : g_state.records)
                VerifyRecordInPlace(r, true);
            ActorRecord& ctrl = g_state.records[0];
            g_state.controlCalibrated = (ctrl.verify == ActorRecord::VerifyResult::ResolvedSurviving);
            Verdict v = FinalVerdict(g_state.records, g_state.controlCalibrated);
            // Wide literal: Output::send formats into wformat_context; narrow const char*
            // args hit fmt's 'formatting of non-void pointers is disallowed' (C2338 evidence).
            const wchar_t* vname = L"INCONCLUSIVE";
            if (v == Verdict::PassZeroOrphan) vname = L"PASS-ZERO-ORPHAN";
            else if (v == Verdict::FailOrphans) vname = L"FAIL-ORPHANS";
            int destroyed = 0, pending = 0, surviving = 0, unobservable = 0, owned = 0;
            for (const auto& r : g_state.records) {
                if (r.isControl) continue;
                ++owned;
                switch (Classify(r)) {
                case LifecycleState::DestroyedVerified: ++destroyed; break;
                case LifecycleState::PendingDestruction: ++pending; break;
                case LifecycleState::Surviving: ++surviving; break;
                default: ++unobservable; break;
                }
            }
            Output::send<LogLevel::Warning>(STR("[AleNativePoc]: E3 GENERIC FINAL after {} churn cycles — owned={} destroyed={} pending={} surviving={} unobservable={} controlCalibrated={}\n"),
                g_state.churnDone, owned, destroyed, pending, surviving, unobservable, g_state.controlCalibrated ? STR("true") : STR("false"));
            Output::send<LogLevel::Warning>(STR("[AleNativePoc]: networkActors {} (secondary, non-authoritative; complete world-count surface absent from UEPseudo); availMem={}MB\n"),
                NetworkActorCountSecondary(), AvailableMemoryMB());
            Output::send<LogLevel::Warning>(STR("[AleNativePoc]: E3 GENERIC VERDICT — {} (zero-orphan criterion requires every mod-owned actor verified destroyed with a calibrated control)\n"), vname);
            // §5 E4 gate: the production-equivalent capture lifecycle runs only if generic
            // destruction succeeded. Exactly ONE terminal ACCEPTANCE VERDICT line exists per
            // run: here when E4 is gated off, in case 12 when it executes.
            if (v == Verdict::PassZeroOrphan) {
                Output::send<LogLevel::Warning>(STR("[AleNativePoc]: E3 gate MET — beginning E4 production-equivalent SceneCapture2D lifecycle (cumulative 1/10/100)\n"));
                g_state.phase = 10;
                ArmNextStep(kSettleFrames);
            } else {
                Output::send<LogLevel::Warning>(STR("[AleNativePoc]: E4 gated off (§5) — generic destruction did not succeed\n"));
                Output::send<LogLevel::Warning>(STR("[AleNativePoc]: ACCEPTANCE VERDICT — {} (E4 gated off per §5; generic adjudication above)\n"), vname);
                g_state.dormant = true; // experiment complete
            }
            break;
        }
        case 10: { // E4 entry: fresh capture baseline + clean cycle state (§5 gate met in case 9).
            g_state.cyclePhase = 0;
            g_state.pendingStageVerify = false;
            const int secondary = NetworkActorCountSecondary();
            Output::send<LogLevel::Warning>(STR("[AleNativePoc]: capture baseline — modOwnedLive={} (authoritative live count, incl. any generic stragglers); networkActors={} (secondary); availMem={}MB\n"),
                ModOwnedLive(), secondary, AvailableMemoryMB());
            g_state.phase = 11;
            ArmNextStep(kCycleSettleFrames);
            break;
        }
        case 11: { // E4: production-equivalent capture rig lifecycle, cumulative 1/10/100.
            RunCaptureStep();
            break;
        }
        case 12: { // E4 authoritative final: re-verify EVERY capture record + the control.
            // Phase 1F §2: the original 120-frame measurement is PRESERVED here for comparison.
            // The terminal verdict is deferred to phase 17 (after extended windows) so the
            // ACCEPTANCE VERDICT reflects the final GC state, not an intermediate snapshot.
            for (auto& r : g_state.records)
                if (!r.isControl && r.stage >= kCaptureStageBase) VerifyRecordInPlace(r, true);
            ActorRecord& ctrl = g_state.records[0];
            VerifyRecordInPlace(ctrl, true);
            g_state.controlCalibrated = (ctrl.verify == ActorRecord::VerifyResult::ResolvedSurviving);
            std::vector<ActorRecord> capRecords;
            for (const auto& r : g_state.records)
                if (!r.isControl && r.stage >= kCaptureStageBase) capRecords.push_back(r);
            const CaptureTally t = TallyCaptures();
            Verdict v = FinalVerdict(capRecords, g_state.controlCalibrated);
            const wchar_t* vname = L"INCONCLUSIVE";
            if (v == Verdict::PassZeroOrphan) vname = L"PASS-ZERO-ORPHAN";
            else if (v == Verdict::FailOrphans) vname = L"FAIL-ORPHANS";
            Output::send<LogLevel::Warning>(STR("[AleNativePoc]: E4 FINAL after {} capture cycles — owned={} destroyed={} pending={} surviving={} unobservable={} controlCalibrated={}\n"),
                g_state.captureDone, t.spawned, t.destroyed, t.pending, t.surviving, t.unobservable, g_state.controlCalibrated ? STR("true") : STR("false"));
            Output::send<LogLevel::Warning>(STR("[AleNativePoc]: networkActors {} (secondary, non-authoritative); availMem={}MB\n"),
                NetworkActorCountSecondary(), AvailableMemoryMB());
            // Phase 1F §1: begin extended time-based measurement windows. If finalDestroyTime
            // was not stamped (e.g., abort path), skip to terminal verdict immediately.
            if (!g_state.finalDestroyRecorded) {
                Output::send<LogLevel::Warning>(STR("[AleNativePoc]: ACCEPTANCE VERDICT — {} (E4; extended windows skipped — final destroy timestamp unavailable)\n"), vname);
                g_state.dormant = true;
            } else {
                Output::send<LogLevel::Warning>(STR("[AleNativePoc]: E4 120-frame measurement preserved above; beginning Phase 1F extended measurement windows (60/120/300/600 s after final destroy request)\n"));
                g_state.phase = 13;
                g_state.extendedWindowIdx = 0;
                ArmNextStep(kExtendedPollFrames);
            }
            break;
        }
        // ---- Phase 1F §1-§3: extended time-based measurement windows -------------------------
        // Each phase polls every ~3 s (kExtendedPollFrames) until wall-clock elapsed time since
        // the final destruction request crosses its threshold, then measures ALL capture records
        // individually (§3: actor identities + GC event tracking via state transitions between
        // windows). The original 120-frame measurement (phase 12) is preserved for comparison.
        case 13: case 14: case 15: case 16: {
            const int winIdx = g_state.phase - 13; // 0=60s, 1=120s, 2=300s, 3=600s
            const int thresholdSec = kExtendedWindowsSec[winIdx];
            auto elapsed = std::chrono::duration_cast<std::chrono::seconds>(
                std::chrono::steady_clock::now() - g_state.finalDestroyTime).count();
            if (elapsed < thresholdSec) {
                // Not yet at threshold: poll again shortly.
                ArmNextStep(kExtendedPollFrames);
                return;
            }
            // Threshold reached: measure all capture records individually (§3).
            Output::send<LogLevel::Warning>(STR("[AleNativePoc]: EXTENDED WINDOW +{}s (actual elapsed {}s since final destroy request) — per-actor GC tracking:\n"),
                thresholdSec, elapsed);
            int destroyed = 0, pending = 0, surviving = 0, unobservable = 0;
            for (auto& r : g_state.records) {
                if (r.isControl || r.stage < kCaptureStageBase) continue;
                VerifyRecordInPlace(r, true); // forced re-verify: fresh evidence at this window
                switch (Classify(r)) {
                case LifecycleState::DestroyedVerified: ++destroyed; break;
                case LifecycleState::PendingDestruction: ++pending; break;
                case LifecycleState::Surviving: ++surviving; break;
                default: ++unobservable; break;
                }
            }
            // Control must still be alive for the measurement to be trusted.
            ActorRecord& ctrl = g_state.records[0];
            VerifyRecordInPlace(ctrl, true);
            bool ctrlAlive = (ctrl.verify == ActorRecord::VerifyResult::ResolvedSurviving);
            Output::send<LogLevel::Warning>(STR("[AleNativePoc]: EXTENDED WINDOW +{}s TALLY — destroyed={} pending={} surviving={} unobservable={} controlAlive={} availMem={}MB\n"),
                thresholdSec, destroyed, pending, surviving, unobservable, ctrlAlive ? STR("true") : STR("false"), AvailableMemoryMB());
            // Advance to next window or terminal verdict.
            ++g_state.extendedWindowIdx;
            if (g_state.extendedWindowIdx >= 4) {
                g_state.phase = 17;
                ArmNextStep(kExtendedPollFrames); // immediate: no wait needed
            } else {
                g_state.phase = g_state.phase + 1;
                ArmNextStep(kExtendedPollFrames);
            }
            break;
        }
        case 17: { // Phase 1F terminal verdict: based on the LAST extended window measurement.
            // Re-verify all capture records one final time (authoritative state at +600s).
            for (auto& r : g_state.records)
                if (!r.isControl && r.stage >= kCaptureStageBase) VerifyRecordInPlace(r, true);
            ActorRecord& ctrl = g_state.records[0];
            VerifyRecordInPlace(ctrl, true);
            g_state.controlCalibrated = (ctrl.verify == ActorRecord::VerifyResult::ResolvedSurviving);
            std::vector<ActorRecord> capRecords;
            for (const auto& r : g_state.records)
                if (!r.isControl && r.stage >= kCaptureStageBase) capRecords.push_back(r);
            const CaptureTally t = TallyCaptures();
            Verdict v = FinalVerdict(capRecords, g_state.controlCalibrated);
            const wchar_t* vname = L"INCONCLUSIVE";
            if (v == Verdict::PassZeroOrphan) vname = L"PASS-ZERO-ORPHAN";
            else if (v == Verdict::FailOrphans) vname = L"FAIL-ORPHANS";
            Output::send<LogLevel::Warning>(STR("[AleNativePoc]: E4 PHASE-1F FINAL after extended windows — owned={} destroyed={} pending={} surviving={} unobservable={} controlCalibrated={}\n"),
                t.spawned, t.destroyed, t.pending, t.surviving, t.unobservable, g_state.controlCalibrated ? STR("true") : STR("false"));
            Output::send<LogLevel::Warning>(STR("[AleNativePoc]: ACCEPTANCE VERDICT — {} (E4 + Phase 1F extended measurement windows; zero-orphan criterion requires every capture rig verified destroyed with a calibrated control; E3 generic adjudication logged above)\n"), vname);
            g_state.dormant = true; // experiment complete
            break;
        }
        default:
            break;
        }
    }

    // Native step entry point (raw function pointer per LuaFunction = int(*)(const Lua&)).
    static int NativeStep(const LuaMadeSimple::Lua&) {
        if (g_state.dormant || !g_state.luaReady) return 0;
        RunPhase();
        return 0;
    }

    class AleNativePoc : public RC::CppUserModBase {
    public:
        AleNativePoc() {
            ModVersion = STR("0.6");
            ModName = STR("AleNativePoc");
            ModAuthors = STR("AbyssalEnhanced");
            ModDescription = STR("Native destruction PoC: value-record lifecycle accounting + staged 1/10/100 churn with control calibration + production-equivalent SceneCapture2D lifecycle (E4)");
            Output::send<LogLevel::Warning>(STR("[AleNativePoc]: Init.\n"));
        }

        ~AleNativePoc() override = default;

        auto on_program_start() -> void override {}
        auto on_dll_load(StringViewType dll_name) -> void override {}

        auto on_unreal_init() -> void override {
            // Engine access begins only from game-thread steps; attachment waits for a
            // Lua mod start event (the production AbyssalEnhanced mod is always enabled).
            Output::send<LogLevel::Warning>(STR("[AleNativePoc]: on_unreal_init — awaiting Lua mod start for game-thread attachment\n"));
        }

        // Called when a Lua mod starts; several will, so attachment is idempotent and
        // the first state to arrive carries the experiment (recorded as evidence).
        auto on_lua_start(StringViewType mod_name, LuaMadeSimple::Lua& lua,
                          LuaMadeSimple::Lua& main_lua, LuaMadeSimple::Lua& async_lua,
                          LuaMadeSimple::Lua* hook_lua) -> void override {
            if (g_state.luaReady) return;
            g_state.mainLua = &main_lua;
            main_lua.register_function("__ale_native_poc_step", &NativeStep);
            main_lua.register_function("__ale_native_poc_report_world", &ReportWorld);
            main_lua.register_function("__ale_native_poc_report_capture", &ReportCapture);
            g_state.luaReady = true;
            Output::send<LogLevel::Warning>(STR("[AleNativePoc]: attached to a Lua mod start event; step registered, machine armed\n"));
            ArmNextStep(kStartDelayFrames);
        }

        auto on_lua_stop(StringViewType mod_name, LuaMadeSimple::Lua& lua,
                         LuaMadeSimple::Lua& main_lua, LuaMadeSimple::Lua& async_lua,
                         LuaMadeSimple::Lua* hook_lua) -> void override {
            // Any attached-state stop leaves the machine dormant with the reason recorded
            // (the surviving Lua states keep ExecuteInGameThread available, but re-attaching
            // mid-experiment would confound the lifecycle measurement).
            Output::send<LogLevel::Warning>(STR("[AleNativePoc]: a Lua mod stopped — PoC dormant (recorded, not a silent failure)\n"));
            g_state.dormant = true;
        }

        auto on_update() -> void override {
            // Event-loop thread: deliberately unused for engine work (see header comment).
        }
    };
}

#define MOD_EXPORT __declspec(dllexport)
extern "C" {
    MOD_EXPORT RC::CppUserModBase* start_mod() { return new AleMods::AleNativePoc(); }
    MOD_EXPORT void uninstall_mod(RC::CppUserModBase* mod) { delete mod; }
}