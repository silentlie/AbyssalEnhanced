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
#include <fstream>
#include <cstdlib>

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

    // Phase 1G §4 matrix: ONE binary supports every selectable experiment profile (§10).
    // The CI workflow writes Mods/AleNativePoc/experiment.txt before each fresh game process;
    // the mod parses it at init (LoadExperimentConfig). Absent/unknown file => full
    // regression (profile A), the validated baseline shape — existing behaviour unchanged.
    enum class ExperimentProfile { FullRegression, CaptureOnly, Production, LuaReleased, LuaRetained, NativeRetention };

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
        // Phase 1F item 5: Lua-route comparison experiment state — SUPERSEDED by the
        // Phase 1G §4 profiles below (one binary, selectable entries; the old unused
        // luaRoute* placeholders are gone rather than carried as dead weight).
        // Phase 1G §4: parsed experiment configuration (experiment.txt at init).
        ExperimentProfile profile = ExperimentProfile::FullRegression;
        int cycleCount = kCycleCount;              // per-entry cycle budget (§4 progressive workloads)
        std::wstring scriptsDir;                   // AbyssalEnhanced Scripts dir (E-driver require fallback)
        std::wstring retainCategories = L"all";    // D: reference categories to retain (all|actor,comp,rt)
        // Phase 1G §2: independent observation scheduler (replaces sequential phases 13-16).
        // Frame-based and monotonic-time observations are scheduled INDEPENDENTLY from the
        // final destruction request; neither blocks the other (§2).
        int obsFrameCount = 0;                     // game-thread steps since OBSERVE entry
        bool frame120Done = false;                 // the preserved 120-frame measurement has run
        bool windowMeasured[4] = { false, false, false, false };
        int windowsDone = 0;                       // count of measured time windows
        // Phase 1G §5 E driver: production host cached in _G; working gem once a candidate
        // specimen resolves (empty => render degrades honestly, lifecycle still measured).
        bool prodHostReady = false;
        std::wstring prodGem;
        // Phase 1G §6 D: pre-recovery snapshot for the reclamation comparison.
        std::vector<std::pair<std::wstring, LifecycleState>> preRecoveryStates;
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
    // Phase 1G §4: matrix entry identifier for log/verdict lines (one per fresh process).
    static const wchar_t* ProfileId(ExperimentProfile p) {
        switch (p) {
        case ExperimentProfile::FullRegression: return L"A";
        case ExperimentProfile::CaptureOnly:    return L"Ac";
        case ExperimentProfile::Production:     return L"E";
        case ExperimentProfile::LuaReleased:    return L"B";
        case ExperimentProfile::LuaRetained:    return L"D";
        case ExperimentProfile::NativeRetention:return L"C";
        }
        return L"?";
    }

    static void AbortInconclusive(const wchar_t* reason) {
        Output::send<LogLevel::Warning>(STR("[AleNativePoc]: aborting — {}\n"), reason);
        Output::send<LogLevel::Warning>(STR("[AleNativePoc]: ACCEPTANCE VERDICT — INCONCLUSIVE (evidence unavailable; reason recorded above)\n"));
        // Phase 1G §13: every terminal path emits the per-entry verdict line so CI detects
        // honest early exits quickly instead of polling until its deadline.
        Output::send<LogLevel::Warning>(STR("[AleNativePoc]: ENTRY-VERDICT {} — INCONCLUSIVE\n"), ProfileId(g_state.profile));
        g_state.dormant = true;
    }

    // Phase 1G §4: parse Mods/AleNativePoc/experiment.txt (workflow-written, one per entry).
    // The mod locates itself via GetModuleHandleEx FROM_ADDRESS on a function inside this
    // DLL — cwd-independent — then walks dlls\main.dll -> AleNativePoc -> Mods. Keys are
    // key=value lines; unknown keys and an absent file fall back to the validated default
    // (full regression), logged rather than guessed (§1 evidence culture).
    static void LoadExperimentConfig() {
        HMODULE self = nullptr;
        if (!GetModuleHandleExA(GET_MODULE_HANDLE_EX_FLAG_FROM_ADDRESS | GET_MODULE_HANDLE_EX_FLAG_UNCHANGED_REFCOUNT,
                                reinterpret_cast<LPCSTR>(&LoadExperimentConfig), &self)) {
            Output::send<LogLevel::Warning>(STR("[AleNativePoc]: PROFILE — module handle unavailable; defaulting to full regression (A)\n"));
            return;
        }
        char buf[MAX_PATH]{};
        if (!GetModuleFileNameA(self, buf, MAX_PATH)) {
            Output::send<LogLevel::Warning>(STR("[AleNativePoc]: PROFILE — module path unavailable; defaulting to full regression (A)\n"));
            return;
        }
        const std::string path(buf);
        const std::string marker = "\\dlls\\main.dll";
        const size_t pos = path.find(marker);
        if (pos == std::string::npos) {
            Output::send<LogLevel::Warning>(STR("[AleNativePoc]: PROFILE — unexpected module path {}; defaulting to full regression (A)\n"),
                std::wstring(path.begin(), path.end()));
            return;
        }
        // ...\ue4ss\Mods\AleNativePoc\dlls\main.dll -> mod dir + mods root. experiment.txt
        // lives INSIDE the mod dir (workflow writes it there); scripts_dir defaults to the
        // sibling AbyssalEnhanced\Scripts (overridable by an explicit key).
        const std::string modDir = path.substr(0, pos);
        const std::string suffix = "\\AleNativePoc";
        if (modDir.size() <= suffix.size() || modDir.compare(modDir.size() - suffix.size(), suffix.size(), suffix) != 0) {
            Output::send<LogLevel::Warning>(STR("[AleNativePoc]: PROFILE — unexpected module path {}; defaulting to full regression (A)\n"),
                std::wstring(path.begin(), path.end()));
            return;
        }
        const std::string modsRoot = modDir.substr(0, modDir.size() - suffix.size());
        g_state.scriptsDir = std::wstring(modsRoot.begin(), modsRoot.end()) + L"\\AbyssalEnhanced\\Scripts";
        const std::string expPath = modDir + "\\experiment.txt";
        std::ifstream f(expPath);
        if (!f.is_open()) {
            Output::send<LogLevel::Warning>(STR("[AleNativePoc]: PROFILE — no experiment.txt at {}; full regression (A), cycles={}\n"),
                std::wstring(expPath.begin(), expPath.end()), kCycleCount);
            return;
        }
        std::string line;
        while (std::getline(f, line)) {
            const size_t eq = line.find('=');
            if (eq == std::string::npos) continue;
            const std::string key = line.substr(0, eq);
            std::string val = line.substr(eq + 1);
            // trim trailing CR/whitespace (workflow may write CRLF)
            while (!val.empty() && (val.back() == '\r' || val.back() == ' ' || val.back() == '\t')) val.pop_back();
            if (key == "profile") {
                if (val == "A" || val == "FULL") g_state.profile = ExperimentProfile::FullRegression;
                else if (val == "Ac") g_state.profile = ExperimentProfile::CaptureOnly;
                else if (val == "E")  g_state.profile = ExperimentProfile::Production;
                else if (val == "B")  g_state.profile = ExperimentProfile::LuaReleased;
                else if (val == "D")  g_state.profile = ExperimentProfile::LuaRetained;
                else if (val == "C")  g_state.profile = ExperimentProfile::NativeRetention;
                else Output::send<LogLevel::Warning>(STR("[AleNativePoc]: PROFILE — unknown profile '{}'; defaulting to full regression (A)\n"),
                    std::wstring(val.begin(), val.end()));
            } else if (key == "retain") {
                g_state.retainCategories = std::wstring(val.begin(), val.end());
            } else if (key == "scripts_dir") {
                g_state.scriptsDir = std::wstring(val.begin(), val.end());
            } else if (key == "cycles") {
                const int n = atoi(val.c_str());
                if (n > 0 && n <= kCycleCount) g_state.cycleCount = n;
                else Output::send<LogLevel::Warning>(STR("[AleNativePoc]: PROFILE — cycles '{}' out of range (1..{}); keeping {}\n"),
                    std::wstring(val.begin(), val.end()), kCycleCount, kCycleCount);
            }
        }
        Output::send<LogLevel::Warning>(STR("[AleNativePoc]: PROFILE — entry={} cycles={} retain={} scripts_dir={}\n"),
            ProfileId(g_state.profile), g_state.cycleCount,
            std::wstring(g_state.retainCategories.begin(), g_state.retainCategories.end()),
            std::wstring(g_state.scriptsDir.begin(), g_state.scriptsDir.end()));
    }

    // Phase 1G §2: one observation point — forced re-verification of every capture record
    // plus the control, with the tally. scheduledSec < 0 marks the preserved frame-based
    // measurement; >= 0 a monotonic-time window (scheduled vs actual logged per §2).
    static void MeasureObservation(const wchar_t* label, long long scheduledSec, long long actualSec) {
        if (scheduledSec >= 0) {
            Output::send<LogLevel::Warning>(STR("[AleNativePoc]: OBSERVATION {} — scheduled=+{}s actual={}s since final destroy request\n"),
                label, scheduledSec, actualSec);
        } else {
            Output::send<LogLevel::Warning>(STR("[AleNativePoc]: OBSERVATION {} — frames=120 actual={}s since final destroy request (original measurement preserved)\n"),
                label, actualSec);
        }
        int destroyed = 0, pending = 0, surviving = 0, unobservable = 0;
        for (auto& r : g_state.records) {
            if (r.isControl || r.stage < kCaptureStageBase) continue;
            VerifyRecordInPlace(r, true); // forced: fresh evidence at this observation point
            switch (Classify(r)) {
            case LifecycleState::DestroyedVerified: ++destroyed; break;
            case LifecycleState::PendingDestruction: ++pending; break;
            case LifecycleState::Surviving: ++surviving; break;
            default: ++unobservable; break;
            }
        }
        ActorRecord& ctrl = g_state.records[0];
        VerifyRecordInPlace(ctrl, true);
        const bool ctrlAlive = (ctrl.verify == ActorRecord::VerifyResult::ResolvedSurviving);
        Output::send<LogLevel::Warning>(STR("[AleNativePoc]: OBSERVATION {} TALLY — destroyed={} pending={} surviving={} unobservable={} controlAlive={} modOwnedLive={} availMem={}MB\n"),
            label, destroyed, pending, surviving, unobservable, ctrlAlive ? STR("true") : STR("false"), ModOwnedLive(), AvailableMemoryMB());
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

    // ---- Phase 1G §4-§6: matrix-entry drivers (E production path, B/D Lua isolation) ----
    // All snippets are ASCII-only (execute_string's narrow overload), pcall-wrapped per
    // engine call, and report marker-delimited payloads through __ale_native_poc_report_prod.
    // Reasons travel in payloads instead of guesses (§1 evidence culture).

    static std::string Narrow(const std::wstring& w) { return std::string(w.begin(), w.end()); }
    // fmt mixes character types only within one context; Output::send formats wide, so
    // narrow payload fields convert before formatting (C2338 evidence, existing convention).
    static std::wstring W(const std::string& s) { return std::wstring(s.begin(), s.end()); }

    // E entry init: resolve the REAL ale_preview_host module (require ladder), instantiate
    // a host, probe catalog mineral specimens for a resolvable MI_ material. The ladder is
    // recorded: plain require (attached state IS AbyssalEnhanced's) -> package.path
    // augmentation with the mod's Scripts dir -> loadfile of the absolute path. Whichever
    // route works is logged; none working aborts with the recorded reason.
    static std::string BuildProductionInitSnippet() {
        const std::string sd = Narrow(g_state.scriptsDir);
        std::string s;
        s += "local ok, payload = pcall(function()\n";
        s += "  local M, route = nil, 'none'\n";
        s += "  local function usable(v) return type(v) == 'table' and type(v.new) == 'function' end\n";
        s += "  local o, v = pcall(require, 'ale_preview_host')\n";
        s += "  if o and usable(v) then M = v; route = 'require' end\n";
        s += "  if not M then\n";
        s += "    route = 'path-augment'\n";
        s += "    package.path = package.path .. ';" + sd + "/?.lua'\n";
        s += "    o, v = pcall(require, 'ale_preview_host')\n";
        s += "    if o and usable(v) then M = v end\n";
        s += "  end\n";
        s += "  if not M then\n";
        s += "    route = 'loadfile'\n";
        s += "    local f = loadfile('" + sd + "/ale_preview_host.lua')\n";
        s += "    if f then o, v = pcall(f); if o and usable(v) then M = v end end\n";
        s += "  end\n";
        s += "  if not M then return 'ERR:host module unresolvable (routes tried: require, path-augment, loadfile)' end\n";
        s += "  local H = M.new()\n";
        s += "  if type(H.create_preview) ~= 'function' or type(H.release) ~= 'function' or type(H.render3d) ~= 'function' then\n";
        s += "    return 'ERR:host API incomplete (create_preview/render3d/release missing)'\n";
        s += "  end\n";
        s += "  _G.__ale_poc_ehost = H\n";
        // Specimen probe: first catalog mineral whose MI_ material resolves through the
        // SAME surfaces production uses (findObject -> loadAsset). No candidate => empty
        // gem => render degrades honestly; the capture lifecycle is still measured.
        s += "  local function findObj(p)\n";
        s += "    if type(StaticFindObject) ~= 'function' then return nil end\n";
        s += "    local o2, v2 = pcall(function() return StaticFindObject(p) end)\n";
        s += "    if o2 and v2 then return v2 end\n";
        s += "    if type(LoadAsset) == 'function' then\n";
        s += "      local o3, v3 = pcall(function() return LoadAsset(p) end)\n";
        s += "      if o3 and v3 then return v3 end\n";
        s += "    end\n";
        s += "    return nil\n";
        s += "  end\n";
        s += "  local candidates = { 'Amethyst', 'Diamond', 'Emerald', 'Ruby', 'Sapphire', 'Garnet', 'Aquamarine', 'Citrine', 'Agate', 'Spinel' }\n";
        s += "  local gem = ''\n";
        s += "  for _, g in ipairs(candidates) do\n";
        s += "    local base = 'MI_' .. g\n";
        s += "    local path = '/Game/AGCMC/OreAndGem/Material/' .. base .. '.' .. base\n";
        s += "    if findObj(path) then gem = g break end\n";
        s += "  end\n";
        s += "  local st = H.stats()\n";
        s += "  return 'OK|route=' .. route .. '|gem=' .. gem .. '|created=' .. tostring(st.created) .. '|poolingEnabled=' .. tostring(st.poolingEnabled)\n";
        s += "end)\n";
        s += "__ale_native_poc_report_prod(ok and ('EINIT|' .. payload) or ('ERR:snippet raised: ' .. tostring(payload)))\n";
        return s;
    }

    // E cycle claim: the REAL production create_preview + render3d on one diagnostic slot
    // id. Production live previews stay disabled — this is a diagnostic-only entry point
    // driving the actual release implementation (§5), not an approximation of it. Reports
    // stable capture actor / component / render-target identities plus host counters.
    static std::string BuildProductionClaimSnippet(const std::wstring& gemW) {
        const std::string gem = Narrow(gemW);
        std::string s;
        s += "local ok, payload = pcall(function()\n";
        s += "  local H = _G.__ale_poc_ehost\n";
        s += "  if not H then return 'ERR:host not initialised' end\n";
        s += "  local id = 'poc-slot'\n";
        s += "  if H.slots[id] then return 'ERR:slot already live before claim (release step failed?)' end\n";
        s += "  local stBefore = H.stats()\n";
        // Dot calls — H methods are closure-bound (function H.create_preview(id), no self);
        // colon calls would pass H itself as the id argument (production caller ale_preview.lua:41).
        s += "  local okc, errc = H.create_preview(id)\n";
        s += "  if not okc then return 'ERR:create_preview failed: ' .. tostring(errc) end\n";
        s += "  local slot = H.slots[id]\n";
        s += "  if not slot then return 'ERR:slot missing after create_preview' end\n";
        s += "  local function fullName(o) local o2, v = pcall(function() return o:GetFullName() end); return o2 and tostring(v) or 'unresolved' end\n";
        s += "  local function pureName(n) local pure = n for tok in string.gmatch(pure, '%S+') do if string.sub(tok, 1, 1) == '/' then pure = tok break end end return pure end\n";
        s += "  local an = pureName(fullName(slot.captureActor))\n";
        s += "  local renderStatus\n";
        s += "  if '" + gem + "' ~= '' then\n";
        s += "    local okr, errr = H.render3d({ slot = id, specimen = { gem = '" + gem + "' } })\n";
        s += "    renderStatus = okr and 'ok' or ('degraded:' .. tostring(errr))\n";
        s += "  else\n";
        s += "    renderStatus = 'degraded:no-specimen-resolved'\n";
        s += "  end\n";
        s += "  local stAfter = H.stats()\n";
        s += "  local adopt = stAfter.adoptLog[#stAfter.adoptLog]\n";
        s += "  return 'OK|actor=' .. an .. '|comp=' .. pureName(fullName(slot.capture)) .. '|rt=' .. pureName(fullName(slot.renderTarget))\n";
        s += "    .. '|render=' .. renderStatus .. '|created=' .. stAfter.created .. '|pooledBefore=' .. stBefore.pooled\n";
        s += "    .. '|pooledAfter=' .. stAfter.pooled .. '|rigSpawns=' .. stAfter.rigSpawns .. '|live=' .. stAfter.live\n";
        s += "    .. '|adoptSource=' .. tostring(adopt and adopt.source or 'none') .. '|respawned=' .. tostring(adopt and adopt.respawned)\n";
        s += "end)\n";
        s += "__ale_native_poc_report_prod(ok and ('ECLAIM|' .. payload) or ('ERR:snippet raised: ' .. tostring(payload)))\n";
        return s;
    }

    // E cycle release: the REAL H.release — the production release implementation under
    // investigation (§3/§5). Reports the host's own lastReleaseDiag snapshot (validity,
    // destruction flags, pending-kill, world/level membership, surfaces used), pool
    // membership before/after, and spawn-counter deltas. The native side re-resolves the
    // actor independently right after — the request evidence is Lua's, verification is not.
    static std::string BuildProductionReleaseSnippet() {
        std::string s;
        s += "local ok, payload = pcall(function()\n";
        s += "  local H = _G.__ale_poc_ehost\n";
        s += "  if not H then return 'ERR:host not initialised' end\n";
        s += "  local id = 'poc-slot'\n";
        s += "  local slot = H.slots[id]\n";
        s += "  local actorName = ''\n";
        s += "  if slot then\n";
        s += "    local function fullName(o) local o2, v = pcall(function() return o:GetFullName() end); return o2 and tostring(v) or '' end\n";
        s += "    local n = fullName(slot.captureActor)\n";
        s += "    for tok in string.gmatch(n, '%S+') do if string.sub(tok, 1, 1) == '/' then actorName = tok break end end\n";
        s += "    if actorName == '' then actorName = n end\n";
        s += "  end\n";
        s += "  local stBefore = H.stats()\n";
        s += "  local rerr = H.release(id)\n"; // dot call — closure-bound method (no self)
        s += "  local stAfter = H.stats()\n";
        s += "  local diag = H.lastReleaseDiag or {}\n";
        s += "  local function dget(k) local v = diag[k]; return v == nil and 'nil' or tostring(v) end\n";
        s += "  return 'OK|actor=' .. actorName .. '|releaseResult=' .. tostring(rerr)\n";
        s += "    .. '|validAfterDestroy=' .. dget('validAfterDestroy') .. '|isValid=' .. dget('isValid')\n";
        s += "    .. '|beginDestroyed=' .. dget('beginDestroyed') .. '|finishDestroyed=' .. dget('finishDestroyed')\n";
        s += "    .. '|pendingKillInternal=' .. dget('pendingKillInternal') .. '|hasWorld=' .. dget('hasWorld') .. '|hasLevel=' .. dget('hasLevel')\n";
        s += "    .. '|surfaceUsed=' .. dget('surfaceUsed') .. '|hiddenReadback=' .. dget('hiddenReadback')\n";
        s += "    .. '|pooledBefore=' .. stBefore.pooled .. '|pooledAfter=' .. stAfter.pooled\n";
        s += "    .. '|rigSpawnsBefore=' .. stBefore.rigSpawns .. '|rigSpawnsAfter=' .. stAfter.rigSpawns\n";
        s += "    .. '|created=' .. stAfter.created .. '|degraded=' .. stAfter.degraded .. '|live=' .. stAfter.live\n";
        s += "end)\n";
        s += "__ale_native_poc_report_prod(ok and ('ERELSE|' .. payload) or ('ERR:snippet raised: ' .. tostring(payload)))\n";
        return s;
    }

    // B/D destroy ladder: IDENTICAL Lua destruction calls in both experiments (§6). The
    // production DESTROY_SURFACES order (K2_DestroyActor -> DestroyActor -> Destroy, plus
    // the SetLifeSpan(0.05) deferred-arming fallback) with a per-surface read-back so the
    // evidence names which surface actually answered (§6) instead of assuming it.
    static std::string BuildLuaDestroySnippet(const std::wstring& nameW) {
        const std::string name = Narrow(nameW);
        std::string s;
        s += "local ok, payload = pcall(function()\n";
        s += "  local name = '" + name + "'\n";
        s += "  if type(StaticFindObject) ~= 'function' then return 'ERR:StaticFindObject unavailable' end\n";
        s += "  local o, actor = pcall(function() return StaticFindObject(name) end)\n";
        s += "  if not o or not actor then return 'ERR:actor does not resolve before destroy request: ' .. name end\n";
        s += "  local function flag(f) local o2, v2 = pcall(function() return actor:HasAnyFlags(f) end); return (o2 and v2) and 'true' or 'false' end\n";
        s += "  local surfaces = { 'K2_DestroyActor', 'DestroyActor', 'Destroy' }\n";
        s += "  local tried, firstErr, responded = {}, nil, 'none'\n";
        s += "  for _, surf in ipairs(surfaces) do\n";
        s += "    local mok, m = pcall(function() return actor[surf] end)\n";
        s += "    tried[#tried + 1] = surf .. '=' .. (mok and type(m) or 'err')\n";
        s += "    if mok and type(m) == 'function' then\n";
        s += "      local cok, cerr = pcall(function() actor[surf](actor) end)\n";
        s += "      if not cok and firstErr == nil then firstErr = tostring(cerr) end\n";
        s += "      local beginD = flag(0x8000); local finishD = flag(0x10000)\n";
        s += "      local pok, pv = pcall(function() return actor:HasAnyInternalFlags(0x20000000) end)\n";
        s += "      local pend = pok and tostring(pv) or 'err'\n";
        s += "      local validNow = 'true'\n";
        s += "      local vok, vv = pcall(function() return actor:IsValid() end)\n";
        s += "      if vok then validNow = tostring(vv) end\n";
        s += "      local signal = (beginD == 'true') or (finishD == 'true') or (pend == 'true') or (validNow == 'false')\n";
        s += "      tried[#tried + 1] = surf .. ':after[begin=' .. beginD .. ',finish=' .. finishD .. ',pendingKill=' .. pend .. ',valid=' .. validNow .. ']'\n";
        s += "      if signal and responded == 'none' then responded = surf end\n";
        s += "      if signal then break end\n";
        s += "    end\n";
        s += "  end\n";
        s += "  local lsState = 'not-tried'\n";
        s += "  if responded == 'none' then\n";
        s += "    local lok, lv = pcall(function() return actor.SetLifeSpan end)\n";
        s += "    if lok and type(lv) == 'function' then\n";
        s += "      local cok, cerr = pcall(function() return actor:SetLifeSpan(0.05) end)\n";
        s += "      tried[#tried + 1] = 'SetLifeSpan=' .. (cok and 'called' or ('err:' .. tostring(cerr)))\n";
        s += "      lsState = cok and 'scheduled' or 'schedule-failed'\n";
        s += "    else\n";
        s += "      tried[#tried + 1] = 'SetLifeSpan=unavailable'\n";
        s += "      lsState = 'no-method'\n";
        s += "    end\n";
        s += "  end\n";
        s += "  return 'OK|name=' .. name .. '|responded=' .. responded .. '|surfaces=' .. table.concat(tried, ',') .. '|firstError=' .. tostring(firstErr or 'none') .. '|lifespan=' .. lsState\n";
        s += "end)\n";
        s += "__ale_native_poc_report_prod(ok and ('LDESTROY|' .. payload) or ('ERR:snippet raised: ' .. tostring(payload)))\n";
        return s;
    }

    // D retention policy: deliberately stash the documented reference categories (actor /
    // component / render-target proxies + recorded names — the slot-structure analogue) in
    // a module-scope table. Categories are filterable (retain=actor,comp,rt) so a differing
    // D-vs-B outcome can be isolated per category with independent runs (§6). Instrumentation
    // otherwise stays name-only: nothing else in this mod holds a strong reference.
    static std::string BuildRetainSnippet(const std::wstring& nameW, const std::wstring& catsW) {
        const std::string name = Narrow(nameW);
        const std::string cats = Narrow(catsW);
        std::string s;
        s += "local ok, payload = pcall(function()\n";
        s += "  local name = '" + name + "'\n";
        s += "  local cats = '" + cats + "'\n";
        s += "  if type(StaticFindObject) ~= 'function' then return 'ERR:StaticFindObject unavailable' end\n";
        s += "  local function want(c) return cats == 'all' or string.find(',' .. cats .. ',', ',' .. c .. ',', 1, true) ~= nil end\n";
        s += "  local function resolve(p) local o, v = pcall(function() return StaticFindObject(p) end); return (o and v) or nil end\n";
        s += "  local actor = resolve(name)\n";
        s += "  if not actor then return 'ERR:actor does not resolve for retention: ' .. name end\n";
        s += "  _G.__ale_poc_retained = _G.__ale_poc_retained or {}\n";
        s += "  local entry = { names = { name } }\n";
        s += "  local held = {}\n";
        s += "  if want('actor') then entry.actor = actor; held[#held + 1] = 'actor' end\n";
        // component via the production attachCapture order: owned property -> class lookup.
        s += "  local comp = nil\n";
        s += "  local o1, v1 = pcall(function() return actor.SceneCaptureComponent2D end)\n";
        s += "  if o1 and v1 then comp = v1 end\n";
        s += "  if not comp then\n";
        s += "    local scCls = resolve('/Script/Engine.SceneCaptureComponent2D')\n";
        s += "    if scCls then local o2, v2 = pcall(function() return actor:GetComponentByClass(scCls) end); if o2 and v2 then comp = v2 end end\n";
        s += "  end\n";
        s += "  if comp and want('comp') then entry.comp = comp; held[#held + 1] = 'comp' end\n";
        s += "  local rt = nil\n";
        s += "  if comp then local o3, v3 = pcall(function() return comp.TextureTarget end); if o3 and v3 then rt = v3 end end\n";
        s += "  if rt and want('rt') then entry.rt = rt; held[#held + 1] = 'rt' end\n";
        s += "  _G.__ale_poc_retained[name] = entry\n";
        s += "  return 'OK|name=' .. name .. '|held=' .. table.concat(held, ',')\n";
        s += "end)\n";
        s += "__ale_native_poc_report_prod(ok and ('RETAIN|' .. payload) or ('ERR:snippet raised: ' .. tostring(payload)))\n";
        return s;
    }

    // D recovery phase (§6): release the deliberately retained references category by
    // category (operations recorded), drop the holding table, then let the settle window
    // measure whether the surviving objects become reclaimable. Lua GC and UE GC are not
    // assumed equivalent — the re-measurement is the evidence (§6).
    static std::string BuildRecoverySnippet() {
        std::string s;
        s += "local ok, payload = pcall(function()\n";
        s += "  local retained = _G.__ale_poc_retained\n";
        s += "  if type(retained) ~= 'table' then return 'ERR:no retained table present (nothing was retained?)' end\n";
        s += "  local released, n = {}, 0\n";
        s += "  for name, entry in pairs(retained) do\n";
        s += "    for _, cat in ipairs({ 'actor', 'comp', 'rt' }) do\n";
        s += "      if entry[cat] ~= nil then entry[cat] = nil; released[#released + 1] = name .. ':' .. cat end\n";
        s += "    end\n";
        s += "    entry.names = nil\n";
        s += "    n = n + 1\n";
        s += "  end\n";
        s += "  _G.__ale_poc_retained = nil\n";
        s += "  return 'OK|released=' .. table.concat(released, ',') .. '|entries=' .. n\n";
        s += "end)\n";
        s += "__ale_native_poc_report_prod(ok and ('RECOVERY|' .. payload) or ('ERR:snippet raised: ' .. tostring(payload)))\n";
        return s;
    }

    // Production-driver report router (E/B/D payloads). Prefixes route each shape; any ERR
    // aborts with the recorded reason (§1: capability gaps travel as artifacts). Request
    // evidence is stamped from the Lua-side read-backs; native re-resolution snapshots run
    // independently so a Lua-side claim is never mistaken for verified destruction.
    static int ReportProd(const LuaMadeSimple::Lua& lua) {
        if (!lua.is_string()) {
            Output::send<LogLevel::Warning>(STR("[AleNativePoc]: prod report FAILED — payload is not a string (reason recorded)\n"));
            AbortInconclusive(L"prod report payload is not a string");
            return 0;
        }
        const std::string payload(lua.get_string());
        const std::wstring wraw(payload.begin(), payload.end());
        Output::send<LogLevel::Warning>(STR("[AleNativePoc]: prod report raw payload: {}\n"), wraw);
        auto field = [&payload](const char* key) -> std::string {
            const std::string needle(std::string(key) + "=");
            const size_t p = payload.find(needle);
            if (p == std::string::npos) return std::string();
            const size_t s = p + needle.size();
            const size_t e = payload.find('|', s);
            return payload.substr(s, (e == std::string::npos) ? std::string::npos : e - s);
        };
        const size_t errPos = payload.find("ERR:");
        if (errPos != std::string::npos) {
            const std::wstring wreason(payload.begin(), payload.end());
            Output::send<LogLevel::Warning>(STR("[AleNativePoc]: production driver FAILED — reason recorded: {}\n"), wreason);
            AbortInconclusive(L"production driver reported an error (reason recorded above)");
            return 0;
        }
        if (payload.rfind("EINIT|OK|", 0) == 0) {
            g_state.prodGem = std::wstring(field("gem").begin(), field("gem").end());
            g_state.prodHostReady = true;
            Output::send<LogLevel::Warning>(STR("[AleNativePoc]: E-driver host ready — route={} gem='{}' (empty gem => render degrades honestly; capture lifecycle still measured)\n"),
                std::wstring(field("route").begin(), field("route").end()), g_state.prodGem);
            return 0;
        }
        if (payload.rfind("ECLAIM|OK|", 0) == 0) {
            ActorRecord rec;
            rec.fullName = std::wstring(field("actor").begin(), field("actor").end());
            rec.stage = kCaptureStageBase + g_state.captureDone; // same capture-stage encoding as A/Ac
            rec.spawnSucceeded = true;
            g_state.records.push_back(rec);
            Output::send<LogLevel::Warning>(STR("[AleNativePoc]: PRODUCTION claim cycle {} — actor={} comp={} rt={} render={} created={} pooledBefore={} pooledAfter={} rigSpawns={} live={} adoptSource={} respawned={}\n"),
                g_state.captureDone, rec.fullName,
                W(field("comp")), W(field("rt")), W(field("render")),
                W(field("created")), W(field("pooledBefore")), W(field("pooledAfter")), W(field("rigSpawns")), W(field("live")),
                W(field("adoptSource")), W(field("respawned")));
            return 0;
        }
        if (payload.rfind("ERELSE|OK|", 0) == 0) {
            const std::wstring name(field("actor").begin(), field("actor").end());
            // Independent native snapshot right after the production release: does the
            // released capture still resolve? Stamped separately from Lua's read-backs.
            AActor* fresh = ResolveByName(name);
            const bool luaAliveAtRequest = (field("validAfterDestroy") == "true");
            for (auto& r : g_state.records) {
                if (r.fullName != name || r.destroyRequested) continue;
                r.destroyRequested = true;               // H.release delivered the request (Lua evidence)
                r.resolvedAtRequest = luaAliveAtRequest || (fresh != nullptr);
                Output::send<LogLevel::Warning>(STR("[AleNativePoc]: PRODUCTION release — name={} releaseResult='{}' validAfterDestroy={} isValid={} beginDestroyed={} finishDestroyed={} pendingKill={} hasWorld={} hasLevel={} pooledBefore={} pooledAfter={} rigSpawnsDelta={} nativeResolveNow={}\n"),
                    name, W(field("releaseResult")),
                    W(field("validAfterDestroy")), W(field("isValid")),
                    W(field("beginDestroyed")), W(field("finishDestroyed")),
                    W(field("pendingKillInternal")), W(field("hasWorld")), W(field("hasLevel")),
                    W(field("pooledBefore")), W(field("pooledAfter")),
                    W(std::to_string(atoi(field("rigSpawnsAfter").c_str()) - atoi(field("rigSpawnsBefore").c_str()))),
                    fresh ? STR("resolves") : STR("does-not-resolve"));
                break;
            }
            return 0;
        }
        if (payload.rfind("LDESTROY|OK|", 0) == 0) {
            const std::wstring name(field("name").begin(), field("name").end());
            for (auto& r : g_state.records) {
                if (r.fullName != name || r.destroyRequested) continue;
                r.destroyRequested = true;   // the ladder ran on a resolved actor: request delivered
                r.resolvedAtRequest = true;
                Output::send<LogLevel::Warning>(STR("[AleNativePoc]: LUA-DESTROY — name={} responded={} firstError={} lifespan={} surfaces={}\n"),
                    name, std::wstring(field("responded").begin(), field("responded").end()),
                    std::wstring(field("firstError").begin(), field("firstError").end()),
                    std::wstring(field("lifespan").begin(), field("lifespan").end()),
                    std::wstring(field("surfaces").begin(), field("surfaces").end()));
                break;
            }
            return 0;
        }
        if (payload.rfind("RETAIN|OK|", 0) == 0) {
            Output::send<LogLevel::Warning>(STR("[AleNativePoc]: RETENTION — name={} held categories={} (deliberate; the recovery phase releases them)\n"),
                std::wstring(field("name").begin(), field("name").end()),
                std::wstring(field("held").begin(), field("held").end()));
            return 0;
        }
        if (payload.rfind("RECOVERY|OK|", 0) == 0) {
            Output::send<LogLevel::Warning>(STR("[AleNativePoc]: RECOVERY — released references: {} (entries={})\n"),
                W(field("released")), W(field("entries")));
            return 0;
        }
        Output::send<LogLevel::Warning>(STR("[AleNativePoc]: prod report FAILED — unknown payload shape (reason recorded)\n"));
        AbortInconclusive(L"unknown production-driver payload shape");
        return 0;
    }

    // E cycle loop: claim+render -> settle -> REAL H.release -> settle, cumulative 1/10/100
    // gates with control re-calibration and the escalation guard (invalid measurement stops
    // accumulation rather than fabricating a verdict). Mirrors RunCaptureStep's shape.
    static void RunProductionStep() {
        if (!g_state.world) {
            Output::send<LogLevel::Warning>(STR("[AleNativePoc]: world unavailable mid-production-cycle — aborting (bootstrap evidence recorded above)\n"));
            AbortInconclusive(L"world unavailable mid-production-cycle");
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
            if (g_state.captureStage >= 3 || g_state.captureDone >= g_state.cycleCount) {
                g_state.phase = 12;
                ArmNextStep(kFinalSettleFrames);
                return;
            }
            g_state.cyclePhase = 0;
            ArmNextStep(kCycleSettleFrames);
            return;
        }
        if (g_state.cyclePhase == 0) {
            if (!g_state.prodHostReady) {
                AbortInconclusive(L"production host not initialised before claim step");
                return;
            }
            const size_t before = g_state.records.size();
            g_state.mainLua->execute_string(BuildProductionClaimSnippet(g_state.prodGem));
            if (g_state.dormant) return; // failure already logged with reason
            if (g_state.records.size() == before) {
                AbortInconclusive(L"production claim snippet registered no record");
                return;
            }
            ++g_state.captureDone;
            g_state.pendingRecordIdx = static_cast<int>(g_state.records.size()) - 1;
            g_state.cyclePhase = 1;
            ArmNextStep(kCycleSettleFrames);
            return;
        }
        // cyclePhase == 1: the REAL production release. Native bookkeeping happens in
        // ReportProd (ERELSE): request evidence + independent re-resolution snapshot.
        g_state.mainLua->execute_string(BuildProductionReleaseSnippet());
        if (g_state.dormant) return;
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

    // B/D cycle loop: raw production-shaped rig spawn -> settle -> IDENTICAL Lua destroy
    // ladder -> (D only) deliberate retention -> stage gates. The ONLY difference between
    // B and D is the reference policy after the destroy request (§6).
    static void RunLuaDestroyStep() {
        if (!g_state.world) {
            Output::send<LogLevel::Warning>(STR("[AleNativePoc]: world unavailable mid-lua-destroy — aborting (bootstrap evidence recorded above)\n"));
            AbortInconclusive(L"world unavailable mid-lua-destroy");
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
            if (g_state.captureStage >= 3 || g_state.captureDone >= g_state.cycleCount) {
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
        if (g_state.cyclePhase == 1) {
            // IDENTICAL Lua destruction calls in B and D (§6): ladder + read-backs.
            ActorRecord& rec = g_state.records[g_state.pendingRecordIdx];
            g_state.mainLua->execute_string(BuildLuaDestroySnippet(rec.fullName));
            if (g_state.dormant) return;
            if (g_state.profile == ExperimentProfile::LuaRetained) {
                g_state.cyclePhase = 2; // D: deliberate retention follows the destroy request
                ArmNextStep(kCycleSettleFrames);
                return;
            }
            g_state.pendingRecordIdx = -1;
            g_state.cyclePhase = 0;
        } else {
            // cyclePhase == 2 (D only): stash the documented reference categories.
            ActorRecord& rec = g_state.records[g_state.pendingRecordIdx];
            g_state.mainLua->execute_string(BuildRetainSnippet(rec.fullName, g_state.retainCategories));
            if (g_state.dormant) return;
            g_state.pendingRecordIdx = -1;
            g_state.cyclePhase = 0;
        }
        if (g_state.captureStage >= 2 && g_state.captureDone >= kCaptureTargets[2] && !g_state.finalDestroyRecorded) {
            g_state.finalDestroyTime = std::chrono::steady_clock::now();
            g_state.finalDestroyRecorded = true;
        }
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
            // Phase 1G §4: dispatch by profile. Each matrix entry is a fresh process with its
            // own experiment.txt; unrelated validated stages are skipped (§10), never silently.
            switch (g_state.profile) {
            case ExperimentProfile::NativeRetention: {
                // Entry C (§7): capability investigation recorded at init — no supported
                // strong-reference mechanism exists in the pinned UE4SS/UEPseudo. Raw-pointer
                // retention must NOT be misrepresented as a strong GC reference (§7).
                Output::send<LogLevel::Warning>(STR("[AleNativePoc]: ENTRY C capability findings — FField.hpp FReferenceCollector is a void* stub explicitly marked uncallable; UObject exposes no AddReferencedObject/AddToRoot/ref-counter surface; AActor exposes only K2_DestroyActor; a held raw pointer is not traced by engine GC and is not equivalent to a strong reference\n"));
                Output::send<LogLevel::Warning>(STR("[AleNativePoc]: ENTRY-VERDICT C — UNSUPPORTED (no supported native strong-reference mechanism in pinned UE4SS 30afe5ff / UEPseudo 6f8683f; §7 requires recording this rather than misrepresenting raw-pointer retention)\n"));
                g_state.dormant = true;
                break;
            }
            case ExperimentProfile::CaptureOnly:
                Output::send<LogLevel::Warning>(STR("[AleNativePoc]: PROFILE Ac — generic E3 skipped per §10 (validated in baseline run 51276202063; generic destruction path unchanged since); capture lifecycle runs under the §2 independent scheduler\n"));
                g_state.phase = 10;
                ArmNextStep(kSettleFrames);
                break;
            case ExperimentProfile::Production:
                Output::send<LogLevel::Warning>(STR("[AleNativePoc]: PROFILE E — actual production release path (ale_preview_host create_preview/render3d/release) via a diagnostic-only entry point; production live previews remain disabled (§5)\n"));
                g_state.phase = 20;
                ArmNextStep(kSettleFrames);
                break;
            case ExperimentProfile::LuaReleased:
            case ExperimentProfile::LuaRetained:
                Output::send<LogLevel::Warning>(STR("[AleNativePoc]: PROFILE {} — IDENTICAL Lua destroy ladder with {} reference policy (§6)\n"),
                    ProfileId(g_state.profile),
                    g_state.profile == ExperimentProfile::LuaReleased ? STR("released") : STR("retained"));
                g_state.phase = 30;
                ArmNextStep(kSettleFrames);
                break;
            default: // FullRegression — validated baseline flow, unchanged.
                g_state.phase = 3;
                ArmNextStep(kCycleSettleFrames);
                break;
            }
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
        case 12: { // Capture churn complete or escalation stopped: enter the independent observer.
            // Phase 1G §2: the old sequential phases 13-16 are REPLACED by one observation
            // scheduler — frame-based and monotonic-time observations are scheduled
            // independently from the final destruction request; neither blocks the other.
            Output::send<LogLevel::Warning>(STR("[AleNativePoc]: capture lifecycle complete ({} cycles) — entering §2 independent observation scheduler (frame-based 120-frame measurement + monotonic +60/+120/+300/+600s windows, scheduled independently from the final destroy request)\n"),
                g_state.captureDone);
            g_state.obsFrameCount = 0;
            g_state.frame120Done = false;
            g_state.windowsDone = 0;
            for (int w = 0; w < 4; ++w) g_state.windowMeasured[w] = false;
            if (!g_state.finalDestroyRecorded) {
                // Abort path: no timestamp => windows impossible; verdict proceeds from current state.
                Output::send<LogLevel::Warning>(STR("[AleNativePoc]: no final-destroy timestamp recorded — observation windows impossible; proceeding to verdict from current state\n"));
                g_state.phase = (g_state.profile == ExperimentProfile::LuaRetained) ? 40 : 17;
                ArmNextStep(kExtendedPollFrames);
                break;
            }
            g_state.phase = 13;
            ArmNextStep(kExtendedPollFrames);
            break;
        }
        case 13: { // Phase 1G §2: independent observation scheduler. Every step checks BOTH
            // the frame-based milestone and all time windows; each fires on its own schedule.
            // Elapsed time counts from the FINAL destruction request (§2). Missed windows are
            // reported explicitly, never silently absorbed.
            ++g_state.obsFrameCount;
            const long long elapsedSec = std::chrono::duration_cast<std::chrono::seconds>(
                std::chrono::steady_clock::now() - g_state.finalDestroyTime).count();
            // (a) preserved original 120-frame measurement (step-counted from OBSERVE entry).
            if (!g_state.frame120Done && g_state.obsFrameCount >= kFinalSettleFrames) {
                g_state.frame120Done = true;
                MeasureObservation(L"FRAME-BASED-120", -1, elapsedSec);
            }
            // (b) monotonic-time windows, fired independently at their thresholds.
            for (int w = 0; w < 4; ++w) {
                if (g_state.windowMeasured[w] || elapsedSec < kExtendedWindowsSec[w]) continue;
                g_state.windowMeasured[w] = true;
                ++g_state.windowsDone;
                // Missed-schedule reporting (§2): several thresholds crossed within one poll
                // (catch-up), or the first observation of this window arriving far past its
                // threshold (frame stalls / late OBSERVE entry) means the scheduled instant
                // was missed — recorded as MISSED-SCHEDULE, not hidden.
                const bool late = (g_state.windowsDone > 1) || (elapsedSec > kExtendedWindowsSec[w] + 30);
                wchar_t label[40];
                swprintf(label, 40, L"+%ds%s", kExtendedWindowsSec[w], late ? L"-MISSED-SCHEDULE" : L"");
                MeasureObservation(label, kExtendedWindowsSec[w], elapsedSec);
            }
            if (g_state.frame120Done && g_state.windowsDone >= 4) {
                // D runs the controlled reference-release recovery before its verdict (§6);
                // every other entry terminates at the shared verdict phase.
                g_state.phase = (g_state.profile == ExperimentProfile::LuaRetained) ? 40 : 17;
                ArmNextStep(kExtendedPollFrames);
                break;
            }
            ArmNextStep(kExtendedPollFrames);
            break;
        }
        case 17: { // Phase 1G §13 terminal verdict — per-profile semantics.
            // Re-verify all capture records one final time (authoritative state).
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
            Output::send<LogLevel::Warning>(STR("[AleNativePoc]: FINAL after observation windows — entry {} cycles={} owned={} destroyed={} pending={} surviving={} unobservable={} controlCalibrated={}\n"),
                ProfileId(g_state.profile), g_state.captureDone, t.spawned, t.destroyed, t.pending, t.surviving, t.unobservable, g_state.controlCalibrated ? STR("true") : STR("false"));
            Output::send<LogLevel::Warning>(STR("[AleNativePoc]: networkActors {} (secondary, non-authoritative); availMem={}MB\n"),
                NetworkActorCountSecondary(), AvailableMemoryMB());
            // §13 distinct outcomes: acceptance entries carry the ACCEPTANCE VERDICT line;
            // diagnostic entries (B/D) are explicitly NOT production acceptance. Every entry
            // terminates with exactly one ENTRY-VERDICT line for the CI contract.
            const wchar_t* pid = ProfileId(g_state.profile);
            const bool acceptance = (g_state.profile == ExperimentProfile::FullRegression ||
                                     g_state.profile == ExperimentProfile::CaptureOnly ||
                                     g_state.profile == ExperimentProfile::Production);
            if (acceptance) {
                Output::send<LogLevel::Warning>(STR("[AleNativePoc]: ACCEPTANCE VERDICT — {} (entry {}; zero-orphan criterion requires every capture rig verified destroyed with a calibrated control)\n"), vname, pid);
            } else {
                const wchar_t* policy = (g_state.profile == ExperimentProfile::LuaReleased) ? STR("released-policy") : STR("retained-policy");
                Output::send<LogLevel::Warning>(STR("[AleNativePoc]: DIAGNOSTIC-RESULT entry {} ({}) — {} (diagnostic entry; not production acceptance)\n"), pid, policy, vname);
            }
            Output::send<LogLevel::Warning>(STR("[AleNativePoc]: ENTRY-VERDICT {} — {}\n"), pid, vname);
            g_state.dormant = true; // experiment complete
            break;
        }
        case 20: { // Phase 1G §5 E entry: initialise the REAL production host + specimen probe.
            Output::send<LogLevel::Warning>(STR("[AleNativePoc]: E-driver initialising — resolving ale_preview_host + probing catalog specimens\n"));
            g_state.mainLua->execute_string(BuildProductionInitSnippet());
            if (g_state.dormant) break; // abort reason already logged
            if (!g_state.prodHostReady) {
                AbortInconclusive(L"production host init did not complete");
                break;
            }
            g_state.phase = 21;
            ArmNextStep(kSettleFrames);
            break;
        }
        case 21: { // Phase 1G §5 E cycle loop: claim+render -> REAL H.release, 1/10/100 gates.
            RunProductionStep();
            break;
        }
        case 30: { // Phase 1G §6 B/D cycle loop: raw rig spawn -> IDENTICAL Lua destroy ladder.
            RunLuaDestroyStep();
            break;
        }
        case 40: { // Phase 1G §6 D recovery: snapshot pre-recovery states, release references.
            g_state.preRecoveryStates.clear();
            for (const auto& r : g_state.records)
                if (!r.isControl && r.stage >= kCaptureStageBase)
                    g_state.preRecoveryStates.push_back({ r.fullName, Classify(r) });
            int preSurviving = 0;
            for (const auto& ps : g_state.preRecoveryStates)
                if (ps.second == LifecycleState::Surviving) ++preSurviving;
            Output::send<LogLevel::Warning>(STR("[AleNativePoc]: RECOVERY entry D — pre-recovery snapshot: {} capture records, {} surviving; releasing retained references (categories={})\n"),
                g_state.preRecoveryStates.size(), preSurviving,
                std::wstring(g_state.retainCategories.begin(), g_state.retainCategories.end()));
            g_state.mainLua->execute_string(BuildRecoverySnippet());
            if (g_state.dormant) break; // abort reason already logged
            g_state.phase = 41;
            ArmNextStep(kSettleFrames); // settle before the post-recovery measurement
            break;
        }
        case 41: { // Phase 1G §6 D verdict: did retained objects become reclaimable?
            // Lua GC vs UE GC are NOT assumed equivalent (§6): the re-measurement is the
            // evidence. Surviving-before -> destroyed/purged-after = recovered (delayed
            // reclamation); still-alive-after = permanent retention under this policy.
            int recovered = 0, stillSurviving = 0, pendingNow = 0, otherNow = 0;
            for (const auto& ps : g_state.preRecoveryStates) {
                AActor* fresh = ResolveByName(ps.first);
                ActorRecord tmp;
                tmp.fullName = ps.first;
                tmp.stage = kCaptureStageBase;
                tmp.spawnSucceeded = true;
                tmp.destroyRequested = true; // destruction was requested before recovery
                tmp.resolvedAtRequest = true;
                tmp.verify = VerifyResultFromActor(fresh);
                const LifecycleState post = Classify(tmp);
                if (ps.second == LifecycleState::Surviving) {
                    if (post == LifecycleState::DestroyedVerified) ++recovered;
                    else if (post == LifecycleState::Surviving) ++stillSurviving;
                    else if (post == LifecycleState::PendingDestruction) ++pendingNow;
                    else ++otherNow;
                }
            }
            // Control must still be alive for the measurement to be trusted.
            ActorRecord& ctrl = g_state.records[0];
            VerifyRecordInPlace(ctrl, true);
            const bool ctrlAlive = (ctrl.verify == ActorRecord::VerifyResult::ResolvedSurviving);
            Output::send<LogLevel::Warning>(STR("[AleNativePoc]: RECOVERY MEASUREMENT — recovered={} stillSurviving={} pendingAfterRecovery={} other={} controlAlive={}\n"),
                recovered, stillSurviving, pendingNow, otherNow, ctrlAlive ? STR("true") : STR("false"));
            const wchar_t* outcome;
            if (!ctrlAlive) {
                outcome = L"INCONCLUSIVE"; // resolver lost trust mid-experiment
            } else if (stillSurviving > 0) {
                outcome = L"PERMANENTLY-RETAINED"; // references gated reclamation (or destruction never landed)
            } else if (pendingNow > 0) {
                outcome = L"RECLAIMING-PENDING"; // deferred reclamation in progress, completion unverified
            } else if (recovered > 0) {
                outcome = L"RECOVERED"; // delayed reclamation after reference release
            } else {
                outcome = L"RECOVERY-N/A"; // nothing was surviving pre-recovery to recover
            }
            Output::send<LogLevel::Warning>(STR("[AleNativePoc]: DIAGNOSTIC-RESULT entry D (retained-policy, categories={}) — {} (recovered={} stillSurviving={} pendingAfter={} controlAlive={}; diagnostic entry; not production acceptance)\n"),
                std::wstring(g_state.retainCategories.begin(), g_state.retainCategories.end()), outcome,
                recovered, stillSurviving, pendingNow, ctrlAlive ? STR("true") : STR("false"));
            Output::send<LogLevel::Warning>(STR("[AleNativePoc]: ENTRY-VERDICT D — {}\n"), outcome);
            g_state.dormant = true;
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
            ModVersion = STR("0.7");
            ModName = STR("AleNativePoc");
            ModAuthors = STR("AbyssalEnhanced");
            ModDescription = STR("Native destruction PoC: value-record lifecycle accounting + staged 1/10/100 churn with control calibration + Phase 1G matrix (A/Ac/E/B/D/C selectable profiles via experiment.txt)");
            Output::send<LogLevel::Warning>(STR("[AleNativePoc]: Init.\n"));
            // Phase 1G §4: parse the workflow-written experiment config BEFORE attachment;
            // absent file => validated full-regression default (logged, never guessed).
            LoadExperimentConfig();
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
            main_lua.register_function("__ale_native_poc_report_prod", &ReportProd);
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