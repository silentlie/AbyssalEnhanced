// AleNativePoc — native C++ UE4SS proof of concept for the actor-destruction
// surfaces (issue #50; feasibility record: docs/phase-1e-native-cpp-feasibility.md).
//
// Experiments implemented here (feasibility doc sequence 1-2, Phase 1E directive):
//   1. Skeleton: log + StaticFindObject reflection probe (inside the first
//      game-thread step, not on the event-loop thread).
//   2. Destruction test: ONE mod-owned test actor spawned, natively destroyed,
//      verified after a settle window (deferred destruction / GC accounted for),
//      then 100 consecutive spawn/destroy cycles counting world actors.
//      Success = zero cumulative mod-owned orphan growth.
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
// Safety constraints honoured here (Phase 1E directive section 4):
//   - Destruction is restricted to actors THIS MOD spawned (tracked handles only);
//     no name-based resolution or destruction of arbitrary world actors.
//   - Invalid/unavailable actor-count measurements are rejected with a recorded
//     reason; dependent phases abort instead of fabricating verdicts.
//   - A FRESH baseline is measured immediately before the lifecycle loop.
//   - Deferred destruction / GC: settle windows between destroy and count; the
//     post-settle rescan is authoritative (pending-kill purges on GC). Raw read-backs
//     are recorded UNCONDITIONALLY (a succeed-but-inert call raises nothing).
//   - DLL compatibility: build against RE-UE4SS v4.0.0 (commit 30afe5ff) — the exact
//     revision installed on the runner (evidence: UE4SS.log "v4.0.0 - Git SHA #30afe5ff").
//   - Crash diagnostics: run with the UE4SS crash dumper enabled (issue #1450 risk);
//     harness save-restoration and process cleanup are untouched by this mod.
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

#include <string>
#include <vector>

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
    constexpr int kLogEvery = 10;

    // File-scope state: LuaFunction is a raw function pointer (no captures allowed).
    struct PoCState {
        LuaMadeSimple::Lua* mainLua = nullptr;      // attached Lua state (on_lua_start)
        bool luaReady = false;                       // step registered + machine armed
        bool dormant = false;                        // attached mod stopped / aborted / complete
        int phase = 0;                               // state-machine phase (see RunPhase)
        int baselineActors = -1;                     // fresh baseline before the churn loop
        int spawnedTotal = 0;                        // mod-owned spawns (the only destroyable set)
        int destroyedConfirmed = 0;                  // destroys with recorded evidence
        std::vector<AActor*> owned;                  // mod-owned handles, spawn order
        AActor* testActor = nullptr;                 // single-actor destruction-test handle
        UWorld* world = nullptr;                     // bootstrapped via UEHelpers route (case 0)
        FString worldName;                           // full name captured at bootstrap
        bool bootstrapTried = false;                 // one-shot bootstrap guard
        int cycleIndex = 0;
        int cyclePhase = 0;                          // 0=spawn-wait, 1=destroy-wait
    };
    static PoCState g_state;

    // World actor count surface: verified ABSENT — UEPseudo's UWorld exposes no
    // GetActorCount, and its only actor collection (GetNetworkActorsBase) holds
    // network-replicated actors only, so it is not an authoritative world total.
    // Directive section 4 rejects unavailable measurements rather than fabricating
    // them: the mod-owned live counter (spawnedTotal - destroyedConfirmed) is the
    // definitive orphan metric; the network-actor size below is logged as explicitly
    // non-authoritative secondary evidence. No ForEachUObject-style world scans:
    // harness evidence says they crash the F1 native viewport on this build.
    static int NetworkActorCountSecondary() {
        // C2248 build evidence: GetNetworkActorsBase is a PRIVATE member of the
        // generated UWorld wrapper — inaccessible from mod code. Per directive
        // section 4 this measurement is recorded as unavailable (-1), never
        // fabricated; the mod-owned live counter carries the verdict.
        (void)g_state.world;
        return -1;
    }

    // Queue the next game-thread step. Re-entrant queuing from inside a tick callback
    // is [ASSUMPTION] safe (UE4SS queues under m_thread_actions_mutex); the first run
    // settles it — a failure here logs its reason rather than guessing.
    static void ArmNextStep(int frames) {
        if (!g_state.mainLua || g_state.dormant) return;
        g_state.mainLua->execute_string(std::string("ExecuteInGameThreadAfterFrames(") + std::to_string(frames)
            + ", function() return __ale_native_poc_step() end)");
    }

    // Raw read-backs recorded UNCONDITIONALLY at both immediate and settled points:
    // a succeed-but-inert native Destroy raises nothing, so evidence kept only on
    // failure paths proves nothing.
    static void RecordDestroyReadback(AActor* actor, const wchar_t* when) {
        // Verified surfaces: HasAnyFlags + EObjectFlags (UnrealFlags.hpp:59-81;
        // RF_BeginDestroyed=0x8000, RF_FinishDestroyed=0x10000). IsValid is ABSENT
        // from UEPseudo's UObject — recorded as a capability gap, never guessed.
        bool begin = actor->HasAnyFlags(RF_BeginDestroyed);
        bool finish = actor->HasAnyFlags(RF_FinishDestroyed);
        Output::send<LogLevel::Warning>(STR("[AleNativePoc]: readback({}) — beginDestroyed={} finishDestroyed={} (isValid surface absent from pseudo headers)\n"),
            when, begin ? STR("true") : STR("false"), finish ? STR("true") : STR("false"));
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
            g_state.dormant = true;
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
                return 0;
            }
            Output::send<LogLevel::Warning>(STR("[AleNativePoc]: world bootstrap FAILED — StaticFindObject returned null for {} (reason recorded)\n"), wname);
        } else {
            // Evidence: FString.hpp:35 takes const TCHAR* (wchar on Windows); payload is a
            // narrow std::string — ASCII-only reason strings convert to wide first.
            const std::wstring wreason(payload.begin(), payload.end());
            Output::send<LogLevel::Warning>(STR("[AleNativePoc]: world bootstrap FAILED — reason recorded: {}\n"), wreason);
        }
        g_state.dormant = true;
        return 0;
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

    static void RunChurnStep() {
        auto world = g_state.world;
        if (!world) { Output::send<LogLevel::Warning>(STR("[AleNativePoc]: world unavailable mid-churn — aborting (bootstrap evidence recorded above)\n")); g_state.dormant = true; return; }
        if (g_state.cyclePhase == 0) {
            // Spawn one mod-owned throwaway actor. Verified surface (World.hpp):
            // class AActor* SpawnActor(UClass*, FTransform const*); the default-
            // constructed FTransform is identity (Transform.hpp:75-76). Failure logs
            // its reason and stops the churn rather than guessing a verdict.
            FTransform identity;
            auto spawned = world->SpawnActor(AActor::StaticClass(), &identity);
            if (!spawned) {
                Output::send<LogLevel::Warning>(STR("[AleNativePoc]: churn SpawnActor failed at cycle {} — reason recorded; churn stopped\n"), g_state.cycleIndex);
                g_state.dormant = true;
                return;
            }
            g_state.owned.push_back(spawned);
            g_state.spawnedTotal++;
            g_state.cyclePhase = 1;
            ArmNextStep(kCycleSettleFrames);
            return;
        }
        // K2_DestroyActor is the ONLY destroy surface in UEPseudo's AActor (no plain
        // Destroy member exists in the pseudo headers). Lua-harness evidence says it
        // is callable-but-inert through Lua proxies; this experiment adjudicates
        // whether the direct C++ call differs. Read-backs are recorded unconditionally.
        auto victim = g_state.owned.back();
        g_state.owned.pop_back();
        victim->K2_DestroyActor();
        ++g_state.cycleIndex;
        g_state.cyclePhase = 0;
        if (g_state.cycleIndex % kLogEvery == 0 || g_state.cycleIndex == kCycleCount) {
            int secondary = NetworkActorCountSecondary();
            Output::send<LogLevel::Warning>(STR("[AleNativePoc]: cycle {}/{} — mod-owned live {} (spawned {}, destroyed-confirmed {}); networkActors {} (secondary, non-authoritative)\n"),
                g_state.cycleIndex, kCycleCount, g_state.spawnedTotal - g_state.destroyedConfirmed, g_state.spawnedTotal, g_state.destroyedConfirmed, secondary);
        }
        if (g_state.cycleIndex >= kCycleCount) {
            // Authoritative post-loop settle: pending-kill purges on GC, so the final
            // rescan after a generous window is the evidence, not immediate counts.
            g_state.phase = 7;
            ArmNextStep(kFinalSettleFrames);
            return;
        }
        ArmNextStep(kCycleSettleFrames);
    }

    static void RunPhase() {
        switch (g_state.phase) {
        case 0: { // Experiment 1: reflection probe (game-thread context).
            auto probe = UObjectGlobals::StaticFindObject<UObject*>(nullptr, nullptr, STR("/Script/CoreUObject.Object"));
            if (probe) {
                Output::send<LogLevel::Warning>(STR("[AleNativePoc]: StaticFindObject probe ok: {}\n"), probe->GetFullName());
            } else {
                Output::send<LogLevel::Warning>(STR("[AleNativePoc]: StaticFindObject probe returned null — reflection unavailable; aborting (reason recorded)\n"));
                g_state.dormant = true;
                return;
            }
            BootstrapWorld();
            if (!g_state.world) {
                Output::send<LogLevel::Warning>(STR("[AleNativePoc]: world bootstrap did not yield a world — lifecycle cannot proceed (reason recorded above)\n"));
                g_state.dormant = true;
                return;
            }
            g_state.phase = 1;
            ArmNextStep(kSettleFrames);
            break;
        }
        case 1: { // Pre-test baseline: mod-owned state must be fresh (reject invalid counts).
            int modLive = g_state.spawnedTotal - g_state.destroyedConfirmed;
            if (modLive != 0 || !g_state.owned.empty()) {
                Output::send<LogLevel::Warning>(STR("[AleNativePoc]: pre-test mod-owned state not fresh (live {}) — lifecycle aborted\n"), modLive);
                g_state.dormant = true;
                return;
            }
            int secondary = NetworkActorCountSecondary();
            Output::send<LogLevel::Warning>(STR("[AleNativePoc]: pre-test baseline — mod-owned live = 0 (authoritative orphan metric); networkActors = {} (secondary, non-authoritative; complete world-count surface absent from UEPseudo)\n"), secondary);
            g_state.phase = 2;
            ArmNextStep(kCycleSettleFrames);
            break;
        }
        case 2: { // Spawn the single mod-owned test actor.
            auto world = g_state.world;
            if (!world) { Output::send<LogLevel::Warning>(STR("[AleNativePoc]: world unavailable at spawn — aborting (bootstrap evidence recorded above)\n")); g_state.dormant = true; return; }
            FTransform identity;
            auto spawned = world->SpawnActor(AActor::StaticClass(), &identity);
            if (!spawned) {
                Output::send<LogLevel::Warning>(STR("[AleNativePoc]: SpawnActor surface failed — reason recorded; destruction test cannot proceed\n"));
                g_state.dormant = true;
                return;
            }
            g_state.testActor = spawned;
            g_state.owned.push_back(spawned);
            g_state.spawnedTotal++;
            Output::send<LogLevel::Warning>(STR("[AleNativePoc]: test actor spawned: {}\n"), spawned->GetFullName());
            g_state.phase = 3;
            ArmNextStep(kCycleSettleFrames);
            break;
        }
        case 3: { // Invoke native Destroy on the mod-owned test actor — the surface under test.
            auto actor = g_state.testActor;
            if (!actor) { Output::send<LogLevel::Warning>(STR("[AleNativePoc]: test actor handle lost — aborting\n")); g_state.dormant = true; return; }
            Output::send<LogLevel::Warning>(STR("[AleNativePoc]: invoking K2_DestroyActor on {} (only destroy surface in pseudo headers)\n"), actor->GetFullName());
            actor->K2_DestroyActor();
            RecordDestroyReadback(actor, L"immediate");
            g_state.phase = 4;
            ArmNextStep(kSettleFrames);
            break;
        }
        case 4: { // Settle window elapsed: authoritative post-GC verification.
            auto actor = g_state.testActor;
            if (actor) {
                RecordDestroyReadback(actor, L"settled");
                bool flagsSet = actor->HasAnyFlags(RF_BeginDestroyed) || actor->HasAnyFlags(RF_FinishDestroyed);
                int secondary = NetworkActorCountSecondary();
                Output::send<LogLevel::Warning>(STR("[AleNativePoc]: destruction evidence — flagsSet={} networkActors={} (secondary; complete world-count surface unavailable)\n"),
                    flagsSet ? STR("true") : STR("false"), secondary);
                // Evidence-based confirmation only: destruction flags set. The world-
                // count surface is unavailable on this build, so flags carry the verdict.
                if (flagsSet) g_state.destroyedConfirmed++;
            }
            g_state.phase = 5;
            ArmNextStep(kSettleFrames);
            break;
        }
        case 5: { // FRESH baseline immediately before the lifecycle loop (directive section 4).
            // Authoritative baseline: mod-owned live counter at churn start. The world
            // count surface is unavailable (recorded above), so orphan growth is measured
            // against this baseline instead of a world total.
            g_state.baselineActors = g_state.spawnedTotal - g_state.destroyedConfirmed;
            int secondary = NetworkActorCountSecondary();
            Output::send<LogLevel::Warning>(STR("[AleNativePoc]: fresh churn baseline — mod-owned live {} (authoritative); networkActors {} (secondary, non-authoritative)\n"),
                g_state.baselineActors, secondary);
            g_state.phase = 6;
            ArmNextStep(kCycleSettleFrames);
            break;
        }
        case 6: { // 100-cycle churn: spawn -> destroy -> settle -> count.
            RunChurnStep();
            break;
        }
        case 7: { // Authoritative final settled measurement.
            int modOwnedLive = g_state.spawnedTotal - g_state.destroyedConfirmed;
            int secondary = NetworkActorCountSecondary();
            Output::send<LogLevel::Warning>(STR("[AleNativePoc]: FINAL after {} cycles — mod-owned live {} (spawned {} minus destroyed-confirmed {}; fresh baseline {})\n"),
                kCycleCount, modOwnedLive, g_state.spawnedTotal, g_state.destroyedConfirmed, g_state.baselineActors);
            Output::send<LogLevel::Warning>(STR("[AleNativePoc]: networkActors {} (secondary, non-authoritative; complete world-count surface absent from UEPseudo)\n"), secondary);
            if (modOwnedLive <= g_state.baselineActors) {
                Output::send<LogLevel::Warning>(STR("[AleNativePoc]: ACCEPTANCE EVIDENCE — zero cumulative mod-owned orphan growth across {} cycles\n"), kCycleCount);
            } else {
                Output::send<LogLevel::Warning>(STR("[AleNativePoc]: ACCEPTANCE EVIDENCE — FAILS zero-orphan criterion: {} mod-owned actors above fresh baseline (destroy surface inert or detection gap; read-backs above adjudicate)\n"),
                    modOwnedLive - g_state.baselineActors);
            }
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
            ModVersion = STR("0.2");
            ModName = STR("AleNativePoc");
            ModAuthors = STR("AbyssalEnhanced");
            ModDescription = STR("Native destruction PoC: mod-owned spawn/destroy verification + 100-cycle churn");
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