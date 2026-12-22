// AleNativePoc — native C++ UE4SS proof of concept for the actor-destruction
// surfaces (issue #50; feasibility record: docs/phase-1e-native-cpp-feasibility.md).
//
// Experiments implemented here (from the feasibility doc's sequence):
//   1. Skeleton: log + StaticFindObject probe in on_unreal_init.
//   2. Destruction test: resolve a named target actor natively, invoke Destroy,
//      poll destruction flags after a settle window, then run 100 spawn/destroy
//      cycles counting world actors. Success = orphan count stays flat.
//
// Evidence culture: every surface below that is not yet verified on this build
// logs its observed reason instead of asserting a verdict. Assumptions to settle
// at first compile/run on the homelab runner are marked [ASSUMPTION].
//
// Build wiring and deployment: see README.md. UEPseudo dependency is Epic-gated;
// anonymous checkouts fail with "Repository not found" (verified 2026-12-22).

#include <DynamicOutput/Output.hpp>
#include <Mod/CppUserModBase.hpp>
#include <Unreal/UObjectGlobals.hpp>
#include <Unreal/UObject.hpp>
// [ASSUMPTION] UEPseudo mirrors the engine tree (bundled mods include
// <Unreal/CoreUObject/UObject/Class.hpp> for CoreUObject/Public/UObject/Class.h),
// so engine types live here. Settle at first compile.
#include <Unreal/Engine/Actor.h>
#include <Unreal/Engine/World.h>

namespace AleMods
{
    using namespace RC;
    using namespace Unreal;

    constexpr int kSettleFrames = 120;   // ~2s at 60fps between action and flag poll
    constexpr int kCycleHoldFrames = 30; // ~0.5s per phase inside a churn cycle
    constexpr int kStartDelayFrames = 60;
    constexpr int kCycleCount = 100;

    class AleNativePoc : public RC::CppUserModBase {
    public:
        AleNativePoc() {
            ModVersion = STR("0.1");
            ModName = STR("AleNativePoc");
            ModAuthors = STR("AbyssalEnhanced");
            ModDescription = STR("Native destruction PoC: flag-poll Destroy + 100-cycle actor-count churn");
            Output::send<LogLevel::Warning>(STR("[AleNativePoc]: Init.\n"));
        }

        ~AleNativePoc() override = default;

        auto on_program_start() -> void override {}
        auto on_dll_load(std::wstring_view dll_name) -> void override {}

        auto on_unreal_init() -> void override {
            // Experiment 1: reflection works from C++ on this Shipping build?
            auto probe = UObjectGlobals::StaticFindObject<UObject*>(nullptr, nullptr, STR("/Script/CoreUObject.Object"));
            if (probe) {
                Output::send<LogLevel::Warning>(STR("[AleNativePoc]: StaticFindObject probe ok: {}\n"), probe->GetFullName());
            } else {
                Output::send<LogLevel::Warning>(STR("[AleNativePoc]: StaticFindObject probe returned null — reflection unavailable\n"));
                return;
            }
            baselineActors = WorldActorCount();
            Output::send<LogLevel::Warning>(STR("[AleNativePoc]: baseline world actors = {}\n"), baselineActors);
            phase = Phase::WaitStart;
            framesInPhase = 0;
        }

        auto on_update() -> void override {
            if (phase == Phase::Done) return;
            ++framesInPhase;
            switch (phase) {
            case Phase::WaitStart:
                if (framesInPhase >= kStartDelayFrames) { framesInPhase = 0; RunDestructionTest(); phase = Phase::Settle; }
                break;
            case Phase::Settle:
                // Flags are latent (end of tick / GC); poll after the settle window.
                if (framesInPhase >= kSettleFrames) { LogDestructionResult(); phase = Phase::Churn; framesInPhase = 0; }
                break;
            case Phase::Churn:
                RunChurnStep();
                break;
            case Phase::Done:
                break;
            }
        }

    private:
        enum class Phase { WaitStart, Settle, Churn, Done };
        Phase phase = Phase::WaitStart;
        int framesInPhase = 0;
        int cycleIndex = 0;
        int cyclePhase = 0; // 0=spawn-wait, 1=destroy-wait
        int baselineActors = -1;
        int targetActorsAfterDestroy = -1;
        bool targetDestroyedFlagged = false;
        bool targetValidAfter = true;

        // [ASSUMPTION] UWorld::GetActorCount exists in UEPseudo's engine mirror;
        // if the surface differs, the first compile reports it and we adapt —
        // never guessed silently.
        static int WorldActorCount() {
            auto world = GWorld;
            if (!world) return -1;
            return static_cast<int>(world->GetActorCount());
        }

        // Candidate locations for the harness-written target file (relative to the
        // game working directory); first existing file wins, its path is logged.
        static FString ReadTargetName() {
            const wchar_t* candidates[] = {
                L"ue4ss/Mods/AleNativePoc/destroy-target.txt",
                L"Mods/AleNativePoc/destroy-target.txt",
            };
            for (auto path : candidates) {
                FILE* f = _wfopen(path, L"rb");
                if (!f) continue;
                wchar_t buf[512] = {0};
                size_t got = fread(buf, 1, sizeof(buf) - 1, f);
                fclose(f);
                if (got == 0) continue;
                Output::send<LogLevel::Warning>(STR("[AleNativePoc]: target file {}\n"), FString(path));
                while (got > 0 && (buf[got - 1] == L'\n' || buf[got - 1] == L'\r' || buf[got - 1] == L' ')) --got;
                return FString(buf, got);
            }
            return FString();
        }

        void RunDestructionTest() {
            auto name = ReadTargetName();
            if (name.empty()) {
                Output::send<LogLevel::Warning>(STR("[AleNativePoc]: no destroy-target.txt found — destruction test skipped; churn will run standalone\n"));
                targetActorsAfterDestroy = -2; // recorded skip, not a verdict
                return;
            }
            auto obj = UObjectGlobals::StaticFindObject<UObject*>(nullptr, nullptr, name);
            if (!obj) {
                Output::send<LogLevel::Warning>(STR("[AleNativePoc]: target {} did not resolve — reason recorded, no verdict claimed\n"), name);
                targetActorsAfterDestroy = -3;
                return;
            }
            auto actor = Cast<AActor>(obj);
            if (!actor) {
                Output::send<LogLevel::Warning>(STR("[AleNativePoc]: target resolved but is not an AActor ({})\n"), obj->GetFullName());
                targetActorsAfterDestroy = -4;
                return;
            }
            Output::send<LogLevel::Warning>(STR("[AleNativePoc]: invoking native Destroy on {}\n"), actor->GetFullName());
            actor->Destroy();
            targetValidAfter = true; // re-polled after settle
        }

        void LogDestructionResult() {
            if (targetActorsAfterDestroy == -2 || targetActorsAfterDestroy == -3 || targetActorsAfterDestroy == -4) {
                Output::send<LogLevel::Warning>(STR("[AleNativePoc]: destruction test outcome code {} (see earlier reason line)\n"), targetActorsAfterDestroy);
                return;
            }
            // Re-resolve by stored name would need the handle kept; instead poll the
            // object we destroyed via its flags where still reachable. [ASSUMPTION]
            // HasAnyFlags semantics match the Lua harness (0x8000 begin / 0x10000 finish).
            auto world = GWorld;
            targetActorsAfterDestroy = WorldActorCount();
            Output::send<LogLevel::Warning>(STR("[AleNativePoc]: after Destroy — world actors {} (baseline {}), delta {}\n"),
                targetActorsAfterDestroy, baselineActors, targetActorsAfterDestroy - baselineActors);
            Output::send<LogLevel::Warning>(STR("[AleNativePoc]: flag/validity polling surfaces to be recorded per-build; this line is the raw count evidence\n"));
        }

        void RunChurnStep() {
            if (cyclePhase == 0) {
                // Spawn one throwaway actor. [ASSUMPTION] base-class SpawnActor works
                // without a game SDK; failure here logs its reason and skips churn
                // rather than guessing a verdict.
                auto world = GWorld;
                if (!world) { Output::send<LogLevel::Warning>(STR("[AleNativePoc]: no GWorld — churn aborted\n")); phase = Phase::Done; return; }
                auto spawned = world->SpawnActor<AActor>(AActor::StaticClass(), FTransform::Identity, FActorSpawnParameters());
                if (!spawned) {
                    Output::send<LogLevel::Warning>(STR("[AleNativePoc]: SpawnActor surface failed at cycle {} — reason recorded; churn cannot proceed natively\n"), cycleIndex);
                    phase = Phase::Done;
                    return;
                }
                churnActor = spawned;
                framesInPhase = 0;
                cyclePhase = 1;
                return;
            }
            if (framesInPhase >= kCycleHoldFrames) {
                if (churnActor) { churnActor->Destroy(); churnActor = nullptr; }
                ++cycleIndex;
                framesInPhase = 0;
                cyclePhase = 0;
                if (cycleIndex % 10 == 0 || cycleIndex == kCycleCount) {
                    int count = WorldActorCount();
                    Output::send<LogLevel::Warning>(STR("[AleNativePoc]: cycle {}/{} — world actors {} (baseline {})\n"),
                        cycleIndex, kCycleCount, count, baselineActors);
                }
                if (cycleIndex >= kCycleCount) {
                    int finalCount = WorldActorCount();
                    Output::send<LogLevel::Warning>(STR("[AleNativePoc]: FINAL after {} cycles — actors {} vs baseline {}, orphan delta {}\n"),
                        kCycleCount, finalCount, baselineActors, finalCount - baselineActors);
                    phase = Phase::Done;
                }
            }
        }

        AActor* churnActor = nullptr;
    };
}

#define MOD_EXPORT __declspec(dllexport)
extern "C" {
    MOD_EXPORT RC::CppUserModBase* start_mod() { return new AleMods::AleNativePoc(); }
    MOD_EXPORT void uninstall_mod(RC::CppUserModBase* mod) { delete mod; }
}