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
#include <cstdio>
#include <fstream>
#include <sstream>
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
        ModVersion = STR("0.3");
        ModAuthors = STR("AbyssalEnhanced");
        ModDescription =
            STR("Rust rebuild vertical slice: Direction A live catalogue + gem-proto renderer.");
        Output::send<LogLevel::Warning>(STR("[AleRebuild]: init\n"));
        ale_rebuild_init();
    }

    ~Adapter() override { ale_rebuild_shutdown(); }

    auto on_unreal_init() -> void override {
        Output::send<LogLevel::Warning>(STR("[AleRebuild]: on_unreal_init\n"));
        run_pg2_and_pg3_probes();
    }

    auto on_update() -> void override {
        // Event-loop thread: counters + pure Rust/file render jobs only (no UE access).
        ++frames_;
        ale_rebuild_tick(0, frames_);
        if (frames_ % 4 == 0) {
            poll_render_request();
        }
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
    static auto poll_render_request() -> void {
        constexpr const char* kReq = "C:\\UnrealCI\\Artifacts\\rebuild-smoke\\render_req.txt";
        constexpr const char* kDone = "C:\\UnrealCI\\Artifacts\\rebuild-smoke\\render_done.txt";
        std::ifstream in(kReq);
        if (!in.is_open()) {
            return;
        }
        std::string id;
        int r = 0, g = 0, b = 0;
        std::string out_path;
        if (!(in >> id >> r >> g >> b >> out_path)) {
            in.close();
            std::remove(kReq);
            return;
        }
        in.close();
        std::remove(kReq);

        const auto clamp_u8 = [](int v) -> uint8_t {
            if (v < 0) return 0;
            if (v > 255) return 255;
            return static_cast<uint8_t>(v);
        };
        uint64_t elapsed_us = 0;
        const int rc = ale_rebuild_write_pg3_png(
            out_path.c_str(), out_path.size(), 256, 256,
            clamp_u8(r), clamp_u8(g), clamp_u8(b),
            0.55f, -0.82f, 110.0f, &elapsed_us);
        std::ofstream out(kDone, std::ios::trunc);
        if (out.is_open()) {
            out << id << " " << rc << " " << elapsed_us << "\n";
        }
        const std::wstring wid(id.begin(), id.end());
        Output::send<LogLevel::Warning>(
            STR("[AleRebuild]: rendered id={} rgb=({},{},{}) rc={} us={}\n"),
            wid, r, g, b, rc, elapsed_us);
    }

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
        constexpr uint32_t kPg2Size = 64;
        std::vector<uint8_t> pg2(kPg2Size * kPg2Size * 4, 0);
        const int pg2_bytes = ale_rebuild_pg2_test_pattern(
            pg2.data(), kPg2Size, kPg2Size, pg2.size());
        Output::send<LogLevel::Warning>(
            STR("[AleRebuild]: P-G2 pattern bytes={} distinct_colors={}\n"),
            pg2_bytes,
            pg2_bytes > 0 ? count_distinct_rgba(pg2) : 0);

        // P-G3 CPU raster timing at 256x256 and 640x480 (crown-facing elevation -0.82 rad).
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
                154, 86, 188, 0.55f, -0.82f, c.scale, &elapsed_us);
            Output::send<LogLevel::Warning>(
                STR("[AleRebuild]: P-G3 gem {}x{} bytes={} distinct_colors={} cpu_us={}\n"),
                c.w, c.h, bytes, bytes > 0 ? count_distinct_rgba(buf) : 0, elapsed_us);
        }
    }

    unsigned long long frames_ = 0;
};

}  // namespace AleRebuild

#define MOD_EXPORT __declspec(dllexport)
extern "C" {
MOD_EXPORT RC::CppUserModBase* start_mod() { return new AleRebuild::Adapter(); }
MOD_EXPORT void uninstall_mod(RC::CppUserModBase* mod) { delete mod; }
}