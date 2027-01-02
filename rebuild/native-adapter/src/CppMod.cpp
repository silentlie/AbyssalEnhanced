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

#include <cstdint>
#include <string>
#include <unordered_set>
#include <vector>

#include <DynamicOutput/Output.hpp>
#include <Mod/CppUserModBase.hpp>

#include "ale_rebuild.h"

namespace AleRebuild {

class Adapter : public RC::CppUserModBase {
   public:
    Adapter() {
        ModName = STR("AleRebuild");
        ModVersion = STR("0.2");
        ModAuthors = STR("AbyssalEnhanced");
        ModDescription =
            STR("Rust rebuild vertical slice: C ABI bridge + M2 P-G2/P-G3 probes.");
        Output::send<LogLevel::Warning>(STR("[AleRebuild]: init\n"));
        ale_rebuild_init();
    }

    ~Adapter() override { ale_rebuild_shutdown(); }

    auto on_unreal_init() -> void override {
        Output::send<LogLevel::Warning>(STR("[AleRebuild]: on_unreal_init\n"));
        run_pg2_and_pg3_probes();
    }

    auto on_update() -> void override {
        // Event-loop thread: counters only. No engine access here (legacy finding).
        ++frames_;
        ale_rebuild_tick(0, frames_);
        if (frames_ % 60 == 0) {
            AleRebuildStatus st{};
            if (ale_rebuild_status(&st) == 0) {
                Output::send<LogLevel::Warning>(
                    STR("[AleRebuild]: tick={} frames={} catalog={} live={}\n"),
                    st.ticks, st.frames, st.catalog_count, st.live_count);
            }
        }
    }

   private:
    static auto count_distinct_rgba(const std::vector<uint8_t>& buf) -> size_t {
        std::unordered_set<uint32_t> seen;
        for (size_t i = 0; i + 3 < buf.size(); i += 4) {
            const uint32_t px = static_cast<uint32_t>(buf[i]) |
                                (static_cast<uint32_t>(buf[i + 1]) << 8) |
                                (static_cast<uint32_t>(buf[i + 2]) << 16) |
                                (static_cast<uint32_t>(buf[i + 3]) << 24);
            seen.insert(px);
        }
        return seen.size();
    }

    static auto run_pg2_and_pg3_probes() -> void {
        // P-G2 calibration buffer: proves >= 2 distinct opaque colours cross the ABI.
        // GPU upload to a mod-owned UTextureRenderTarget2D must happen on the game thread.
        constexpr uint32_t kPg2Size = 64;
        std::vector<uint8_t> pg2(kPg2Size * kPg2Size * 4, 0);
        const int pg2_bytes = ale_rebuild_pg2_test_pattern(
            pg2.data(), kPg2Size, kPg2Size, pg2.size());
        Output::send<LogLevel::Warning>(
            STR("[AleRebuild]: P-G2 pattern bytes={} distinct_colors={} rt_upload=pending_game_thread\n"),
            pg2_bytes,
            pg2_bytes > 0 ? count_distinct_rgba(pg2) : 0);

        // P-G3 CPU raster timing at 256x256 and 640x480 (Amethyst tint 154,86,188).
        struct Case {
            uint32_t w;
            uint32_t h;
            float scale;
        };
        const Case cases[] = {{256, 256, 110.0f}, {640, 480, 180.0f}};
        for (const auto& c : cases) {
            std::vector<uint8_t> buf(static_cast<size_t>(c.w) * c.h * 4, 0);
            uint64_t elapsed_us = 0;
            const int bytes = ale_rebuild_pg3_render_gem(
                buf.data(), c.w, c.h, buf.size(),
                154, 86, 188, 0.6f, 0.9f, c.scale, &elapsed_us);
            Output::send<LogLevel::Warning>(
                STR("[AleRebuild]: P-G3 gem {}x{} bytes={} distinct_colors={} cpu_us={}\n"),
                c.w, c.h, bytes, bytes > 0 ? count_distinct_rgba(buf) : 0, elapsed_us);
        }

        // Write real Rust-generated PNGs for game-thread UTexture2D import & visible display.
        const char* p_pg2 = "C:\\UnrealCI\\Artifacts\\rebuild-smoke\\pg2_pattern.png";
        const char* p_ame = "C:\\UnrealCI\\Artifacts\\rebuild-smoke\\pg3_amethyst.png";
        const char* p_eme = "C:\\UnrealCI\\Artifacts\\rebuild-smoke\\pg3_emerald.png";
        const int rc_pg2 = ale_rebuild_write_pg2_png(
            p_pg2, std::char_traits<char>::length(p_pg2), 256, 256);
        uint64_t us_ame = 0;
        const int rc_ame = ale_rebuild_write_pg3_png(
            p_ame, std::char_traits<char>::length(p_ame), 256, 256,
            154, 86, 188, 0.6f, 0.9f, 110.0f, &us_ame);
        uint64_t us_eme = 0;
        const int rc_eme = ale_rebuild_write_pg3_png(
            p_eme, std::char_traits<char>::length(p_eme), 256, 256,
            22, 163, 74, 0.6f, 0.9f, 110.0f, &us_eme);
        Output::send<LogLevel::Warning>(
            STR("[AleRebuild]: M2 pngs pg2_rc={} amethyst_rc={} (us={}) emerald_rc={} (us={})\n"),
            rc_pg2, rc_ame, us_ame, rc_eme, us_eme);
    }

    unsigned long long frames_ = 0;
};

}  // namespace AleRebuild

#define MOD_EXPORT __declspec(dllexport)
extern "C" {
MOD_EXPORT RC::CppUserModBase* start_mod() { return new AleRebuild::Adapter(); }
MOD_EXPORT void uninstall_mod(RC::CppUserModBase* mod) { delete mod; }
}