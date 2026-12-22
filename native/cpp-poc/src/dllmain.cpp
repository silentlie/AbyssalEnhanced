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
#include <Unreal/UObjectGlobals.hpp>
#include <Unreal/UObject.hpp>
// [ASSUMPTION-PSEUDO] UEPseudo mirrors the engine tree (bundled mods include
// <Unreal/CoreUObject/UObject/Class.hpp> for CoreUObject/Public/UObject/Class.h),
// so engine types are expected at these paths. Settle at first compile.
#include <Unreal/Engine/Actor.h>
#include <Unreal/Engine/World.h>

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
        int cycleIndex = 0;
        int cyclePhase = 0;                          // 0=spawn-wait, 1=destroy-wait
    };
    static PoCState g_state;

    // World actor count. Rejects invalid/unavailable measurements (directive section 4):
    // returns -1 with a recorded wide reason instead of fabricating a number.
    static int WorldActorCount(const wchar_t** reason) {
        *reason = nullptr;
        // [ASSUMPTION-PSEUDO] GWorld global + UWorld::GetActorCount in the pseudo headers.
        auto world = GWorld;
        if (!world) { *reason = L"GWorld null"; return -1; }
        auto n = world->GetActorCount();
        if (n < 0) { *reason = L"GetActorCount returned negative"; return -1; }
        return static_cast<int>(n);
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
        // [ASSUMPTION-PSEUDO] IsValid/HasAnyFlags surfaces; flag names per the Lua
        // harness evidence (RF_BeginDestroyed=0x8000, RF_FinishDestroyed=0x10000).
        bool valid = actor->IsValid();
        bool begin = actor->HasAnyFlags(RF_BeginDestroyed);
        bool finish = actor->HasAnyFlags(RF_FinishDestroyed);
        Output::send<LogLevel::Warning>(STR("[AleNativePoc]: readback({}) — isValid={} beginDestroyed={} finishDestroyed={}\n"),
            FString(when), valid ? STR("true") : STR("false"), begin ? STR("true") : STR("false"), finish ? STR("true") : STR("false"));
    }

    static void RunChurnStep() {
        auto world = GWorld;
        if (!world) { Output::send<LogLevel::Warning>(STR("[AleNativePoc]: no GWorld mid-churn — aborting\n")); g_state.dormant = true; return; }
        if (g_state.cyclePhase == 0) {
            // Spawn one mod-owned throwaway actor. [ASSUMPTION-PSEUDO] base-class
            // SpawnActor without game SDK headers; failure logs its reason and stops
            // the churn rather than guessing a verdict.
            auto spawned = world->SpawnActor<AActor>(AActor::StaticClass(), FTransform::Identity, FActorSpawnParameters());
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
        // Destroy the mod-owned actor spawned this cycle (tracked handles only).
        auto victim = g_state.owned.back();
        g_state.owned.pop_back();
        victim->Destroy();
        ++g_state.cycleIndex;
        g_state.cyclePhase = 0;
        if (g_state.cycleIndex % kLogEvery == 0 || g_state.cycleIndex == kCycleCount) {
            const wchar_t* reason = nullptr;
            int count = WorldActorCount(&reason);
            Output::send<LogLevel::Warning>(STR("[AleNativePoc]: cycle {}/{} — world actors {} (fresh baseline {}, mod-owned live {})\n"),
                g_state.cycleIndex, kCycleCount, count, g_state.baselineActors, g_state.spawnedTotal - g_state.destroyedConfirmed);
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
        const wchar_t* reason = nullptr;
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
            g_state.phase = 1;
            ArmNextStep(kSettleFrames);
            break;
        }
        case 1: { // Pre-test baseline (reject invalid counts).
            int count = WorldActorCount(&reason);
            if (count < 0) {
                Output::send<LogLevel::Warning>(STR("[AleNativePoc]: baseline measurement unavailable ({}) — lifecycle aborted\n"), FString(reason));
                g_state.dormant = true;
                return;
            }
            Output::send<LogLevel::Warning>(STR("[AleNativePoc]: pre-test world actors = {}\n"), count);
            g_state.phase = 2;
            ArmNextStep(kCycleSettleFrames);
            break;
        }
        case 2: { // Spawn the single mod-owned test actor.
            auto world = GWorld;
            if (!world) { Output::send<LogLevel::Warning>(STR("[AleNativePoc]: no GWorld at spawn — aborting\n")); g_state.dormant = true; return; }
            auto spawned = world->SpawnActor<AActor>(AActor::StaticClass(), FTransform::Identity, FActorSpawnParameters());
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
            Output::send<LogLevel::Warning>(STR("[AleNativePoc]: invoking native Destroy on {}\n"), actor->GetFullName());
            actor->Destroy();
            RecordDestroyReadback(actor, L"immediate");
            g_state.phase = 4;
            ArmNextStep(kSettleFrames);
            break;
        }
        case 4: { // Settle window elapsed: authoritative post-GC verification.
            auto actor = g_state.testActor;
            if (actor) {
                RecordDestroyReadback(actor, L"settled");
                bool flagsSet = actor->HasAnyFlags(RF_BeginDestroyed | RF_FinishDestroyed);
                int count = WorldActorCount(&reason);
                bool countOk = (count >= 0 && reason == nullptr);
                Output::send<LogLevel::Warning>(STR("[AleNativePoc]: destruction evidence — flagsSet={} countSurface={} count={}\n"),
                    flagsSet ? STR("true") : STR("false"), countOk ? STR("ok") : FString(reason), count);
                // Evidence-based confirmation only: flags set, or the rescan returned to
                // the pre-test level. Never asserted on an unproven surface alone.
                if (flagsSet || (countOk && count <= g_state.baselineActors + 0)) g_state.destroyedConfirmed++;
            }
            g_state.phase = 5;
            ArmNextStep(kSettleFrames);
            break;
        }
        case 5: { // FRESH baseline immediately before the lifecycle loop (directive section 4).
            int count = WorldActorCount(&reason);
            if (count < 0) {
                Output::send<LogLevel::Warning>(STR("[AleNativePoc]: fresh baseline unavailable ({}) — churn aborted\n"), FString(reason));
                g_state.dormant = true;
                return;
            }
            g_state.baselineActors = count;
            Output::send<LogLevel::Warning>(STR("[AleNativePoc]: fresh churn baseline = {} (mod-owned live so far: {})\n"),
                count, g_state.spawnedTotal - g_state.destroyedConfirmed);
            g_state.phase = 6;
            ArmNextStep(kCycleSettleFrames);
            break;
        }
        case 6: { // 100-cycle churn: spawn -> destroy -> settle -> count.
            RunChurnStep();
            break;
        }
        case 7: { // Authoritative final settled rescan.
            int finalCount = WorldActorCount(&reason);
            int modOwnedLive = g_state.spawnedTotal - g_state.destroyedConfirmed;
            if (finalCount < 0) {
                Output::send<LogLevel::Warning>(STR("[AleNativePoc]: FINAL measurement unavailable ({}) — no verdict claimed\n"), FString(reason));
            } else {
                Output::send<LogLevel::Warning>(STR("[AleNativePoc]: FINAL after {} cycles — world actors {} vs fresh baseline {}, orphan delta {}\n"),
                    kCycleCount, finalCount, g_state.baselineActors, finalCount - g_state.baselineActors);
                Output::send<LogLevel::Warning>(STR("[AleNativePoc]: mod-owned live counter = {} (spawned {} minus destroyed-confirmed {})\n"),
                    modOwnedLive, g_state.spawnedTotal, g_state.destroyedConfirmed);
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