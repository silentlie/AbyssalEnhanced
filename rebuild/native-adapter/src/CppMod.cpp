// Minimal UE4SS engine adapter for the Rust rebuild (doc 09 R1, directive §6).
//
// This file is the ONLY C++ that talks to Unreal/UE4SS. It contains no application
// logic: every decision lives in the Rust staticlib behind the cbindgen-generated
// header. Engine callbacks arrive on UE4SS's event-loop thread (verified legacy
// finding — NOT the game thread); this adapter therefore only forwards lifecycle
// counters and logs. Game-thread engine reads are a later stage and must go through
// the proven game-thread hop, never from here.
//
// Build requires the MSVC toolchain + RE-UE4SS/UEPseudo sources (see CMakeLists.txt);
// neither exists on the dev host, so this unit is BUILD-BLOCKED locally and validated
// only on runners that have the toolchain.

#include <DynamicOutput/Output.hpp>
#include <Mod/CppUserModBase.hpp>

#include "ale_rebuild.h"

namespace AleRebuild {

class Adapter : public RC::CppUserModBase {
   public:
    Adapter() {
        ModName = STR("AleRebuild");
        ModVersion = STR("0.1");
        ModAuthors = STR("AbyssalEnhanced");
        ModDescription =
            STR("Rust rebuild vertical slice: C ABI bridge to the egui catalogue core.");
        Output::send<LogLevel::Warning>(STR("[AleRebuild]: init\n"));
        ale_rebuild_init();
    }

    ~Adapter() override { ale_rebuild_shutdown(); }

    auto on_unreal_init() -> void override {
        Output::send<LogLevel::Warning>(STR("[AleRebuild]: on_unreal_init\n"));
    }

    auto on_update() -> void override {
        // Event-loop thread: counters only. No engine access here (legacy finding).
        ++frames_;
        ale_rebuild_tick(0, frames_);
        if (frames_ % 60 == 0) {
            AleRebuildStatus st{};
            if (ale_rebuild_status(&st) == 0) {
                Output::send<LogLevel::Warning>(STR(
                    "[AleRebuild]: tick=%llu frames=%llu catalog=%u live=%u\n"),
                    st.ticks, st.frames, st.catalog_count, st.live_count);
            }
        }
    }

   private:
    unsigned long long frames_ = 0;
};

}  // namespace AleRebuild

#define MOD_EXPORT __declspec(dllexport)
extern "C" {
MOD_EXPORT RC::CppUserModBase* start_mod() { return new AleRebuild::Adapter(); }
MOD_EXPORT void uninstall_mod(RC::CppUserModBase* mod) { delete mod; }
}