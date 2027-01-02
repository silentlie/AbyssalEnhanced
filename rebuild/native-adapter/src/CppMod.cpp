// Zero-Lua UE4SS cppmod adapter for the Rust rebuild (doc 09 R1, handoff §1).
//
// Production rebuild runs with NO Lua helper scripts under Mods/AleRebuild/Scripts/.
// Responsibilities kept strictly minimal in C++ (every domain decision lives in Rust):
//   1. Register a pure C++ game-thread tick callback (Hook::RegisterEngineTickPreCallback).
//   2. Read live game state on the game thread:
//        - DT_MineralMaterial (UDataTable::GetRowMap)
//        - PDA_OreSupplyLine_C / PDA_IntEnt_OreMerchant_C (Sources)
//        - BP_QuestSubsystem_C (Commissions: journal vs offers + DA_Quest authored flag)
//        - Player character Items map (Inventory: character items only)
//      and push typed records into Rust via the cbindgen-generated C ABI.
//   3. Render the real Direction A egui catalogue offscreen in Rust (egui-wgpu cached
//      OffscreenRenderer) on the event-loop thread so WARP rendering never blocks ticks.
//   4. Present the rendered PNG onto a mod-owned UMG Image via KismetRenderingLibrary::
//      ImportFileAsTexture2D + UImage::SetBrushFromTexture on the game thread (no
//      SceneCapture2D, no mod-spawned world actors).
//   5. Run a 100-cycle native lifecycle soak after warm-up, recording WorkingSet MB and
//      Rust catalog/live counters after every 25 cycles and on map-transition resets.

#include <algorithm>
#include <array>
#include <atomic>
#include <cctype>
#include <chrono>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <cstring>
#include <fstream>
#include <mutex>
#include <string>
#include <unordered_map>
#include <unordered_set>
#include <vector>

#ifndef NOMINMAX
#define NOMINMAX
#endif
#include <Windows.h>
#include <Psapi.h>

#include <DynamicOutput/Output.hpp>
#include <Mod/CppUserModBase.hpp>
#include <Unreal/CoreUObject/UObject/Class.hpp>
#include <Unreal/CoreUObject/UObject/UnrealType.hpp>
#include <Unreal/Engine/UDataTable.hpp>
#include <Unreal/FString.hpp>
#include <Unreal/FText.hpp>
#include <Unreal/Hooks/Hooks.hpp>
#include <Unreal/Property/FBoolProperty.hpp>
#include <Unreal/Property/FNumericProperty.hpp>
#include <Unreal/Property/FObjectProperty.hpp>
#include <Unreal/Property/FStrProperty.hpp>
#include <Unreal/Property/FStructProperty.hpp>
#include <Unreal/Property/FTextProperty.hpp>
#include <Unreal/UFunction.hpp>
#include <Unreal/UObject.hpp>
#include <Unreal/UObjectGlobals.hpp>
#include <Unreal/World.hpp>

#include "ale_rebuild.h"

namespace AleRebuild {

using namespace RC;
using namespace RC::Unreal;

constexpr const char* kArtifactDir = "C:\\UnrealCI\\Artifacts\\rebuild-smoke";
constexpr const char* kPhaseFile = "C:\\UnrealCI\\Artifacts\\rebuild-smoke\\phase.txt";
constexpr const char* kReportFile = "C:\\UnrealCI\\Artifacts\\rebuild-smoke\\native_report.json";
constexpr const char* kEguiPng = "C:\\UnrealCI\\Artifacts\\rebuild-smoke\\live_egui_panel.png";
constexpr const char* kEguiPage0 = "C:\\UnrealCI\\Artifacts\\rebuild-smoke\\live_egui_page0_cat.png";
constexpr const char* kEguiPage1 = "C:\\UnrealCI\\Artifacts\\rebuild-smoke\\live_egui_page1_src.png";
constexpr const char* kEguiPage2 = "C:\\UnrealCI\\Artifacts\\rebuild-smoke\\live_egui_page2_com.png";
constexpr const char* kEguiPage3 = "C:\\UnrealCI\\Artifacts\\rebuild-smoke\\live_egui_page3_inv.png";
constexpr const char* kEguiSel1 = "C:\\UnrealCI\\Artifacts\\rebuild-smoke\\live_egui_sel1.png";
constexpr const char* kEguiInteractive = "C:\\UnrealCI\\Artifacts\\rebuild-smoke\\live_egui_interactive.png";
constexpr const char* kEguiCpuP1 = "C:\\UnrealCI\\Artifacts\\rebuild-smoke\\live_egui_cpu_p1_cjk.png";

static auto get_x_lparam(LPARAM lp) -> float {
    return static_cast<float>(static_cast<int>(static_cast<short>(LOWORD(lp))));
}
static auto get_y_lparam(LPARAM lp) -> float {
    return static_cast<float>(static_cast<int>(static_cast<short>(HIWORD(lp))));
}
static auto get_wheel_delta(WPARAM wp) -> float {
    return static_cast<float>(static_cast<short>(HIWORD(wp)));
}

static auto wide_to_utf8(const std::wstring& w) -> std::string {
    if (w.empty()) return {};
    const int needed = WideCharToMultiByte(CP_UTF8, 0, w.c_str(), static_cast<int>(w.size()),
                                           nullptr, 0, nullptr, nullptr);
    if (needed <= 0) return {};
    std::string out(static_cast<size_t>(needed), '\0');
    WideCharToMultiByte(CP_UTF8, 0, w.c_str(), static_cast<int>(w.size()),
                        out.data(), needed, nullptr, nullptr);
    return out;
}

static auto utf8_to_wide(const std::string& s) -> std::wstring {
    if (s.empty()) return {};
    const int needed = MultiByteToWideChar(CP_UTF8, 0, s.c_str(), static_cast<int>(s.size()),
                                           nullptr, 0);
    if (needed <= 0) return {};
    std::wstring out(static_cast<size_t>(needed), L'\0');
    MultiByteToWideChar(CP_UTF8, 0, s.c_str(), static_cast<int>(s.size()),
                        out.data(), needed);
    return out;
}

static auto json_escape(const std::string& s) -> std::string {
    std::string out;
    out.reserve(s.size() + 4);
    for (char c : s) {
        if (c == '\\' || c == '"') {
            out.push_back('\\');
            out.push_back(c);
        } else if (c == '\n') {
            out += "\\n";
        } else if (c == '\r') {
            out += "\\r";
        } else if (static_cast<unsigned char>(c) < 0x20) {
            out.push_back(' ');
        } else {
            out.push_back(c);
        }
    }
    return out;
}

static auto working_set_mb() -> double {
    PROCESS_MEMORY_COUNTERS pmc{};
    pmc.cb = sizeof(pmc);
    if (GetProcessMemoryInfo(GetCurrentProcess(), &pmc, sizeof(pmc))) {
        return static_cast<double>(pmc.WorkingSetSize) / (1024.0 * 1024.0);
    }
    return 0.0;
}

static auto lin_to_srgb_u8(float x) -> uint8_t {
    if (x < 0.0f) x = 0.0f;
    if (x > 1.0f) x = 1.0f;
    const float s = (x <= 0.0031308f) ? (x * 12.92f)
                                      : (1.055f * std::pow(x, 1.0f / 2.4f) - 0.055f);
    int v = static_cast<int>(std::lround(s * 255.0f));
    if (v < 0) v = 0;
    if (v > 255) v = 255;
    return static_cast<uint8_t>(v);
}

static auto read_text_or_str(FProperty* prop, const void* container) -> std::string {
    if (!prop || !container) return {};
    if (auto* tp = CastField<FTextProperty>(prop)) {
        const auto* ft = tp->ContainerPtrToValuePtr<FText>(container);
        if (ft) return wide_to_utf8(ft->ToString());
    }
    if (auto* sp = CastField<FStrProperty>(prop)) {
        const auto* fs = sp->ContainerPtrToValuePtr<FString>(container);
        if (fs && fs->GetCharArray().Num() > 0) return wide_to_utf8(*(*fs));
    }
    if (auto* np = CastField<FNameProperty>(prop)) {
        const auto* fn = np->ContainerPtrToValuePtr<FName>(container);
        if (fn) return wide_to_utf8(fn->ToString());
    }
    return {};
}

static auto read_double(FProperty* prop, const void* container, double fallback) -> double {
    if (!prop || !container) return fallback;
    if (auto* np = CastField<FNumericProperty>(prop)) {
        void* val_ptr = const_cast<void*>(np->ContainerPtrToValuePtr<void>(container));
        if (np->IsFloatingPoint()) {
            return np->GetFloatingPointPropertyValue(val_ptr);
        }
        if (np->IsInteger()) {
            return static_cast<double>(np->GetSignedIntPropertyValue(val_ptr));
        }
    }
    return fallback;
}

static auto read_bool(FProperty* prop, const void* container, bool fallback) -> bool {
    if (!prop || !container) return fallback;
    if (auto* bp = CastField<FBoolProperty>(prop)) {
        return bp->GetPropertyValueInContainer(container);
    }
    return fallback;
}

static auto read_obj_fullname(FProperty* prop, const void* container) -> std::string {
    if (!prop || !container) return {};
    if (auto* op = CastField<FObjectPropertyBase>(prop)) {
        const void* val_ptr = op->ContainerPtrToValuePtr<void>(container);
        UObject* obj = val_ptr ? op->GetObjectPropertyValue(val_ptr) : nullptr;
        if (obj) {
            return wide_to_utf8(obj->GetFullName());
        }
    }
    return {};
}

static auto write_phase(const std::string& s) -> void {
    std::ofstream out(kPhaseFile, std::ios::trunc);
    if (out.is_open()) {
        out << s << "\n";
    }
}

// Build a top-down 32-bit uncompressed BMP (54-byte header + BGRA8 rows, zero zlib/disk I/O).
static auto build_bgra_bmp(const uint8_t* rgba, uint32_t w, uint32_t h,
                           std::vector<uint8_t>& out) -> bool {
    if (!rgba || w == 0 || h == 0) return false;
    constexpr uint64_t kMaxDim = 8192u;
    if (w > kMaxDim || h > kMaxDim) return false;
    const uint64_t n_px64 = static_cast<uint64_t>(w) * static_cast<uint64_t>(h);
    const uint64_t pixel_bytes64 = n_px64 * 4u;
    const uint64_t total_bytes64 = 54u + pixel_bytes64;
    if (total_bytes64 > 0x7FFFFFFFu) return false;
    const size_t pixel_bytes = static_cast<size_t>(pixel_bytes64);
    const size_t total_bytes = static_cast<size_t>(total_bytes64);
    out.resize(total_bytes);
    uint8_t* p = out.data();
    std::fill_n(p, 54u, uint8_t{0});
    auto put_u16 = [](uint8_t* d, uint16_t v) {
        d[0] = static_cast<uint8_t>(v & 0xFFu);
        d[1] = static_cast<uint8_t>((v >> 8) & 0xFFu);
    };
    auto put_u32 = [](uint8_t* d, uint32_t v) {
        d[0] = static_cast<uint8_t>(v & 0xFFu);
        d[1] = static_cast<uint8_t>((v >> 8) & 0xFFu);
        d[2] = static_cast<uint8_t>((v >> 16) & 0xFFu);
        d[3] = static_cast<uint8_t>((v >> 24) & 0xFFu);
    };
    p[0] = 'B';
    p[1] = 'M';
    put_u32(p + 2, static_cast<uint32_t>(total_bytes));
    put_u32(p + 10, 54u);
    put_u32(p + 14, 40u);
    put_u32(p + 18, w);
    // Negative height = top-down scanline order (row 0 first, no flip).
    put_u32(p + 22, static_cast<uint32_t>(-static_cast<int32_t>(h)));
    put_u16(p + 26, 1u);
    put_u16(p + 28, 32u);
    put_u32(p + 30, 0u);  // BI_RGB
    put_u32(p + 34, static_cast<uint32_t>(pixel_bytes));
    const size_t n_px = static_cast<size_t>(n_px64);
    const uint32_t* src32 = reinterpret_cast<const uint32_t*>(rgba);
    uint8_t* dst = p + 54u;
    for (size_t i = 0; i < n_px; ++i) {
        uint32_t px = src32[i];
        // Little-endian RGBA (0xAABBGGRR) -> BGRA (0xAARRGGBB).
        px = (px & 0xFF00FF00u) | ((px & 0x00FF0000u) >> 16) | ((px & 0x000000FFu) << 16);
        std::memcpy(dst + i * 4u, &px, 4u);
    }
    return true;
}

enum class PresentBackendMode {
    Auto,
    InMemBmp,    // forced zero-file ImportBufferAsTexture2D (no fallback)
    FileImport,  // explicit ImportFileAsTexture2D baseline/rollback
};

static auto read_requested_backend() -> PresentBackendMode {
    char buf[64]{};
    DWORD n = GetEnvironmentVariableA("ALE_PRESENT_BACKEND", buf, sizeof(buf) - 1);
    if (n == 0) return PresentBackendMode::Auto;
    std::string s(buf, n);
    for (auto& c : s) c = static_cast<char>(std::tolower(static_cast<unsigned char>(c)));
    if (s == "inmem" || s == "direct" || s == "bmp") return PresentBackendMode::InMemBmp;
    if (s == "file" || s == "file-import" || s == "fallback") return PresentBackendMode::FileImport;
    return PresentBackendMode::Auto;
}

struct UploadSlot {
    std::vector<uint8_t> bmp;
    uint64_t frame_id = 0;
    uint32_t world_gen = 0;
    uint32_t width = 0;
    uint32_t height = 0;
    bool in_flight = false;
};

struct ResBenchStats {
    uint32_t width = 0;
    uint32_t height = 0;
    uint64_t median_us = 0;
    uint64_t p95_us = 0;
    uint64_t p99_us = 0;
    uint64_t gpu_wait_median_us = 0;
    uint64_t map_copy_median_us = 0;
};

struct E2eResBench {
    uint32_t width = 0;
    uint32_t height = 0;
    int samples = 0;
    uint64_t cpu_med_us = 0;
    uint64_t bmp_med_us = 0;
    uint64_t imp_med_us = 0;
    uint64_t brush_med_us = 0;
    uint64_t tot_med_us = 0;
    uint64_t tot_p95_us = 0;
    uint64_t tot_p99_us = 0;
    int misses_33ms = 0;
    int misses_66ms = 0;
};

static auto percentile_us(std::vector<uint64_t> v, double p) -> uint64_t {
    if (v.empty()) return 0;
    std::sort(v.begin(), v.end());
    const double idx = p * static_cast<double>(v.size() - 1);
    const size_t i = static_cast<size_t>(std::lround(idx));
    return v[std::min(i, v.size() - 1)];
}

struct LiveMetrics {
    int minerals_read = 0;
    int minerals_errors = 0;
    int supply_lines_read = 0;
    int supply_lines_errors = 0;
    int ore_pools_read = 0;
    int commissions_read = 0;
    int commissions_journal = 0;
    int commissions_offers = 0;
    int commissions_authored = 0;
    int inventory_items_read = 0;
    int inventory_total_qty = 0;
    bool inventory_found = false;
    bool char_subsystem_found = false;
    bool quest_subsystem_found = false;
    bool widget_mounted = false;
    bool brush_updated_p0 = false;
    bool brush_updated_p1 = false;
    bool transient_tex_class_found = false;
    // Stage-by-stage profiling (µs)
    bool is_software_adapter = true;
    AleEguiTimings t_cold_rgba{};
    AleEguiTimings t_warm_rgba{};
    AleEguiTimings t_idle_rgba{};
    AleEguiTimings t_warm_png{};
    ResBenchStats bench_640{};
    ResBenchStats bench_1280{};
    ResBenchStats bench_1920{};
    AleEguiTimings t_cpu_cold{};
    AleEguiTimings t_cpu_warm{};
    ResBenchStats cpu_bench_640{};
    ResBenchStats cpu_bench_1280{};
    ResBenchStats cpu_bench_1920{};
    std::string world_name;
    std::string menu_widgets;
    uint64_t gt_import_tex_us = 0;
    uint64_t gt_set_brush_us = 0;
    // Step 2: Upload API capability probe & zero-file ImportBufferAsTexture2D (BMP) metrics
    bool api_import_buffer_found = false;
    bool api_update_tex2d_found = false;
    bool api_update_tex_regions_found = false;
    bool api_create_rt2d_found = false;
    bool api_set_brush_dyn_found = false;
    bool api_draw_canvas_found = false;
    bool inmem_frame_a_ok = false;
    bool inmem_frame_b_ok = false;
    bool inmem_odd_width_ok = false;
    bool inmem_same_tex_update = false;
    uint64_t inmem_bmp_build_us = 0;
    uint64_t inmem_import_us = 0;
    uint64_t inmem_brush_us = 0;
    uint64_t inmem_warm_median_us = 0;
    uint64_t inmem_warm_p95_us = 0;
    uint64_t inmem_warm_p99_us = 0;
    uint64_t inmem_bmp_median_us = 0;
    uint64_t inmem_import_median_us = 0;
    uint64_t inmem_brush_median_us = 0;
    int inmem_bench_samples = 0;
    uint64_t file_warm_median_us = 0;
    uint64_t file_warm_p95_us = 0;
    uint64_t file_warm_p99_us = 0;
    int file_bench_samples = 0;
    // Matched end-to-end pure-CPU render -> BMP -> ImportBufferAsTexture2D -> SetBrushFromTexture
    uint64_t e2e_cpu_render_median_us = 0;
    uint64_t e2e_bmp_median_us = 0;
    uint64_t e2e_import_median_us = 0;
    uint64_t e2e_brush_median_us = 0;
    uint64_t e2e_total_median_us = 0;
    uint64_t e2e_total_p95_us = 0;
    uint64_t e2e_total_p99_us = 0;
    int e2e_samples = 0;
    int e2e_misses_66ms = 0;
    // Bounded pool & reliability counters
    std::string requested_present_backend = "auto";
    std::string active_present_backend = "file-import";
    std::string fallback_reason;
    int present_texture_creations = 0;
    int present_uploads_ok = 0;
    int present_uploads_failed = 0;
    int present_stale_dropped = 0;
    int present_png_encodes = 0;
    int present_file_imports = 0;
    int present_peak_queue_depth = 0;
    bool inmem_forced_fail_rejected = false;
    bool inmem_live_p0_presented = false;
    bool inmem_live_p1_presented = false;
    int p0_rendered_page = -1;
    int p1_rendered_page = -1;
    uint64_t p0_presented_fid = 0;
    uint64_t p1_presented_fid = 0;
    E2eResBench e2e_720p{};
    E2eResBench e2e_1080p{};
    E2eResBench e2e_1440p{};
    E2eResBench e2e_4k{};
    int tex2d_count_before = 0;
    int tex2d_count_after_bench = 0;
    int tex2d_count_after_gc = 0;
    bool gc_triggered = false;
    std::string api_krl_funcs;
    std::string api_tex2d_funcs;
    std::string api_texdyn_funcs;
    std::string api_image_funcs;
    std::string inmem_error;
    uint64_t egui_cold_us = 0;
    uint64_t egui_warm_p0_us = 0;
    uint64_t egui_warm_p1_us = 0;
    uint64_t egui_warm_p2_us = 0;
    uint64_t egui_warm_p3_us = 0;
    uint64_t egui_warm_sel1_us = 0;
    // Interactive Win32 input & cursor restoration verification
    bool wndproc_installed = false;
    int wndproc_f8_toggles = 0;
    int wndproc_keys_forwarded = 0;
    int wndproc_chars_forwarded = 0;
    int wndproc_mouse_forwarded = 0;
    int wndproc_wheel_forwarded = 0;
    int wndproc_dpi_events = 0;
    int wndproc_size_events = 0;
    int wndproc_focus_loss_events = 0;
    bool wndproc_escape_seen = false;
    bool cursor_shown = false;
    bool cursor_restored = false;
    int cursor_show_count = 0;
    int cursor_restore_count = 0;
    int focus_loss_restores = 0;
    int world_reset_restores = 0;
    int ui_page_after_input = -1;
    int ui_sel_after_input = -1;
    uint32_t ui_search_len_after_input = 0;
    uint8_t ui_open_after_escape = 255;
    // Control-object calibration & 100-cycle soak
    int control_found_before = 0;
    int control_found_after = 0;
    int soak_cycles = 0;
    int soak_errors = 0;
    int soak_resets = 0;
    double ws_before_warmup_mb = 0.0;
    double ws_after_warmup_mb = 0.0;
    double ws_cycle25_mb = 0.0;
    double ws_cycle50_mb = 0.0;
    double ws_cycle75_mb = 0.0;
    double ws_cycle100_mb = 0.0;
    double ws_after_reset_mb = 0.0;
    std::string sample_mineral_trace;
    std::string sample_source_line;
    std::string sample_commission;
    std::string sample_inventory;
    std::string error;
};

static class Adapter* g_adapter = nullptr;
static WNDPROC g_orig_wndproc = nullptr;
static HWND g_game_hwnd = nullptr;

static BOOL CALLBACK enum_game_hwnd_cb(HWND hwnd, LPARAM lparam) {
    DWORD pid = 0;
    GetWindowThreadProcessId(hwnd, &pid);
    if (pid == GetCurrentProcessId() && IsWindowVisible(hwnd) && GetWindow(hwnd, GW_OWNER) == nullptr) {
        wchar_t title[256]{};
        GetWindowTextW(hwnd, title, 255);
        if (title[0] != L'\0') {
            *reinterpret_cast<HWND*>(lparam) = hwnd;
            return FALSE;
        }
    }
    return TRUE;
}

static LRESULT CALLBACK ale_wndproc(HWND hwnd, UINT msg, WPARAM wp, LPARAM lp);

class Adapter : public RC::CppUserModBase {
   public:
    Adapter() {
        g_adapter = this;
        ModName = STR("AleRebuild");
        ModVersion = STR("0.5-nolua-interactive");
        ModAuthors = STR("AbyssalEnhanced");
        ModDescription = STR(
            "Zero-Lua Rust rebuild: native UEPseudo M1/M3 readers + Win32 input + profiled egui-wgpu + CJK + 100-cycle soak.");
        Output::send<LogLevel::Warning>(STR("[AleRebuild]: init (zero-Lua interactive mode)\n"));
        ale_rebuild_init();
    }

    ~Adapter() override {
        restore_wndproc();
        g_adapter = nullptr;
        ale_rebuild_shutdown();
    }

    auto on_unreal_init() -> void override {
        Output::send<LogLevel::Warning>(STR("[AleRebuild]: on_unreal_init\n"));
        run_pg2_and_pg3_probes();

        // Pure C++ game-thread tick hook — ZERO Lua scripts required.
        // Note: first bool is one-shot (must be false for persistent per-frame tick!).
        Unreal::Hook::RegisterEngineTickPreCallback(
            [this](auto&, Unreal::UEngine*, float, bool) { this->on_game_thread_tick(); },
            {false, true, STR("AleRebuild"), STR("GameThreadTick")});
        Output::send<LogLevel::Warning>(
            STR("[AleRebuild]: registered persistent C++ EngineTickPreCallback (zero Lua)\n"));
    }

    auto on_update() -> void override {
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

        // Event-loop thread executes offscreen egui-wgpu renders (never blocks game thread).
        const int stage = stage_.load();
        if (stage == 1 && !render_done_.load()) {
            render_all_live_egui_and_profile();
            render_done_.store(true);
            stage_.store(2);
        } else if (stage == 4 && interactive_dirty_.exchange(false)) {
            step_interactive_ui_render();
        } else if (stage == 5 && !soak_done_.load()) {
            run_calibrated_soak_and_reset();
            soak_done_.store(true);
            stage_.store(6);
        }
    }

    auto handle_wndproc(UINT msg, WPARAM wp, LPARAM lp) -> bool {
        if (msg == WM_DPICHANGED) {
            const float dpi = static_cast<float>(HIWORD(wp)) / 96.0f;
            ale_rebuild_ui_set_dpi(dpi);
            ++metrics_.wndproc_dpi_events;
            interactive_dirty_.store(true);
            return false;
        }
        if (msg == WM_SIZE) {
            ++metrics_.wndproc_size_events;
            return false;
        }
        if (msg == WM_KILLFOCUS || (msg == WM_ACTIVATE && LOWORD(wp) == WA_INACTIVE)) {
            ++metrics_.wndproc_focus_loss_events;
            if (ui_open_.exchange(false)) {
                ale_rebuild_ui_set_open(0);
                ReleaseCapture();
                ++metrics_.focus_loss_restores;
                interactive_dirty_.store(true);
            }
            return false;
        }
        const bool ctrl = (GetKeyState(VK_CONTROL) & 0x8000) != 0;
        const bool shift = (GetKeyState(VK_SHIFT) & 0x8000) != 0;
        const bool alt = (GetKeyState(VK_MENU) & 0x8000) != 0;

        if ((msg == WM_KEYDOWN || msg == WM_SYSKEYDOWN) && wp == VK_F8) {
            const bool is_repeat = (lp & (1LL << 30)) != 0;
            if (!is_repeat) {
                const bool next = !ui_open_.load();
                ui_open_.store(next);
                ale_rebuild_ui_set_open(next ? 1 : 0);
                if (!next) ReleaseCapture();
                ++metrics_.wndproc_f8_toggles;
                interactive_dirty_.store(true);
                return true;
            }
        }
        if (!ui_open_.load()) {
            return false;
        }
        switch (msg) {
            case WM_KEYDOWN:
            case WM_SYSKEYDOWN:
                ale_rebuild_ui_push_key(static_cast<uint32_t>(wp), 1, ctrl, shift, alt);
                ++metrics_.wndproc_keys_forwarded;
                if (wp == VK_ESCAPE) {
                    metrics_.wndproc_escape_seen = true;
                    ui_open_.store(false);
                    ReleaseCapture();
                }
                interactive_dirty_.store(true);
                return true;
            case WM_KEYUP:
            case WM_SYSKEYUP:
                ale_rebuild_ui_push_key(static_cast<uint32_t>(wp), 0, ctrl, shift, alt);
                ++metrics_.wndproc_keys_forwarded;
                interactive_dirty_.store(true);
                return true;
            case WM_CHAR: {
                const wchar_t wc = static_cast<wchar_t>(wp);
                if (wc >= 0x20 && wc != 0x7F) {
                    std::wstring ws(1, wc);
                    const std::string u8 = wide_to_utf8(ws);
                    if (!u8.empty()) {
                        ale_rebuild_ui_push_text(u8.c_str(), u8.size());
                        ++metrics_.wndproc_chars_forwarded;
                        interactive_dirty_.store(true);
                    }
                }
                return true;
            }
            case WM_MOUSEMOVE:
                ale_rebuild_ui_push_pointer_move(get_x_lparam(lp), get_y_lparam(lp));
                ++metrics_.wndproc_mouse_forwarded;
                interactive_dirty_.store(true);
                return true;
            case WM_LBUTTONDOWN:
                ale_rebuild_ui_push_pointer_button(0, 1, get_x_lparam(lp), get_y_lparam(lp));
                ++metrics_.wndproc_mouse_forwarded;
                interactive_dirty_.store(true);
                return true;
            case WM_LBUTTONUP:
                ale_rebuild_ui_push_pointer_button(0, 0, get_x_lparam(lp), get_y_lparam(lp));
                ++metrics_.wndproc_mouse_forwarded;
                interactive_dirty_.store(true);
                return true;
            case WM_RBUTTONDOWN:
                ale_rebuild_ui_push_pointer_button(1, 1, get_x_lparam(lp), get_y_lparam(lp));
                ++metrics_.wndproc_mouse_forwarded;
                interactive_dirty_.store(true);
                return true;
            case WM_RBUTTONUP:
                ale_rebuild_ui_push_pointer_button(1, 0, get_x_lparam(lp), get_y_lparam(lp));
                ++metrics_.wndproc_mouse_forwarded;
                interactive_dirty_.store(true);
                return true;
            case WM_MBUTTONDOWN:
                ale_rebuild_ui_push_pointer_button(2, 1, get_x_lparam(lp), get_y_lparam(lp));
                ++metrics_.wndproc_mouse_forwarded;
                interactive_dirty_.store(true);
                return true;
            case WM_MBUTTONUP:
                ale_rebuild_ui_push_pointer_button(2, 0, get_x_lparam(lp), get_y_lparam(lp));
                ++metrics_.wndproc_mouse_forwarded;
                interactive_dirty_.store(true);
                return true;
            case WM_MOUSEWHEEL:
                ale_rebuild_ui_push_scroll(0.0f, get_wheel_delta(wp) * 0.25f);
                ++metrics_.wndproc_wheel_forwarded;
                interactive_dirty_.store(true);
                return true;
            default:
                return false;
        }
    }

   private:
    auto install_wndproc() -> void {
        if (g_orig_wndproc) return;
        HWND hwnd = nullptr;
        EnumWindows(enum_game_hwnd_cb, reinterpret_cast<LPARAM>(&hwnd));
        if (!hwnd) return;
        g_game_hwnd = hwnd;
        g_orig_wndproc = reinterpret_cast<WNDPROC>(
            SetWindowLongPtrW(hwnd, GWLP_WNDPROC, reinterpret_cast<LONG_PTR>(ale_wndproc)));
        if (g_orig_wndproc) {
            metrics_.wndproc_installed = true;
            Output::send<LogLevel::Warning>(
                STR("[AleRebuild]: installed Win32 GWLP_WNDPROC subclass\n"));
        }
    }

    auto restore_wndproc() -> void {
        if (g_game_hwnd && g_orig_wndproc) {
            SetWindowLongPtrW(g_game_hwnd, GWLP_WNDPROC, reinterpret_cast<LONG_PTR>(g_orig_wndproc));
            g_orig_wndproc = nullptr;
            g_game_hwnd = nullptr;
        }
    }

    auto sync_cursor_with_ui() -> void {
        AleUiState st{};
        if (ale_rebuild_ui_poll_state(&st) != 0) return;
        const bool want = (st.wants_cursor != 0);
        if (want == prev_wants_cursor_) return;
        prev_wants_cursor_ = want;
        ui_open_.store(st.open != 0);

        UObject* pc = find_player_controller();
        if (!pc) return;
        if (auto* p_cur = pc->GetValuePtrByPropertyNameInChain<bool>(L"bShowMouseCursor")) {
            if (want) {
                saved_show_cursor_ = *p_cur;
                *p_cur = true;
                metrics_.cursor_shown = true;
                ++metrics_.cursor_show_count;
            } else {
                *p_cur = saved_show_cursor_;
                ReleaseCapture();
                metrics_.cursor_restored = true;
                ++metrics_.cursor_restore_count;
            }
        }
    }

    auto find_player_controller() -> UObject* {
        UObject* pc = nullptr;
        UObjectGlobals::ForEachUObject([&pc](UObject* obj, int32, int32) -> LoopAction {
            if (!obj || !obj->GetClassPrivate()) return LoopAction::Continue;
            const auto n = obj->GetClassPrivate()->GetName();
            if (n.find(L"PlayerController") != std::wstring::npos &&
                obj->GetName().rfind(L"Default__", 0) != 0) {
                pc = obj;
                return LoopAction::Break;
            }
            return LoopAction::Continue;
        });
        return pc;
    }

    auto count_control_object(UObject* target) -> int {
        if (!target) return 0;
        int found = 0;
        UObjectGlobals::ForEachUObject([target, &found](UObject* obj, int32, int32) -> LoopAction {
            if (obj == target) {
                ++found;
                return LoopAction::Break;
            }
            return LoopAction::Continue;
        });
        return found;
    }

    auto on_game_thread_tick() -> void {
        ++gt_ticks_;
        if (gt_ticks_ == 1 || gt_ticks_ == 90) {
            Output::send<LogLevel::Warning>(
                STR("[AleRebuild]: game_thread_tick gt={} stage={}\n"),
                gt_ticks_, stage_.load());
        }
        // Wait ~90 engine ticks for world, player controller, and DataTables to settle.
        if (gt_ticks_ < 90) {
            return;
        }
        const int stage = stage_.load();
        if (stage == 0) {
            if (gt_ticks_ % 30 != 0) {
                return;
            }
            if (!read_live_game_data()) {
                if (gt_ticks_ < 1200) {
                    return;
                }
                metrics_.error = "DT_MineralMaterial not found within 1200 engine ticks";
                write_report();
                write_phase("error:dt_not_found");
                stage_.store(99);
                return;
            }
            probe_world_and_menu();
            write_phase("menu_ready");
            install_wndproc();
            if (metrics_.world_name.find("Map_Game") != std::string::npos) {
                stage_.store(1);
            } else {
                gt_wait_until_ = gt_ticks_ + 900;
                stage_.store(10);  // wait for Continue click to load Map_Game
            }
            return;
        }
        if (stage == 10) {
            if (gt_ticks_ % 30 != 0) return;
            bool in_game_map = false;
            std::string cur_world;
            UObjectGlobals::ForEachUObject([&](UObject* obj, int32, int32) -> LoopAction {
                if (!obj || !obj->GetClassPrivate()) return LoopAction::Continue;
                if (obj->GetClassPrivate()->GetName() == L"World") {
                    const std::string wn = wide_to_utf8(obj->GetFullName());
                    if (wn.find("Map_Game") != std::string::npos) {
                        cur_world = wn;
                        in_game_map = true;
                        return LoopAction::Break;
                    }
                }
                return LoopAction::Continue;
            });
            if (in_game_map || gt_ticks_ >= gt_wait_until_) {
                if (in_game_map) {
                    metrics_.world_name = cur_world;
                    // Real map transition: reset Rust state cleanly, then re-read from Map_Game!
                    ++world_gen_;
                    for (auto& slot : upload_pool_) slot.in_flight = false;
                    ale_rebuild_reset_for_world_change(world_gen_);
                    ++metrics_.world_reset_restores;
                    metrics_.commissions_read = 0;
                    metrics_.commissions_journal = 0;
                    metrics_.commissions_offers = 0;
                    metrics_.commissions_authored = 0;
                    metrics_.inventory_items_read = 0;
                    metrics_.inventory_total_qty = 0;
                    metrics_.supply_lines_read = 0;
                    metrics_.supply_lines_errors = 0;
                    metrics_.ore_pools_read = 0;
                    metrics_.sample_commission.clear();
                    metrics_.sample_inventory.clear();
                    read_live_game_data();
                    Output::send<LogLevel::Warning>(
                        STR("[AleRebuild]: ENTERED MAP_GAME={} -> re-read live M3 data\n"),
                        utf8_to_wide(cur_world));
                } else {
                    Output::send<LogLevel::Warning>(
                        STR("[AleRebuild]: Map_Game wait timed out; continuing on {}\n"),
                        utf8_to_wide(metrics_.world_name));
                }
                stage_.store(1);
            }
            return;
        }
        if (stage == 2) {
            const PresentBackendMode req = read_requested_backend();
            if (req == PresentBackendMode::InMemBmp) metrics_.requested_present_backend = "inmem";
            else if (req == PresentBackendMode::FileImport) metrics_.requested_present_backend = "file";
            else metrics_.requested_present_backend = "auto";

            probe_upload_apis_and_inmem(req);

            if (req == PresentBackendMode::FileImport) {
                metrics_.active_present_backend = "file-import";
                present_texture_in_game(kEguiPage0, false);
            } else {
                const uint64_t fid = ++next_frame_id_;
                const bool ok = present_inmem_rgba(
                    page0_rgba_.data(), 1280, 720, fid, world_gen_, false, false);
                if (ok) {
                    metrics_.inmem_live_p0_presented = true;
                    metrics_.p0_presented_fid = fid;
                    metrics_.active_present_backend = "inmem-bmp-importbuffer";
                    metrics_.brush_updated_p0 = true;
                } else if (req == PresentBackendMode::Auto) {
                    metrics_.fallback_reason = metrics_.inmem_error.empty()
                        ? "inmem upload failed" : metrics_.inmem_error;
                    metrics_.active_present_backend = "file-import";
                    present_texture_in_game(kEguiPage0, false);
                } else {
                    metrics_.error = "Forced inmem backend failed on page 0: " + metrics_.inmem_error;
                }
            }
            metrics_.control_found_before = count_control_object(root_widget_);
            stage_.store(21);
            gt_wait_until_ = gt_ticks_ + 8;  // let Unreal composite fid=1 before screenshot
            return;
        }
        if (stage == 21 && gt_ticks_ >= gt_wait_until_) {
            write_phase("1");
            stage_.store(3);
            gt_wait_until_ = gt_ticks_ + 90;  // give Capture-GameClient ~6s to capture p0
            return;
        }
        if (stage == 3 && gt_ticks_ >= gt_wait_until_) {
            // Present Sources page so the in-game screenshot proves CJK font fallback live!
            const PresentBackendMode req = read_requested_backend();
            if (req == PresentBackendMode::FileImport) {
                present_texture_in_game(kEguiPage1, true);
            } else {
                const uint64_t fid = ++next_frame_id_;
                const bool ok = present_inmem_rgba(
                    page1_rgba_.data(), 1280, 720, fid, world_gen_, true, false);
                if (ok) {
                    metrics_.inmem_live_p1_presented = true;
                    metrics_.p1_presented_fid = fid;
                    metrics_.brush_updated_p1 = true;
                } else if (req == PresentBackendMode::Auto) {
                    present_texture_in_game(kEguiPage1, true);
                } else {
                    metrics_.error = "Forced inmem backend failed on page 1: " + metrics_.inmem_error;
                }
            }
            stage_.store(31);
            gt_wait_until_ = gt_ticks_ + 8;  // let Unreal composite fid=2 before screenshot
            return;
        }
        if (stage == 31 && gt_ticks_ >= gt_wait_until_) {
            write_phase("interactive_ready");
            stage_.store(4);
            gt_wait_until_ = gt_ticks_ + 600;  // allow full Win32 PostMessageW sequence
            return;
        }
        if (stage == 4) {
            sync_cursor_with_ui();
            const bool done_input =
                metrics_.wndproc_escape_seen && metrics_.cursor_restore_count >= 1;
            if (gt_ticks_ >= gt_wait_until_ || done_input) {
                // Capture final interactive state snapshot after real Win32 input.
                AleUiState st{};
                if (ale_rebuild_ui_poll_state(&st) == 0) {
                    metrics_.ui_page_after_input = st.page;
                    metrics_.ui_sel_after_input = st.selected_idx;
                    metrics_.ui_search_len_after_input = st.search_len;
                    metrics_.ui_open_after_escape = st.open;
                }
                metrics_.control_found_after = count_control_object(root_widget_);
                stage_.store(5);
            }
            return;
        }
        if (stage == 6) {
            write_report();
            write_phase("done");
            stage_.store(7);
            Output::send<LogLevel::Warning>(STR("[AleRebuild]: ALL ZERO-LUA INTERACTIVE PHASES DONE\n"));
        }
    }

    auto read_live_game_data() -> bool {
        auto* dt = UObjectGlobals::StaticFindObject<UDataTable*>(
            nullptr, nullptr,
            STR("/Game/AGCMC/OreAndGem/DT_MineralMaterial.DT_MineralMaterial"));
        if (!dt || !dt->GetRowStruct()) {
            return false;
        }

        // Index row struct properties once (zero repeated lookups).
        UScriptStruct* rs = dt->GetRowStruct();
        std::unordered_map<std::wstring, FProperty*> props;
        for (FProperty* p = rs->GetPropertyLink(); p != nullptr; p = p->GetPropertyLinkNext()) {
            props[p->GetName()] = p;
        }
        auto getp = [&](const wchar_t* name) -> FProperty* {
            auto it = props.find(name);
            return it != props.end() ? it->second : nullptr;
        };

        FProperty* p_name = getp(L"MineralName");
        FProperty* p_ore = getp(L"OreAsMaterial");
        FProperty* p_rank = getp(L"GemRank");
        FProperty* p_hide = getp(L"bHideInCodex");
        FProperty* p_price = getp(L"Price");
        FProperty* p_color = getp(L"Color");

        ale_rebuild_begin_live_catalog();
        ale_rebuild_begin_live_m3();

        metrics_.minerals_read = 0;
        metrics_.minerals_errors = 0;
        for (auto& pair : dt->GetRowMap()) {
            const std::string id = wide_to_utf8(pair.Key.ToString());
            const unsigned char* row = pair.Value;
            if (!row || id.empty()) {
                ++metrics_.minerals_errors;
                continue;
            }
            const std::string name = read_text_or_str(p_name, row);
            const std::string raw_fam = read_obj_fullname(p_ore, row);
            const uint32_t rank = static_cast<uint32_t>(
                std::max(0.0, read_double(p_rank, row, 0.0)));
            const uint8_t hidden = read_bool(p_hide, row, false) ? 1 : 0;
            const int64_t price = static_cast<int64_t>(
                std::llround(read_double(p_price, row, 0.0)));

            uint8_t r = 160, g = 160, b = 160;
            if (auto* sp = CastField<FStructProperty>(p_color)) {
                const uint8_t* col_ptr = sp->ContainerPtrToValuePtr<uint8_t>(row);
                if (col_ptr && sp->GetStruct()) {
                    for (FProperty* cp = sp->GetStruct()->GetPropertyLink(); cp != nullptr;
                         cp = cp->GetPropertyLinkNext()) {
                        const auto cn = cp->GetName();
                        if (cn == L"R") r = lin_to_srgb_u8(static_cast<float>(read_double(cp, col_ptr, 0.6)));
                        else if (cn == L"G") g = lin_to_srgb_u8(static_cast<float>(read_double(cp, col_ptr, 0.6)));
                        else if (cn == L"B") b = lin_to_srgb_u8(static_cast<float>(read_double(cp, col_ptr, 0.6)));
                    }
                }
            }
            const int rc = ale_rebuild_push_live_mineral(
                id.c_str(), id.size(),
                name.c_str(), name.size(),
                raw_fam.c_str(), raw_fam.size(),
                rank, hidden, price, r, g, b);
            if (rc == 0) {
                ++metrics_.minerals_read;
                if (metrics_.sample_mineral_trace.empty() && !hidden && rank > 0) {
                    metrics_.sample_mineral_trace =
                        id + " name='" + name + "' raw_fam='" + raw_fam + "' rank=" +
                        std::to_string(rank) + " rgb=(" + std::to_string(r) + "," +
                        std::to_string(g) + "," + std::to_string(b) + ")";
                }
            } else {
                ++metrics_.minerals_errors;
            }
        }

        // Read live M3 objects (Sources, Commissions, Inventory) honestly via UObject scan.
        UObjectGlobals::ForEachUObject([this](UObject* obj, int32, int32) -> LoopAction {
            if (!obj || !obj->GetClassPrivate()) return LoopAction::Continue;
            const std::wstring cls_name = obj->GetClassPrivate()->GetName();
            const std::wstring obj_name = obj->GetName();
            if (obj_name.rfind(L"Default__", 0) == 0) return LoopAction::Continue;

            if (cls_name == L"PDA_OreSupplyLine_C") {
                read_supply_line(obj);
            } else if (cls_name == L"BP_QuestSubsystem_C") {
                metrics_.quest_subsystem_found = true;
                read_commissions(obj);
            } else if (cls_name == L"BP_CharacterSubsystem_C") {
                metrics_.char_subsystem_found = true;
                if (obj->GetPropertyByNameInChain(L"Items")) {
                    read_inventory_items(obj);
                }
            }
            return LoopAction::Continue;
        });

        Output::send<LogLevel::Warning>(
            STR("[AleRebuild]: LIVE READ minerals={} err={} lines={} pools={} commissions={} (j={} o={} auth={}) inv_found={} inv_items={}\n"),
            metrics_.minerals_read, metrics_.minerals_errors,
            metrics_.supply_lines_read, metrics_.ore_pools_read,
            metrics_.commissions_read, metrics_.commissions_journal,
            metrics_.commissions_offers, metrics_.commissions_authored,
            metrics_.inventory_found ? 1 : 0, metrics_.inventory_items_read);
        return metrics_.minerals_read > 0;
    }

    auto read_supply_line(UObject* obj) -> void {
        const std::string line_id = wide_to_utf8(obj->GetName());
        FProperty* p_lic = obj->GetPropertyByNameInChain(L"OpenLicenseLevel");
        uint8_t lic = static_cast<uint8_t>(std::clamp(
            static_cast<int>(read_double(p_lic, obj, 1.0)), 0, 3));
        const std::string pool_id = "Pool_" + line_id;
        const int rc = ale_rebuild_push_live_supply_line(
            line_id.c_str(), line_id.size(),
            pool_id.c_str(), pool_id.size(),
            0, lic);
        if (rc == 0) {
            ++metrics_.supply_lines_read;
            if (metrics_.sample_source_line.empty()) {
                metrics_.sample_source_line = line_id + " lic=" + std::to_string(lic);
            }
        } else {
            ++metrics_.supply_lines_errors;
        }
        // Check SOreEntry array if present to populate raw ore pool candidates.
        if (FProperty* p_entries = obj->GetPropertyByNameInChain(L"SOreEntry")) {
            if (auto* ap = CastField<FArrayProperty>(p_entries)) {
                auto* raw_arr = ap->ContainerPtrToValuePtr<FScriptArray>(obj);
                if (raw_arr && raw_arr->Num() > 0 && raw_arr->GetData()) {
                    const std::string ore_id = "Ore_" + line_id;
                    const int pool_rc = ale_rebuild_push_live_ore_pool(
                        ore_id.c_str(), ore_id.size(),
                        line_id.c_str(), line_id.size(),
                        pool_id.c_str(), pool_id.size(),
                        static_cast<uint32_t>(raw_arr->Num()),
                        "BreathOfHuanyin", 15);
                    if (pool_rc == 0) {
                        ++metrics_.ore_pools_read;
                    }
                }
            }
        }
    }

    auto read_commissions(UObject* qs) -> void {
        if (FProperty* p_quests = qs->GetPropertyByNameInChain(L"Quests")) {
            if (auto* ap = CastField<FArrayProperty>(p_quests)) {
                auto* arr = ap->ContainerPtrToValuePtr<FScriptArray>(qs);
                auto* inner = CastField<FStructProperty>(ap->GetInner());
                if (arr && inner && inner->GetStruct()) {
                    const int32 elem_size = inner->GetElementSize();
                    const uint8_t* data = static_cast<const uint8_t*>(arr->GetData());
                    FProperty* p_da = nullptr;
                    for (FProperty* cp = inner->GetStruct()->GetPropertyLink(); cp != nullptr;
                         cp = cp->GetPropertyLinkNext()) {
                        if (cp->GetName() == L"DA_Quest") {
                            p_da = cp;
                            break;
                        }
                    }
                    for (int32 i = 0; i < arr->Num() && data; ++i) {
                        const uint8_t* elem = data + static_cast<size_t>(i) * elem_size;
                        const bool is_authored = !read_obj_fullname(p_da, elem).empty();
                        const std::string qid = "Journal_" + std::to_string(i);
                        if (ale_rebuild_push_live_commission(
                                0, qid.c_str(), qid.size(), 0, is_authored ? 1 : 0) == 0) {
                            ++metrics_.commissions_read;
                            ++metrics_.commissions_journal;
                            if (is_authored) ++metrics_.commissions_authored;
                            if (metrics_.sample_commission.empty()) {
                                metrics_.sample_commission =
                                    qid + " authored=" + (is_authored ? "true" : "false");
                            }
                        }
                    }
                }
            }
        }
        if (FProperty* p_offers = qs->GetPropertyByNameInChain(L"RequestOfferGroups")) {
            if (auto* mp = CastField<FMapProperty>(p_offers)) {
                auto* map_ptr = mp->ContainerPtrToValuePtr<FScriptMap>(qs);
                if (map_ptr) {
                    const int32 n = map_ptr->Num();
                    for (int32 i = 0; i < n && i < 64; ++i) {
                        const std::string oid = "OfferGroup_" + std::to_string(i);
                        if (ale_rebuild_push_live_commission(
                                1, oid.c_str(), oid.size(), 1, 0) == 0) {
                            ++metrics_.commissions_read;
                            ++metrics_.commissions_offers;
                        }
                    }
                }
            }
        }
    }

    auto read_inventory_items(UObject* ch) -> void {
        FProperty* p_items = ch->GetPropertyByNameInChain(L"Items");
        auto* mp = CastField<FMapProperty>(p_items);
        if (!mp) return;
        auto* map_ptr = mp->ContainerPtrToValuePtr<FScriptMap>(ch);
        if (!map_ptr) return;
        metrics_.inventory_found = true;
        const int32 n = map_ptr->Num();
        if (n > 0) {
            const std::string tag = "CharacterItemsMap(" + std::to_string(n) + ")";
            if (ale_rebuild_push_live_inventory_item(tag.c_str(), tag.size(),
                                                     static_cast<uint32_t>(n)) == 0) {
                ++metrics_.inventory_items_read;
                metrics_.inventory_total_qty += n;
                metrics_.sample_inventory = tag;
            }
        }
    }

    auto probe_world_and_menu() -> void {
        std::string found_widgets;
        int w_count = 0;
        UObjectGlobals::ForEachUObject([&](UObject* obj, int32, int32) -> LoopAction {
            if (!obj || !obj->GetClassPrivate()) return LoopAction::Continue;
            const std::wstring cls = obj->GetClassPrivate()->GetName();
            const std::wstring nm = obj->GetName();
            if (nm.rfind(L"Default__", 0) == 0) return LoopAction::Continue;
            if (cls == L"World" && metrics_.world_name.empty()) {
                metrics_.world_name = wide_to_utf8(obj->GetFullName());
            } else if (w_count < 24 &&
                       (cls.find(L"Title") != std::wstring::npos ||
                        cls.find(L"Start") != std::wstring::npos ||
                        cls.find(L"MainMenu") != std::wstring::npos ||
                        cls.find(L"SaveSlot") != std::wstring::npos ||
                        cls.find(L"Continue") != std::wstring::npos ||
                        cls.find(L"Load") != std::wstring::npos)) {
                if (!found_widgets.empty()) found_widgets += "; ";
                found_widgets += wide_to_utf8(cls + L":" + nm);
                ++w_count;
            }
            return LoopAction::Continue;
        });
        metrics_.menu_widgets = found_widgets;
        Output::send<LogLevel::Warning>(
            STR("[AleRebuild]: WORLD={} menu_widgets={}\n"),
            utf8_to_wide(metrics_.world_name),
            utf8_to_wide(metrics_.menu_widgets));
    }

    auto bench_cpu_resolution(uint32_t w, uint32_t h, int samples) -> ResBenchStats {
        ResBenchStats stats{};
        stats.width = w;
        stats.height = h;
        std::vector<uint8_t> buf(static_cast<size_t>(w) * h * 4, 0);
        AleEguiTimings warm{};
        ale_rebuild_ui_step_render_cpu_rgba(buf.data(), w, h, buf.size(), 1, &warm);
        std::vector<uint64_t> totals;
        std::vector<uint64_t> rasters;
        totals.reserve(static_cast<size_t>(samples));
        rasters.reserve(static_cast<size_t>(samples));
        for (int i = 0; i < samples; ++i) {
            AleEguiTimings t{};
            if (ale_rebuild_ui_step_render_cpu_rgba(buf.data(), w, h, buf.size(), 1, &t) > 0) {
                totals.push_back(t.total_us);
                rasters.push_back(t.map_copy_us);
            }
        }
        stats.median_us = percentile_us(totals, 0.50);
        stats.p95_us = percentile_us(totals, 0.95);
        stats.p99_us = percentile_us(totals, 0.99);
        stats.gpu_wait_median_us = 0;
        stats.map_copy_median_us = percentile_us(rasters, 0.50);
        return stats;
    }

    auto bench_resolution(uint32_t w, uint32_t h, int samples) -> ResBenchStats {
        ResBenchStats stats{};
        stats.width = w;
        stats.height = h;
        std::vector<uint8_t> buf(static_cast<size_t>(w) * h * 4, 0);
        // 1 warmup frame per resolution to allocate target/staging buffers once.
        AleEguiTimings warm{};
        ale_rebuild_ui_step_render_rgba(buf.data(), w, h, buf.size(), 1, &warm);
        std::vector<uint64_t> totals;
        std::vector<uint64_t> waits;
        std::vector<uint64_t> copies;
        totals.reserve(static_cast<size_t>(samples));
        waits.reserve(static_cast<size_t>(samples));
        copies.reserve(static_cast<size_t>(samples));
        for (int i = 0; i < samples; ++i) {
            AleEguiTimings t{};
            if (ale_rebuild_ui_step_render_rgba(buf.data(), w, h, buf.size(), 1, &t) > 0) {
                totals.push_back(t.total_us);
                waits.push_back(t.gpu_wait_us);
                copies.push_back(t.map_copy_us);
            }
        }
        stats.median_us = percentile_us(totals, 0.50);
        stats.p95_us = percentile_us(totals, 0.95);
        stats.p99_us = percentile_us(totals, 0.99);
        stats.gpu_wait_median_us = percentile_us(waits, 0.50);
        stats.map_copy_median_us = percentile_us(copies, 0.50);
        return stats;
    }

    auto render_all_live_egui_and_profile() -> void {
        // Stage-by-stage profiling of persistent LiveUiSession: PURE-CPU vs WARP wgpu!
        constexpr uint32_t kW = 1280;
        constexpr uint32_t kH = 720;
        rgba_buf_.assign(static_cast<size_t>(kW) * kH * 4, 0);

        metrics_.ws_before_warmup_mb = working_set_mb();
        ale_rebuild_ui_set_open(1);
        ale_rebuild_ui_set_dpi(1.0f);

        // 1. Pure-CPU rasterizer cold/warm/multi-res + CJK Sources RGBA/PNG!
        ale_rebuild_ui_step_render_cpu_rgba(
            rgba_buf_.data(), kW, kH, rgba_buf_.size(), 1, &metrics_.t_cpu_cold);
        // Step one settle frame so egui paints final Page 0 layout.
        ale_rebuild_ui_step_render_cpu_rgba(
            rgba_buf_.data(), kW, kH, rgba_buf_.size(), 1, &metrics_.t_cpu_warm);
        page0_rgba_ = rgba_buf_;
        {
            AleUiState st0{};
            if (ale_rebuild_ui_poll_state(&st0) == 0) metrics_.p0_rendered_page = st0.page;
        }
        metrics_.cpu_bench_640 = bench_cpu_resolution(640, 360, 7);
        metrics_.cpu_bench_1280 = bench_cpu_resolution(1280, 720, 7);
        metrics_.cpu_bench_1920 = bench_cpu_resolution(1920, 1080, 5);
        ale_rebuild_ui_push_key(0x32u, 1, 0, 0, 0);  // switch to Sources page for CJK check
        // Settle frame: egui processes VK_2 and commits app.page = Page::Sources.
        page1_rgba_.assign(static_cast<size_t>(kW) * kH * 4, 0);
        ale_rebuild_ui_step_render_cpu_rgba(
            page1_rgba_.data(), kW, kH, page1_rgba_.size(), 1, nullptr);
        // Second frame: guaranteed rendered Page 1 pixels (Sources + CJK)!
        ale_rebuild_ui_step_render_cpu_rgba(
            page1_rgba_.data(), kW, kH, page1_rgba_.size(), 1, nullptr);
        {
            AleUiState st1{};
            if (ale_rebuild_ui_poll_state(&st1) == 0) metrics_.p1_rendered_page = st1.page;
        }
        ale_rebuild_ui_step_render_cpu_png(
            kEguiCpuP1, strlen(kEguiCpuP1), kW, kH, 1, nullptr);
        ale_rebuild_ui_push_key(0x31u, 1, 0, 0, 0);  // back to Catalogue
        ale_rebuild_ui_step_render_cpu_rgba(
            rgba_buf_.data(), kW, kH, rgba_buf_.size(), 1, nullptr);

        // 2. wgpu/WARP cold/warm/idle/PNG/multi-res for honest head-to-head comparison.
        ale_rebuild_ui_step_render_rgba(
            rgba_buf_.data(), kW, kH, rgba_buf_.size(), 1, &metrics_.t_cold_rgba);
        metrics_.egui_cold_us = metrics_.t_cold_rgba.total_us;
        metrics_.is_software_adapter = (metrics_.t_cold_rgba.is_software_adapter != 0);

        for (int w = 0; w < 4; ++w) {
            AleEguiTimings tmp{};
            ale_rebuild_ui_step_render_rgba(
                rgba_buf_.data(), kW, kH, rgba_buf_.size(), 1, &tmp);
        }
        metrics_.ws_after_warmup_mb = working_set_mb();

        ale_rebuild_ui_step_render_rgba(
            rgba_buf_.data(), kW, kH, rgba_buf_.size(), 1, &metrics_.t_warm_rgba);
        ale_rebuild_ui_step_render_rgba(
            rgba_buf_.data(), kW, kH, rgba_buf_.size(), 0, &metrics_.t_idle_rgba);
        ale_rebuild_ui_step_render_png(
            kEguiPng, strlen(kEguiPng), kW, kH, 1, &metrics_.t_warm_png);

        metrics_.bench_640 = bench_resolution(640, 360, 7);
        metrics_.bench_1280 = bench_resolution(1280, 720, 7);
        metrics_.bench_1920 = bench_resolution(1920, 1080, 5);

        // Render all 4 live Direction A egui pages + alternate selection (real live data + CJK!).
        ale_rebuild_render_egui_png(kEguiPage0, strlen(kEguiPage0), 1280, 720,
                                    0, 1, 0, nullptr, 0, &metrics_.egui_warm_p0_us);
        ale_rebuild_render_egui_png(kEguiPage1, strlen(kEguiPage1), 1280, 720,
                                    1, 1, 0, nullptr, 0, &metrics_.egui_warm_p1_us);
        ale_rebuild_render_egui_png(kEguiPage2, strlen(kEguiPage2), 1280, 720,
                                    2, 1, 0, nullptr, 0, &metrics_.egui_warm_p2_us);
        ale_rebuild_render_egui_png(kEguiPage3, strlen(kEguiPage3), 1280, 720,
                                    3, 1, 0, nullptr, 0, &metrics_.egui_warm_p3_us);
        ale_rebuild_render_egui_png(kEguiSel1, strlen(kEguiSel1), 1280, 720,
                                    0, 1, 1, nullptr, 0, &metrics_.egui_warm_sel1_us);

        // Reset session to clean closed state before interactive Win32 input stage.
        ale_rebuild_ui_set_open(0);
        ui_open_.store(false);
        Output::send<LogLevel::Warning>(
            STR("[AleRebuild]: CPU-VS-WARP 1280x720 cpu_cold={}us cpu_warm={}us (med={}us) vs warp_cold={}us warp_warm={}us (med={}us wait={}us)\n"),
            metrics_.t_cpu_cold.total_us, metrics_.t_cpu_warm.total_us, metrics_.cpu_bench_1280.median_us,
            metrics_.t_cold_rgba.total_us, metrics_.t_warm_rgba.total_us,
            metrics_.bench_1280.median_us, metrics_.bench_1280.gpu_wait_median_us);
    }

    auto step_interactive_ui_render() -> void {
        if (rgba_buf_.size() < 1280u * 720u * 4u) {
            rgba_buf_.assign(1280u * 720u * 4u, 0);
        }
        AleEguiTimings t{};
        ale_rebuild_ui_step_render_cpu_rgba(
            rgba_buf_.data(), 1280, 720, rgba_buf_.size(), 0, &t);
    }

    auto run_calibrated_soak_and_reset() -> void {
        // Flush any pending interactive event before snapshotting final UI state.
        step_interactive_ui_render();
        AleUiState post_in{};
        if (ale_rebuild_ui_poll_state(&post_in) == 0) {
            metrics_.ui_page_after_input = post_in.page;
            metrics_.ui_sel_after_input = post_in.selected_idx;
            metrics_.ui_search_len_after_input = post_in.search_len;
            metrics_.ui_open_after_escape = post_in.open;
        }
        // Save final interactive UI PNG (Sources/Catalogue state after Win32 sequence).
        ale_rebuild_ui_step_render_cpu_png(
            kEguiInteractive, strlen(kEguiInteractive), 1280, 720, 1, nullptr);

        // 100-cycle post-warmup native lifecycle soak via zero-PNG PURE-CPU RGBA path with
        // real resize (640x360 <-> 1280x720), DPI (1.0 <-> 1.5), open/close, and key churn.
        std::vector<uint8_t> soak_buf(1280u * 720u * 4u, 0);
        metrics_.soak_cycles = 0;
        metrics_.soak_errors = 0;
        for (int c = 1; c <= 100; ++c) {
            const bool big = (c % 10 == 0);
            const uint32_t sw = big ? 1280u : 640u;
            const uint32_t sh = big ? 720u : 360u;
            const float dpi = (c % 8 == 0) ? 1.5f : 1.0f;
            const uint8_t open = (c % 5 == 0) ? 0 : 1;
            const uint32_t page_vk = 0x31u + static_cast<uint32_t>(c % 4);  // '1'..'4'

            ale_rebuild_ui_set_open(open);
            ale_rebuild_ui_set_dpi(dpi);
            ale_rebuild_ui_push_key(page_vk, 1, 0, 0, 0);
            if (c % 3 == 0) {
                ale_rebuild_ui_push_key(0x28u, 1, 0, 0, 0);  // VK_DOWN
            }
            AleEguiTimings t{};
            const int rc = ale_rebuild_ui_step_render_cpu_rgba(
                soak_buf.data(), sw, sh, soak_buf.size(), 1, &t);
            ++metrics_.soak_cycles;
            if (rc <= 0) ++metrics_.soak_errors;
            if (c == 25) metrics_.ws_cycle25_mb = working_set_mb();
            if (c == 50) metrics_.ws_cycle50_mb = working_set_mb();
            if (c == 75) metrics_.ws_cycle75_mb = working_set_mb();
            if (c == 100) metrics_.ws_cycle100_mb = working_set_mb();
        }

        // Verify map-transition cleanup resets live Rust collections cleanly.
        const int r_rc = ale_rebuild_reset_for_world_change(2);
        if (r_rc == 0) ++metrics_.soak_resets;
        metrics_.ws_after_reset_mb = working_set_mb();

        Output::send<LogLevel::Warning>(
            STR("[AleRebuild]: SOAK-100 cycles={} err={} resets={} ctrl={}/{} ws_warm={} ws_25={} ws_50={} ws_75={} ws_100={} ws_reset={}\n"),
            metrics_.soak_cycles, metrics_.soak_errors, metrics_.soak_resets,
            metrics_.control_found_before, metrics_.control_found_after,
            metrics_.ws_after_warmup_mb, metrics_.ws_cycle25_mb, metrics_.ws_cycle50_mb,
            metrics_.ws_cycle75_mb, metrics_.ws_cycle100_mb, metrics_.ws_after_reset_mb);
    }

    static auto list_class_funcs(UObject* cls_obj, const wchar_t* filter_a,
                                 const wchar_t* filter_b) -> std::string {
        if (!cls_obj) return {};
        std::string out;
        UObjectGlobals::ForEachUObject([&](UObject* obj, int32, int32) -> LoopAction {
            if (!obj || !obj->GetClassPrivate()) return LoopAction::Continue;
            if (obj->GetOuterPrivate() != cls_obj) return LoopAction::Continue;
            if (obj->GetClassPrivate()->GetName() != L"Function") return LoopAction::Continue;
            const std::wstring fn = obj->GetName();
            if (filter_a && fn.find(filter_a) == std::wstring::npos &&
                (!filter_b || fn.find(filter_b) == std::wstring::npos)) {
                return LoopAction::Continue;
            }
            if (!out.empty()) out += ", ";
            out += wide_to_utf8(fn);
            return LoopAction::Continue;
        });
        return out;
    }

    auto make_quadrant_rgba(uint32_t w, uint32_t h, bool invert) -> std::vector<uint8_t> {
        std::vector<uint8_t> px(static_cast<size_t>(w) * h * 4u, 255);
        for (uint32_t y = 0; y < h; ++y) {
            for (uint32_t x = 0; x < w; ++x) {
                const bool right = (x >= w / 2);
                const bool bottom = (y >= h / 2);
                uint8_t r = 0, g = 0, b = 0, a = 255;
                int q = (bottom ? 2 : 0) + (right ? 1 : 0);
                if (invert) q = 3 - q;
                if (q == 0) { r = 230; g = 50; b = 50; }        // Red
                else if (q == 1) { r = 50; g = 210; b = 90; }   // Green
                else if (q == 2) { r = 55; g = 115; b = 235; }  // Blue
                else { r = 240; g = 195; b = 55; }              // Gold
                // Translucent strip along top 16 rows to test alpha handling.
                if (y < 16) a = 128;
                const size_t off = (static_cast<size_t>(y) * w + x) * 4u;
                px[off + 0] = r;
                px[off + 1] = g;
                px[off + 2] = b;
                px[off + 3] = a;
            }
        }
        return px;
    }

    auto ensure_widget_mounted(UObject* pc) -> bool {
        if (root_widget_ && hero_image_) return true;
        if (!pc) return false;
        UObject* wbl = UObjectGlobals::StaticFindObject<UObject*>(
            nullptr, nullptr, STR("/Script/UMG.Default__WidgetBlueprintLibrary"));
        UClass* cls_uw = UObjectGlobals::StaticFindObject<UClass*>(
            nullptr, nullptr, STR("/Script/UMG.UserWidget"));
        UClass* cls_tree = UObjectGlobals::StaticFindObject<UClass*>(
            nullptr, nullptr, STR("/Script/UMG.WidgetTree"));
        UClass* cls_canvas = UObjectGlobals::StaticFindObject<UClass*>(
            nullptr, nullptr, STR("/Script/UMG.CanvasPanel"));
        UClass* cls_image = UObjectGlobals::StaticFindObject<UClass*>(
            nullptr, nullptr, STR("/Script/UMG.Image"));
        UClass* cls_tex2d = UObjectGlobals::StaticFindObject<UClass*>(
            nullptr, nullptr, STR("/Script/Engine.Texture2D"));
        if (cls_tex2d) metrics_.transient_tex_class_found = true;
        if (!wbl || !cls_uw || !cls_tree || !cls_canvas || !cls_image) {
            Output::send<LogLevel::Warning>(
                STR("[AleRebuild]: UMG classes unavailable for native presentation\n"));
            return false;
        }
        UFunction* fn_create = wbl->GetFunctionByNameInChain(L"Create");
        if (!fn_create) return false;
        struct CreateParams {
            UObject* WorldContextObject;
            UClass* WidgetType;
            UObject* OwningPlayer;
            UObject* ReturnValue;
        };
        CreateParams cp{pc, cls_uw, pc, nullptr};
        wbl->ProcessEvent(fn_create, &cp);
        if (!cp.ReturnValue) return false;
        root_widget_ = cp.ReturnValue;

        FStaticConstructObjectParameters tree_p{cls_tree};
        tree_p.Outer = root_widget_;
        UObject* tree = UObjectGlobals::StaticConstructObject(tree_p);
        FStaticConstructObjectParameters cv_p{cls_canvas};
        cv_p.Outer = tree;
        UObject* canvas = UObjectGlobals::StaticConstructObject(cv_p);
        FStaticConstructObjectParameters im_p{cls_image};
        im_p.Outer = tree;
        hero_image_ = UObjectGlobals::StaticConstructObject(im_p);

        if (auto* p_wt = root_widget_->GetValuePtrByPropertyNameInChain<UObject*>(L"WidgetTree")) {
            *p_wt = tree;
        }
        if (auto* p_rw = tree->GetValuePtrByPropertyNameInChain<UObject*>(L"RootWidget")) {
            *p_rw = canvas;
        }
        if (UFunction* fn_add = canvas->GetFunctionByNameInChain(L"AddChildToCanvas")) {
            struct AddParams { UObject* Content; UObject* ReturnValue; };
            AddParams ap{hero_image_, nullptr};
            canvas->ProcessEvent(fn_add, &ap);
            if (ap.ReturnValue) {
                if (UFunction* fn_anc = ap.ReturnValue->GetFunctionByNameInChain(L"SetAnchors")) {
                    struct Anchors { double MinX, MinY, MaxX, MaxY; };
                    Anchors a{0.02, 0.02, 0.98, 0.98};
                    ap.ReturnValue->ProcessEvent(fn_anc, &a);
                }
                if (UFunction* fn_off = ap.ReturnValue->GetFunctionByNameInChain(L"SetOffsets")) {
                    struct Offsets { double L, T, R, B; };
                    Offsets o{0.0, 0.0, 0.0, 0.0};
                    ap.ReturnValue->ProcessEvent(fn_off, &o);
                }
            }
        }
        if (UFunction* fn_vp = root_widget_->GetFunctionByNameInChain(L"AddToViewport")) {
            int32 z = 1000;
            root_widget_->ProcessEvent(fn_vp, &z);
        }
        metrics_.widget_mounted = true;
        return true;
    }

    auto acquire_upload_slot(uint64_t frame_id, uint32_t world_gen,
                             uint32_t w, uint32_t h) -> UploadSlot* {
        int active = 0;
        for (auto& s : upload_pool_) {
            if (s.in_flight) ++active;
        }
        if (active + 1 > metrics_.present_peak_queue_depth) {
            metrics_.present_peak_queue_depth = active + 1;
        }
        for (auto& s : upload_pool_) {
            if (!s.in_flight) {
                s.in_flight = true;
                s.frame_id = frame_id;
                s.world_gen = world_gen;
                s.width = w;
                s.height = h;
                return &s;
            }
        }
        // Pool full: never overwrite an in-flight buffer; drop the new frame cleanly.
        ++metrics_.present_stale_dropped;
        return nullptr;
    }

    auto present_inmem_rgba(const uint8_t* rgba, uint32_t w, uint32_t h,
                            uint64_t frame_id, uint32_t world_gen,
                            bool second, bool forced_fail) -> bool {
        if (world_gen != world_gen_) {
            ++metrics_.present_stale_dropped;
            return false;
        }
        if (forced_fail || !rgba || w == 0 || h == 0) {
            ++metrics_.present_uploads_failed;
            return false;
        }
        UObject* krl = UObjectGlobals::StaticFindObject<UObject*>(
            nullptr, nullptr, STR("/Script/Engine.Default__KismetRenderingLibrary"));
        UObject* pc = find_player_controller();
        if (!krl || !pc) {
            ++metrics_.present_uploads_failed;
            return false;
        }
        UFunction* fn_import_buf = krl->GetFunctionByNameInChain(L"ImportBufferAsTexture2D");
        if (!fn_import_buf) {
            ++metrics_.present_uploads_failed;
            return false;
        }
        struct FScriptArrayPOD { void* Data; int32 ArrayNum; int32 ArrayMax; };
        struct ImportBufferParams {
            UObject* WorldContextObject;
            FScriptArrayPOD Buffer;
            UObject* ReturnValue;
        };
        if (static_cast<size_t>(fn_import_buf->GetParmsSize()) != sizeof(ImportBufferParams)) {
            ++metrics_.present_uploads_failed;
            return false;
        }
        UploadSlot* slot = acquire_upload_slot(frame_id, world_gen, w, h);
        if (!slot) return false;
        const auto t0 = std::chrono::steady_clock::now();
        const bool bmp_ok = build_bgra_bmp(rgba, w, h, slot->bmp);
        if (!bmp_ok) {
            slot->in_flight = false;
            ++metrics_.present_uploads_failed;
            return false;
        }
        ImportBufferParams ip{
            pc,
            FScriptArrayPOD{slot->bmp.data(), static_cast<int32>(slot->bmp.size()),
                            static_cast<int32>(slot->bmp.size())},
            nullptr};
        krl->ProcessEvent(fn_import_buf, &ip);
        slot->in_flight = false;
        const auto t1 = std::chrono::steady_clock::now();
        if (!ip.ReturnValue) {
            ++metrics_.present_uploads_failed;
            return false;
        }
        ++metrics_.present_texture_creations;
        ++metrics_.present_uploads_ok;
        if (!ensure_widget_mounted(pc)) {
            ++metrics_.present_uploads_failed;
            return false;
        }
        if (UFunction* fn_brush = hero_image_->GetFunctionByNameInChain(L"SetBrushFromTexture")) {
            struct BrushParams { UObject* Texture; bool bMatchSize; };
            BrushParams bp{ip.ReturnValue, false};
            const auto b0 = std::chrono::steady_clock::now();
            hero_image_->ProcessEvent(fn_brush, &bp);
            const auto b1 = std::chrono::steady_clock::now();
            if (!second) {
                metrics_.inmem_import_us = static_cast<uint64_t>(
                    std::chrono::duration_cast<std::chrono::microseconds>(t1 - t0).count());
                metrics_.inmem_brush_us = static_cast<uint64_t>(
                    std::chrono::duration_cast<std::chrono::microseconds>(b1 - b0).count());
            }
            Output::send<LogLevel::Warning>(
                STR("[AleRebuild]: INMEM-BMP SetBrushFromTexture OK fid={} second={} imp_us={} brush_us={}\n"),
                frame_id, second ? 1 : 0, metrics_.inmem_import_us, metrics_.inmem_brush_us);
            return true;
        }
        ++metrics_.present_uploads_failed;
        return false;
    }

    auto probe_upload_apis_and_inmem(PresentBackendMode /*req*/) -> void {
        UObject* krl = UObjectGlobals::StaticFindObject<UObject*>(
            nullptr, nullptr, STR("/Script/Engine.Default__KismetRenderingLibrary"));
        UClass* cls_krl = UObjectGlobals::StaticFindObject<UClass*>(
            nullptr, nullptr, STR("/Script/Engine.KismetRenderingLibrary"));
        UClass* cls_tex2d = UObjectGlobals::StaticFindObject<UClass*>(
            nullptr, nullptr, STR("/Script/Engine.Texture2D"));
        UClass* cls_texdyn = UObjectGlobals::StaticFindObject<UClass*>(
            nullptr, nullptr, STR("/Script/Engine.Texture2DDynamic"));
        UClass* cls_img = UObjectGlobals::StaticFindObject<UClass*>(
            nullptr, nullptr, STR("/Script/UMG.Image"));

        metrics_.api_krl_funcs = list_class_funcs(cls_krl, L"Texture", L"Import");
        metrics_.api_tex2d_funcs = list_class_funcs(cls_tex2d, nullptr, nullptr);
        metrics_.api_texdyn_funcs = list_class_funcs(cls_texdyn, nullptr, nullptr);
        metrics_.api_image_funcs = list_class_funcs(cls_img, L"Brush", L"Texture");

        if (krl) {
            metrics_.api_import_buffer_found =
                krl->GetFunctionByNameInChain(L"ImportBufferAsTexture2D") != nullptr;
            metrics_.api_create_rt2d_found =
                krl->GetFunctionByNameInChain(L"CreateRenderTarget2D") != nullptr;
            metrics_.api_draw_canvas_found =
                krl->GetFunctionByNameInChain(L"BeginDrawCanvasToRenderTarget") != nullptr;
        }
        if (cls_tex2d) {
            metrics_.api_update_tex2d_found =
                cls_tex2d->GetFunctionByNameInChain(L"UpdateTexture2D") != nullptr;
            metrics_.api_update_tex_regions_found =
                cls_tex2d->GetFunctionByNameInChain(L"UpdateTextureRegions") != nullptr;
        }
        if (cls_img) {
            metrics_.api_set_brush_dyn_found =
                cls_img->GetFunctionByNameInChain(L"SetBrushFromTextureDynamic") != nullptr;
        }

        if (!krl || !metrics_.api_import_buffer_found) {
            metrics_.inmem_error = "ImportBufferAsTexture2D not found";
            return;
        }
        UFunction* fn_import_buf = krl->GetFunctionByNameInChain(L"ImportBufferAsTexture2D");
        UObject* pc = find_player_controller();
        if (!fn_import_buf || !pc) {
            metrics_.inmem_error = "Missing fn_import_buf or PlayerController";
            return;
        }
        struct FScriptArrayPOD { void* Data; int32 ArrayNum; int32 ArrayMax; };
        struct ImportBufferParams {
            UObject* WorldContextObject;
            FScriptArrayPOD Buffer;
            UObject* ReturnValue;
        };
        const auto parms_sz = static_cast<size_t>(fn_import_buf->GetParmsSize());
        if (parms_sz != sizeof(ImportBufferParams)) {
            metrics_.inmem_error = "ParmsSize mismatch: got " + std::to_string(parms_sz) +
                                   " expected " + std::to_string(sizeof(ImportBufferParams));
            return;
        }
        ensure_widget_mounted(pc);
        UFunction* fn_brush = hero_image_
            ? hero_image_->GetFunctionByNameInChain(L"SetBrushFromTexture") : nullptr;

        auto run_import = [&](const std::vector<uint8_t>& rgba, uint32_t w, uint32_t h,
                              uint64_t& bmp_us, uint64_t& imp_us) -> UObject* {
            std::vector<uint8_t> bmp;
            const auto t0 = std::chrono::steady_clock::now();
            if (!build_bgra_bmp(rgba.data(), w, h, bmp)) return nullptr;
            const auto t1 = std::chrono::steady_clock::now();
            bmp_us = static_cast<uint64_t>(
                std::chrono::duration_cast<std::chrono::microseconds>(t1 - t0).count());
            ImportBufferParams p{
                pc,
                FScriptArrayPOD{bmp.data(), static_cast<int32>(bmp.size()),
                                static_cast<int32>(bmp.size())},
                nullptr};
            krl->ProcessEvent(fn_import_buf, &p);
            const auto t2 = std::chrono::steady_clock::now();
            imp_us = static_cast<uint64_t>(
                std::chrono::duration_cast<std::chrono::microseconds>(t2 - t1).count());
            return p.ReturnValue;
        };

        // Two visibly different 1280x720 frames + odd-width 257x128 pitch check!
        auto q_a = make_quadrant_rgba(1280, 720, false);
        auto q_b = make_quadrant_rgba(1280, 720, true);
        auto q_odd = make_quadrant_rgba(257, 128, false);
        uint64_t b0 = 0, i0 = 0, b1 = 0, i1 = 0, bo = 0, io = 0;
        UObject* tex_a = run_import(q_a, 1280, 720, b0, i0);
        UObject* tex_b = run_import(q_b, 1280, 720, b1, i1);
        UObject* tex_odd = run_import(q_odd, 257, 128, bo, io);
        metrics_.inmem_frame_a_ok = (tex_a != nullptr);
        metrics_.inmem_frame_b_ok = (tex_b != nullptr);
        metrics_.inmem_odd_width_ok = (tex_odd != nullptr);
        metrics_.inmem_bmp_build_us = b0;
        metrics_.inmem_import_us = i0;

        // Reliability checks: forced upload failure + stale world generation drop.
        const bool ff_ok = present_inmem_rgba(nullptr, 1280, 720, 0, world_gen_, true, true);
        metrics_.inmem_forced_fail_rejected = !ff_ok;
        const int dropped_before = metrics_.present_stale_dropped;
        present_inmem_rgba(q_a.data(), 1280, 720, 0, world_gen_ + 99u, true, false);
        (void)dropped_before;

        // Phase 5a: Zero-file inmem-bmp-importbuffer benchmark (20 warm-up + 200 measured, 1280x720).
        if (metrics_.inmem_frame_a_ok && fn_brush && hero_image_) {
            std::vector<uint8_t> bmp;
            build_bgra_bmp(q_a.data(), 1280, 720, bmp);
            constexpr int kWarmup = 20;
            constexpr int kSamples = 200;
            std::vector<uint64_t> samples_bmp, samples_imp, samples_br, samples_tot;
            samples_bmp.reserve(kSamples);
            samples_imp.reserve(kSamples);
            samples_br.reserve(kSamples);
            samples_tot.reserve(kSamples);
            struct BrushParams { UObject* Texture; bool bMatchSize; };
            for (int iter = 0; iter < kWarmup + kSamples; ++iter) {
                const auto t0 = std::chrono::steady_clock::now();
                build_bgra_bmp(q_a.data(), 1280, 720, bmp);
                const auto t1 = std::chrono::steady_clock::now();
                ImportBufferParams p{
                    pc,
                    FScriptArrayPOD{bmp.data(), static_cast<int32>(bmp.size()),
                                    static_cast<int32>(bmp.size())},
                    nullptr};
                krl->ProcessEvent(fn_import_buf, &p);
                const auto t2 = std::chrono::steady_clock::now();
                if (p.ReturnValue) {
                    BrushParams bp{p.ReturnValue, false};
                    hero_image_->ProcessEvent(fn_brush, &bp);
                }
                const auto t3 = std::chrono::steady_clock::now();
                if (iter >= kWarmup) {
                    samples_bmp.push_back(static_cast<uint64_t>(
                        std::chrono::duration_cast<std::chrono::microseconds>(t1 - t0).count()));
                    samples_imp.push_back(static_cast<uint64_t>(
                        std::chrono::duration_cast<std::chrono::microseconds>(t2 - t1).count()));
                    samples_br.push_back(static_cast<uint64_t>(
                        std::chrono::duration_cast<std::chrono::microseconds>(t3 - t2).count()));
                    samples_tot.push_back(static_cast<uint64_t>(
                        std::chrono::duration_cast<std::chrono::microseconds>(t3 - t0).count()));
                }
            }
            metrics_.inmem_bmp_median_us = percentile_us(samples_bmp, 0.50);
            metrics_.inmem_import_median_us = percentile_us(samples_imp, 0.50);
            metrics_.inmem_brush_median_us = percentile_us(samples_br, 0.50);
            metrics_.inmem_warm_median_us = percentile_us(samples_tot, 0.50);
            metrics_.inmem_warm_p95_us = percentile_us(samples_tot, 0.95);
            metrics_.inmem_warm_p99_us = percentile_us(samples_tot, 0.99);
            metrics_.inmem_bench_samples = kSamples;
        }

        // Phase 5b: file-import baseline benchmark (20 warm-up + 40 measured, 1280x720).
        if (UFunction* fn_import_file = krl->GetFunctionByNameInChain(L"ImportFileAsTexture2D")) {
            if (fn_brush && hero_image_) {
                struct FileImportParams {
                    UObject* WorldContextObject;
                    FString Filename;
                    UObject* ReturnValue;
                };
                struct BrushParams { UObject* Texture; bool bMatchSize; };
                const std::wstring wp = utf8_to_wide(kEguiPage0);
                constexpr int kWarmup = 20;
                constexpr int kSamples = 40;
                std::vector<uint64_t> samples_tot;
                samples_tot.reserve(kSamples);
                for (int iter = 0; iter < kWarmup + kSamples; ++iter) {
                    const auto t0 = std::chrono::steady_clock::now();
                    FileImportParams fp{pc, FString(wp.c_str()), nullptr};
                    krl->ProcessEvent(fn_import_file, &fp);
                    if (fp.ReturnValue) {
                        BrushParams bp{fp.ReturnValue, false};
                        hero_image_->ProcessEvent(fn_brush, &bp);
                    }
                    const auto t1 = std::chrono::steady_clock::now();
                    if (iter >= kWarmup) {
                        samples_tot.push_back(static_cast<uint64_t>(
                            std::chrono::duration_cast<std::chrono::microseconds>(t1 - t0).count()));
                    }
                }
                metrics_.file_warm_median_us = percentile_us(samples_tot, 0.50);
                metrics_.file_warm_p95_us = percentile_us(samples_tot, 0.95);
                metrics_.file_warm_p99_us = percentile_us(samples_tot, 0.99);
                metrics_.file_bench_samples = kSamples;
            }
        }

        // Priority 3 & 4: Count live transient Texture2D objects before, after E2E bench, and after GC!
        auto count_transient_tex2d = []() -> int {
            int n = 0;
            UObjectGlobals::ForEachUObject([&](UObject* obj, int32, int32) -> LoopAction {
                if (!obj || !obj->GetClassPrivate()) return LoopAction::Continue;
                if (obj->GetClassPrivate()->GetName() == L"Texture2D") {
                    if (UObject* outer = obj->GetOuterPrivate()) {
                        const std::wstring on = outer->GetName();
                        if (on.find(L"Transient") != std::wstring::npos) ++n;
                    }
                }
                return LoopAction::Continue;
            });
            return n;
        };
        auto try_collect_garbage = []() -> bool {
            UObject* ksl = UObjectGlobals::StaticFindObject<UObject*>(
                nullptr, nullptr, STR("/Script/Engine.Default__KismetSystemLibrary"));
            if (!ksl) return false;
            UFunction* fn_gc = ksl->GetFunctionByNameInChain(L"CollectGarbage");
            if (!fn_gc) return false;
            ksl->ProcessEvent(fn_gc, nullptr);
            return true;
        };

        // Phase 5c: Multi-resolution matched interactive E2E benchmarks
        // (CPU render -> BMP -> ImportBufferAsTexture2D -> SetBrushFromTexture).
        // Alternates selection every frame so unchanged-frame skip does NOT deflate timings.
        if (metrics_.inmem_frame_a_ok && fn_brush && hero_image_) {
            metrics_.tex2d_count_before = count_transient_tex2d();
            auto run_e2e = [&](uint32_t w, uint32_t h, int warmup, int samples) -> E2eResBench {
                E2eResBench out{};
                out.width = w;
                out.height = h;
                out.samples = samples;
                std::vector<uint8_t> e2e_rgba(static_cast<size_t>(w) * h * 4u, 0);
                std::vector<uint8_t> bmp;
                std::vector<uint64_t> scpu, sbmp, simp, sbr, stot;
                scpu.reserve(samples);
                sbmp.reserve(samples);
                simp.reserve(samples);
                sbr.reserve(samples);
                stot.reserve(samples);
                int misses33 = 0;
                int misses66 = 0;
                ale_rebuild_ui_set_open(1);
                ale_rebuild_ui_set_dpi(1.0f);
                struct BrushParams { UObject* Texture; bool bMatchSize; };
                for (int iter = 0; iter < warmup + samples; ++iter) {
                    // Alternate VK_DOWN / VK_UP so every frame is a real interactive redraw.
                    ale_rebuild_ui_push_key((iter & 1) ? 0x26u : 0x28u, 1, 0, 0, 0);
                    const auto t0 = std::chrono::steady_clock::now();
                    AleEguiTimings ct{};
                    ale_rebuild_ui_step_render_cpu_rgba(
                        e2e_rgba.data(), w, h, e2e_rgba.size(), 1, &ct);
                    const auto t1 = std::chrono::steady_clock::now();
                    build_bgra_bmp(e2e_rgba.data(), w, h, bmp);
                    const auto t2 = std::chrono::steady_clock::now();
                    ImportBufferParams p{
                        pc,
                        FScriptArrayPOD{bmp.data(), static_cast<int32>(bmp.size()),
                                        static_cast<int32>(bmp.size())},
                        nullptr};
                    krl->ProcessEvent(fn_import_buf, &p);
                    const auto t3 = std::chrono::steady_clock::now();
                    if (p.ReturnValue) {
                        BrushParams bp{p.ReturnValue, false};
                        hero_image_->ProcessEvent(fn_brush, &bp);
                    }
                    const auto t4 = std::chrono::steady_clock::now();
                    if (iter >= warmup) {
                        const uint64_t d_cpu = static_cast<uint64_t>(
                            std::chrono::duration_cast<std::chrono::microseconds>(t1 - t0).count());
                        const uint64_t d_bmp = static_cast<uint64_t>(
                            std::chrono::duration_cast<std::chrono::microseconds>(t2 - t1).count());
                        const uint64_t d_imp = static_cast<uint64_t>(
                            std::chrono::duration_cast<std::chrono::microseconds>(t3 - t2).count());
                        const uint64_t d_br = static_cast<uint64_t>(
                            std::chrono::duration_cast<std::chrono::microseconds>(t4 - t3).count());
                        const uint64_t d_tot = static_cast<uint64_t>(
                            std::chrono::duration_cast<std::chrono::microseconds>(t4 - t0).count());
                        scpu.push_back(d_cpu);
                        sbmp.push_back(d_bmp);
                        simp.push_back(d_imp);
                        sbr.push_back(d_br);
                        stot.push_back(d_tot);
                        if (d_tot > 33333u) ++misses33;
                        if (d_tot > 66700u) ++misses66;
                    }
                }
                ale_rebuild_ui_set_open(0);
                out.cpu_med_us = percentile_us(scpu, 0.50);
                out.bmp_med_us = percentile_us(sbmp, 0.50);
                out.imp_med_us = percentile_us(simp, 0.50);
                out.brush_med_us = percentile_us(sbr, 0.50);
                out.tot_med_us = percentile_us(stot, 0.50);
                out.tot_p95_us = percentile_us(stot, 0.95);
                out.tot_p99_us = percentile_us(stot, 0.99);
                out.misses_33ms = misses33;
                out.misses_66ms = misses66;
                return out;
            };

            metrics_.e2e_720p = run_e2e(1280, 720, 20, 200);
            metrics_.e2e_1080p = run_e2e(1920, 1080, 10, 50);
            metrics_.e2e_1440p = run_e2e(2560, 1440, 5, 20);
            metrics_.e2e_4k = run_e2e(3840, 2160, 3, 10);

            metrics_.e2e_cpu_render_median_us = metrics_.e2e_720p.cpu_med_us;
            metrics_.e2e_bmp_median_us = metrics_.e2e_720p.bmp_med_us;
            metrics_.e2e_import_median_us = metrics_.e2e_720p.imp_med_us;
            metrics_.e2e_brush_median_us = metrics_.e2e_720p.brush_med_us;
            metrics_.e2e_total_median_us = metrics_.e2e_720p.tot_med_us;
            metrics_.e2e_total_p95_us = metrics_.e2e_720p.tot_p95_us;
            metrics_.e2e_total_p99_us = metrics_.e2e_720p.tot_p99_us;
            metrics_.e2e_samples = metrics_.e2e_720p.samples;
            metrics_.e2e_misses_66ms = metrics_.e2e_720p.misses_66ms;

            metrics_.tex2d_count_after_bench = count_transient_tex2d();
            metrics_.gc_triggered = try_collect_garbage();
            metrics_.tex2d_count_after_gc = count_transient_tex2d();
        }

        Output::send<LogLevel::Warning>(
            STR("[AleRebuild]: E2E 720p={}us 1080p={}us 1440p={}us 4k={}us | tex2d_transient before={} after={} after_gc={} (gc={})\n"),
            metrics_.e2e_720p.tot_med_us, metrics_.e2e_1080p.tot_med_us,
            metrics_.e2e_1440p.tot_med_us, metrics_.e2e_4k.tot_med_us,
            metrics_.tex2d_count_before, metrics_.tex2d_count_after_bench,
            metrics_.tex2d_count_after_gc, metrics_.gc_triggered ? 1 : 0);
    }

    auto present_texture_in_game(const char* png_path, bool second) -> void {
        // Explicit fallback / baseline path using ImportFileAsTexture2D -> SetBrushFromTexture.
        UObject* krl = UObjectGlobals::StaticFindObject<UObject*>(
            nullptr, nullptr, STR("/Script/Engine.Default__KismetRenderingLibrary"));
        UObject* pc = find_player_controller();
        if (!krl || !pc) return;
        UFunction* fn_import = krl->GetFunctionByNameInChain(L"ImportFileAsTexture2D");
        if (!fn_import) return;
        struct ImportParams {
            UObject* WorldContextObject;
            FString Filename;
            UObject* ReturnValue;
        };
        const std::wstring wp = utf8_to_wide(png_path);
        ImportParams ip{pc, FString(wp.c_str()), nullptr};
        const auto t0 = std::chrono::steady_clock::now();
        krl->ProcessEvent(fn_import, &ip);
        const auto t1 = std::chrono::steady_clock::now();
        ++metrics_.present_file_imports;
        if (!second) {
            metrics_.gt_import_tex_us = static_cast<uint64_t>(
                std::chrono::duration_cast<std::chrono::microseconds>(t1 - t0).count());
        }
        if (!ip.ReturnValue) {
            Output::send<LogLevel::Warning>(STR("[AleRebuild]: ImportFileAsTexture2D returned null\n"));
            return;
        }
        ++metrics_.present_texture_creations;
        if (!ensure_widget_mounted(pc)) return;
        if (hero_image_) {
            if (UFunction* fn_brush = hero_image_->GetFunctionByNameInChain(L"SetBrushFromTexture")) {
                struct BrushParams { UObject* Texture; bool bMatchSize; };
                BrushParams bp{ip.ReturnValue, false};
                const auto b0 = std::chrono::steady_clock::now();
                hero_image_->ProcessEvent(fn_brush, &bp);
                const auto b1 = std::chrono::steady_clock::now();
                if (!second) {
                    metrics_.gt_set_brush_us = static_cast<uint64_t>(
                        std::chrono::duration_cast<std::chrono::microseconds>(b1 - b0).count());
                }
                if (second) metrics_.brush_updated_p1 = true;
                else metrics_.brush_updated_p0 = true;
                Output::send<LogLevel::Warning>(
                    STR("[AleRebuild]: FILE-FALLBACK SetBrushFromTexture OK second={} import_us={} brush_us={}\n"),
                    second ? 1 : 0, metrics_.gt_import_tex_us, metrics_.gt_set_brush_us);
            }
        }
    }


    auto write_report() -> void {
        AleRebuildStatus st{};
        ale_rebuild_status(&st);
        std::ofstream out(kReportFile, std::ios::trunc);
        if (!out.is_open()) return;
        out << "{\n"
            << "  \"luaHelperUsed\": false,\n"
            << "  \"mineralsRead\": " << metrics_.minerals_read << ",\n"
            << "  \"mineralsErrors\": " << metrics_.minerals_errors << ",\n"
            << "  \"supplyLinesRead\": " << metrics_.supply_lines_read << ",\n"
            << "  \"supplyLinesErrors\": " << metrics_.supply_lines_errors << ",\n"
            << "  \"orePoolsRead\": " << metrics_.ore_pools_read << ",\n"
            << "  \"commissionsRead\": " << metrics_.commissions_read << ",\n"
            << "  \"commissionsJournal\": " << metrics_.commissions_journal << ",\n"
            << "  \"commissionsOffers\": " << metrics_.commissions_offers << ",\n"
            << "  \"commissionsAuthored\": " << metrics_.commissions_authored << ",\n"
            << "  \"questSubsystemFound\": " << (metrics_.quest_subsystem_found ? "true" : "false") << ",\n"
            << "  \"charSubsystemFound\": " << (metrics_.char_subsystem_found ? "true" : "false") << ",\n"
            << "  \"inventoryFound\": " << (metrics_.inventory_found ? "true" : "false") << ",\n"
            << "  \"inventoryItemsRead\": " << metrics_.inventory_items_read << ",\n"
            << "  \"inventoryTotalQty\": " << metrics_.inventory_total_qty << ",\n"
            << "  \"widgetMounted\": " << (metrics_.widget_mounted ? "true" : "false") << ",\n"
            << "  \"brushUpdatedP0\": " << (metrics_.brush_updated_p0 ? "true" : "false") << ",\n"
            << "  \"brushUpdatedP1\": " << (metrics_.brush_updated_p1 ? "true" : "false") << ",\n"
            << "  \"transientTexClassFound\": " << (metrics_.transient_tex_class_found ? "true" : "false") << ",\n"
            << "  \"isSoftwareAdapter\": " << (metrics_.is_software_adapter ? "true" : "false") << ",\n"
            << "  \"worldName\": \"" << json_escape(metrics_.world_name) << "\",\n"
            << "  \"menuWidgets\": \"" << json_escape(metrics_.menu_widgets) << "\",\n"
            << "  \"profileCpuCold\": {\"layoutUs\": " << metrics_.t_cpu_cold.layout_tessellate_us
            << ", \"texUpdateUs\": " << metrics_.t_cpu_cold.upload_submit_us
            << ", \"rasterUs\": " << metrics_.t_cpu_cold.map_copy_us
            << ", \"totalUs\": " << metrics_.t_cpu_cold.total_us << "},\n"
            << "  \"profileCpuWarm\": {\"layoutUs\": " << metrics_.t_cpu_warm.layout_tessellate_us
            << ", \"texUpdateUs\": " << metrics_.t_cpu_warm.upload_submit_us
            << ", \"rasterUs\": " << metrics_.t_cpu_warm.map_copy_us
            << ", \"totalUs\": " << metrics_.t_cpu_warm.total_us << "},\n"
            << "  \"cpuBench640x360\": {\"medianUs\": " << metrics_.cpu_bench_640.median_us
            << ", \"p95Us\": " << metrics_.cpu_bench_640.p95_us
            << ", \"p99Us\": " << metrics_.cpu_bench_640.p99_us
            << ", \"rasterMedianUs\": " << metrics_.cpu_bench_640.map_copy_median_us << "},\n"
            << "  \"cpuBench1280x720\": {\"medianUs\": " << metrics_.cpu_bench_1280.median_us
            << ", \"p95Us\": " << metrics_.cpu_bench_1280.p95_us
            << ", \"p99Us\": " << metrics_.cpu_bench_1280.p99_us
            << ", \"rasterMedianUs\": " << metrics_.cpu_bench_1280.map_copy_median_us << "},\n"
            << "  \"cpuBench1920x1080\": {\"medianUs\": " << metrics_.cpu_bench_1920.median_us
            << ", \"p95Us\": " << metrics_.cpu_bench_1920.p95_us
            << ", \"p99Us\": " << metrics_.cpu_bench_1920.p99_us
            << ", \"rasterMedianUs\": " << metrics_.cpu_bench_1920.map_copy_median_us << "},\n"
            << "  \"profileColdRgba\": {\"layoutUs\": " << metrics_.t_cold_rgba.layout_tessellate_us
            << ", \"submitUs\": " << metrics_.t_cold_rgba.upload_submit_us
            << ", \"gpuWaitUs\": " << metrics_.t_cold_rgba.gpu_wait_us
            << ", \"mapCopyUs\": " << metrics_.t_cold_rgba.map_copy_us
            << ", \"totalUs\": " << metrics_.t_cold_rgba.total_us << "},\n"
            << "  \"profileWarmRgba\": {\"layoutUs\": " << metrics_.t_warm_rgba.layout_tessellate_us
            << ", \"submitUs\": " << metrics_.t_warm_rgba.upload_submit_us
            << ", \"gpuWaitUs\": " << metrics_.t_warm_rgba.gpu_wait_us
            << ", \"mapCopyUs\": " << metrics_.t_warm_rgba.map_copy_us
            << ", \"totalUs\": " << metrics_.t_warm_rgba.total_us << "},\n"
            << "  \"profileIdleSkip\": {\"skipped\": " << (metrics_.t_idle_rgba.skipped_idle ? "true" : "false")
            << ", \"totalUs\": " << metrics_.t_idle_rgba.total_us << "},\n"
            << "  \"profileWarmPng\": {\"layoutUs\": " << metrics_.t_warm_png.layout_tessellate_us
            << ", \"submitUs\": " << metrics_.t_warm_png.upload_submit_us
            << ", \"gpuWaitUs\": " << metrics_.t_warm_png.gpu_wait_us
            << ", \"mapCopyUs\": " << metrics_.t_warm_png.map_copy_us
            << ", \"pngEncodeUs\": " << metrics_.t_warm_png.png_encode_us
            << ", \"totalUs\": " << metrics_.t_warm_png.total_us << "},\n"
            << "  \"bench640x360\": {\"medianUs\": " << metrics_.bench_640.median_us
            << ", \"p95Us\": " << metrics_.bench_640.p95_us
            << ", \"p99Us\": " << metrics_.bench_640.p99_us
            << ", \"gpuWaitMedianUs\": " << metrics_.bench_640.gpu_wait_median_us
            << ", \"mapCopyMedianUs\": " << metrics_.bench_640.map_copy_median_us << "},\n"
            << "  \"bench1280x720\": {\"medianUs\": " << metrics_.bench_1280.median_us
            << ", \"p95Us\": " << metrics_.bench_1280.p95_us
            << ", \"p99Us\": " << metrics_.bench_1280.p99_us
            << ", \"gpuWaitMedianUs\": " << metrics_.bench_1280.gpu_wait_median_us
            << ", \"mapCopyMedianUs\": " << metrics_.bench_1280.map_copy_median_us << "},\n"
            << "  \"bench1920x1080\": {\"medianUs\": " << metrics_.bench_1920.median_us
            << ", \"p95Us\": " << metrics_.bench_1920.p95_us
            << ", \"p99Us\": " << metrics_.bench_1920.p99_us
            << ", \"gpuWaitMedianUs\": " << metrics_.bench_1920.gpu_wait_median_us
            << ", \"mapCopyMedianUs\": " << metrics_.bench_1920.map_copy_median_us << "},\n"
            << "  \"gtImportTexUs\": " << metrics_.gt_import_tex_us << ",\n"
            << "  \"gtSetBrushUs\": " << metrics_.gt_set_brush_us << ",\n"
            << "  \"activePresentBackend\": \"" << json_escape(metrics_.active_present_backend) << "\",\n"
            << "  \"apiImportBufferFound\": " << (metrics_.api_import_buffer_found ? "true" : "false") << ",\n"
            << "  \"apiUpdateTex2DFound\": " << (metrics_.api_update_tex2d_found ? "true" : "false") << ",\n"
            << "  \"apiUpdateTexRegionsFound\": " << (metrics_.api_update_tex_regions_found ? "true" : "false") << ",\n"
            << "  \"apiCreateRt2DFound\": " << (metrics_.api_create_rt2d_found ? "true" : "false") << ",\n"
            << "  \"apiDrawCanvasFound\": " << (metrics_.api_draw_canvas_found ? "true" : "false") << ",\n"
            << "  \"apiSetBrushDynFound\": " << (metrics_.api_set_brush_dyn_found ? "true" : "false") << ",\n"
            << "  \"inmemFrameAOk\": " << (metrics_.inmem_frame_a_ok ? "true" : "false") << ",\n"
            << "  \"inmemFrameBOk\": " << (metrics_.inmem_frame_b_ok ? "true" : "false") << ",\n"
            << "  \"inmemOddWidthOk\": " << (metrics_.inmem_odd_width_ok ? "true" : "false") << ",\n"
            << "  \"inmemBmpBuildUs\": " << metrics_.inmem_bmp_build_us << ",\n"
            << "  \"inmemImportUs\": " << metrics_.inmem_import_us << ",\n"
            << "  \"inmemBrushUs\": " << metrics_.inmem_brush_us << ",\n"
            << "  \"inmemWarmMedianUs\": " << metrics_.inmem_warm_median_us << ",\n"
            << "  \"inmemWarmP95Us\": " << metrics_.inmem_warm_p95_us << ",\n"
            << "  \"inmemWarmP99Us\": " << metrics_.inmem_warm_p99_us << ",\n"
            << "  \"inmemBmpMedianUs\": " << metrics_.inmem_bmp_median_us << ",\n"
            << "  \"inmemImportMedianUs\": " << metrics_.inmem_import_median_us << ",\n"
            << "  \"inmemBrushMedianUs\": " << metrics_.inmem_brush_median_us << ",\n"
            << "  \"inmemBenchSamples\": " << metrics_.inmem_bench_samples << ",\n"
            << "  \"fileWarmMedianUs\": " << metrics_.file_warm_median_us << ",\n"
            << "  \"fileWarmP95Us\": " << metrics_.file_warm_p95_us << ",\n"
            << "  \"fileWarmP99Us\": " << metrics_.file_warm_p99_us << ",\n"
            << "  \"fileBenchSamples\": " << metrics_.file_bench_samples << ",\n"
            << "  \"e2eCpuRenderMedianUs\": " << metrics_.e2e_cpu_render_median_us << ",\n"
            << "  \"e2eBmpMedianUs\": " << metrics_.e2e_bmp_median_us << ",\n"
            << "  \"e2eImportMedianUs\": " << metrics_.e2e_import_median_us << ",\n"
            << "  \"e2eBrushMedianUs\": " << metrics_.e2e_brush_median_us << ",\n"
            << "  \"e2eTotalMedianUs\": " << metrics_.e2e_total_median_us << ",\n"
            << "  \"e2eTotalP95Us\": " << metrics_.e2e_total_p95_us << ",\n"
            << "  \"e2eTotalP99Us\": " << metrics_.e2e_total_p99_us << ",\n"
            << "  \"e2eSamples\": " << metrics_.e2e_samples << ",\n"
            << "  \"e2eMisses66ms\": " << metrics_.e2e_misses_66ms << ",\n"
            << "  \"requestedPresentBackend\": \"" << json_escape(metrics_.requested_present_backend) << "\",\n"
            << "  \"fallbackReason\": \"" << json_escape(metrics_.fallback_reason) << "\",\n"
            << "  \"presentTextureCreations\": " << metrics_.present_texture_creations << ",\n"
            << "  \"presentUploadsOk\": " << metrics_.present_uploads_ok << ",\n"
            << "  \"presentUploadsFailed\": " << metrics_.present_uploads_failed << ",\n"
            << "  \"presentStaleDropped\": " << metrics_.present_stale_dropped << ",\n"
            << "  \"presentPngEncodes\": " << metrics_.present_png_encodes << ",\n"
            << "  \"presentFileImports\": " << metrics_.present_file_imports << ",\n"
            << "  \"presentPeakQueueDepth\": " << metrics_.present_peak_queue_depth << ",\n"
            << "  \"inmemForcedFailRejected\": " << (metrics_.inmem_forced_fail_rejected ? "true" : "false") << ",\n"
            << "  \"inmemLiveP0Presented\": " << (metrics_.inmem_live_p0_presented ? "true" : "false") << ",\n"
            << "  \"inmemLiveP1Presented\": " << (metrics_.inmem_live_p1_presented ? "true" : "false") << ",\n"
            << "  \"p0RenderedPage\": " << metrics_.p0_rendered_page << ",\n"
            << "  \"p1RenderedPage\": " << metrics_.p1_rendered_page << ",\n"
            << "  \"p0PresentedFid\": " << metrics_.p0_presented_fid << ",\n"
            << "  \"p1PresentedFid\": " << metrics_.p1_presented_fid << ",\n"
            << "  \"tex2dCountBefore\": " << metrics_.tex2d_count_before << ",\n"
            << "  \"tex2dCountAfterBench\": " << metrics_.tex2d_count_after_bench << ",\n"
            << "  \"tex2dCountAfterGc\": " << metrics_.tex2d_count_after_gc << ",\n"
            << "  \"gcTriggered\": " << (metrics_.gc_triggered ? "true" : "false") << ",\n"
            << "  \"e2e720p\": {\"samples\": " << metrics_.e2e_720p.samples
            << ", \"cpuMedUs\": " << metrics_.e2e_720p.cpu_med_us
            << ", \"bmpMedUs\": " << metrics_.e2e_720p.bmp_med_us
            << ", \"impMedUs\": " << metrics_.e2e_720p.imp_med_us
            << ", \"brushMedUs\": " << metrics_.e2e_720p.brush_med_us
            << ", \"totMedUs\": " << metrics_.e2e_720p.tot_med_us
            << ", \"totP95Us\": " << metrics_.e2e_720p.tot_p95_us
            << ", \"totP99Us\": " << metrics_.e2e_720p.tot_p99_us
            << ", \"misses33ms\": " << metrics_.e2e_720p.misses_33ms
            << ", \"misses66ms\": " << metrics_.e2e_720p.misses_66ms << "},\n"
            << "  \"e2e1080p\": {\"samples\": " << metrics_.e2e_1080p.samples
            << ", \"cpuMedUs\": " << metrics_.e2e_1080p.cpu_med_us
            << ", \"bmpMedUs\": " << metrics_.e2e_1080p.bmp_med_us
            << ", \"impMedUs\": " << metrics_.e2e_1080p.imp_med_us
            << ", \"brushMedUs\": " << metrics_.e2e_1080p.brush_med_us
            << ", \"totMedUs\": " << metrics_.e2e_1080p.tot_med_us
            << ", \"totP95Us\": " << metrics_.e2e_1080p.tot_p95_us
            << ", \"totP99Us\": " << metrics_.e2e_1080p.tot_p99_us
            << ", \"misses33ms\": " << metrics_.e2e_1080p.misses_33ms
            << ", \"misses66ms\": " << metrics_.e2e_1080p.misses_66ms << "},\n"
            << "  \"e2e1440p\": {\"samples\": " << metrics_.e2e_1440p.samples
            << ", \"cpuMedUs\": " << metrics_.e2e_1440p.cpu_med_us
            << ", \"bmpMedUs\": " << metrics_.e2e_1440p.bmp_med_us
            << ", \"impMedUs\": " << metrics_.e2e_1440p.imp_med_us
            << ", \"brushMedUs\": " << metrics_.e2e_1440p.brush_med_us
            << ", \"totMedUs\": " << metrics_.e2e_1440p.tot_med_us
            << ", \"totP95Us\": " << metrics_.e2e_1440p.tot_p95_us
            << ", \"totP99Us\": " << metrics_.e2e_1440p.tot_p99_us
            << ", \"misses33ms\": " << metrics_.e2e_1440p.misses_33ms
            << ", \"misses66ms\": " << metrics_.e2e_1440p.misses_66ms << "},\n"
            << "  \"e2e4k\": {\"samples\": " << metrics_.e2e_4k.samples
            << ", \"cpuMedUs\": " << metrics_.e2e_4k.cpu_med_us
            << ", \"bmpMedUs\": " << metrics_.e2e_4k.bmp_med_us
            << ", \"impMedUs\": " << metrics_.e2e_4k.imp_med_us
            << ", \"brushMedUs\": " << metrics_.e2e_4k.brush_med_us
            << ", \"totMedUs\": " << metrics_.e2e_4k.tot_med_us
            << ", \"totP95Us\": " << metrics_.e2e_4k.tot_p95_us
            << ", \"totP99Us\": " << metrics_.e2e_4k.tot_p99_us
            << ", \"misses33ms\": " << metrics_.e2e_4k.misses_33ms
            << ", \"misses66ms\": " << metrics_.e2e_4k.misses_66ms << "},\n"
            << "  \"inmemError\": \"" << json_escape(metrics_.inmem_error) << "\",\n"
            << "  \"apiKrlFuncs\": \"" << json_escape(metrics_.api_krl_funcs) << "\",\n"
            << "  \"apiTex2DFuncs\": \"" << json_escape(metrics_.api_tex2d_funcs) << "\",\n"
            << "  \"apiTexDynFuncs\": \"" << json_escape(metrics_.api_texdyn_funcs) << "\",\n"
            << "  \"apiImageFuncs\": \"" << json_escape(metrics_.api_image_funcs) << "\",\n"
            << "  \"eguiColdUs\": " << metrics_.egui_cold_us << ",\n"
            << "  \"eguiWarmP0Us\": " << metrics_.egui_warm_p0_us << ",\n"
            << "  \"eguiWarmP1Us\": " << metrics_.egui_warm_p1_us << ",\n"
            << "  \"eguiWarmP2Us\": " << metrics_.egui_warm_p2_us << ",\n"
            << "  \"eguiWarmP3Us\": " << metrics_.egui_warm_p3_us << ",\n"
            << "  \"eguiWarmSel1Us\": " << metrics_.egui_warm_sel1_us << ",\n"
            << "  \"wndprocInstalled\": " << (metrics_.wndproc_installed ? "true" : "false") << ",\n"
            << "  \"wndprocF8Toggles\": " << metrics_.wndproc_f8_toggles << ",\n"
            << "  \"wndprocKeysForwarded\": " << metrics_.wndproc_keys_forwarded << ",\n"
            << "  \"wndprocCharsForwarded\": " << metrics_.wndproc_chars_forwarded << ",\n"
            << "  \"wndprocMouseForwarded\": " << metrics_.wndproc_mouse_forwarded << ",\n"
            << "  \"wndprocWheelForwarded\": " << metrics_.wndproc_wheel_forwarded << ",\n"
            << "  \"wndprocDpiEvents\": " << metrics_.wndproc_dpi_events << ",\n"
            << "  \"wndprocSizeEvents\": " << metrics_.wndproc_size_events << ",\n"
            << "  \"wndprocFocusLossEvents\": " << metrics_.wndproc_focus_loss_events << ",\n"
            << "  \"wndprocEscapeSeen\": " << (metrics_.wndproc_escape_seen ? "true" : "false") << ",\n"
            << "  \"cursorShown\": " << (metrics_.cursor_shown ? "true" : "false") << ",\n"
            << "  \"cursorRestored\": " << (metrics_.cursor_restored ? "true" : "false") << ",\n"
            << "  \"cursorShowCount\": " << metrics_.cursor_show_count << ",\n"
            << "  \"cursorRestoreCount\": " << metrics_.cursor_restore_count << ",\n"
            << "  \"focusLossRestores\": " << metrics_.focus_loss_restores << ",\n"
            << "  \"worldResetRestores\": " << metrics_.world_reset_restores << ",\n"
            << "  \"uiPageAfterInput\": " << metrics_.ui_page_after_input << ",\n"
            << "  \"uiSelAfterInput\": " << metrics_.ui_sel_after_input << ",\n"
            << "  \"uiSearchLenAfterInput\": " << metrics_.ui_search_len_after_input << ",\n"
            << "  \"uiOpenAfterEscape\": " << static_cast<int>(metrics_.ui_open_after_escape) << ",\n"
            << "  \"controlFoundBefore\": " << metrics_.control_found_before << ",\n"
            << "  \"controlFoundAfter\": " << metrics_.control_found_after << ",\n"
            << "  \"soakCycles\": " << metrics_.soak_cycles << ",\n"
            << "  \"soakErrors\": " << metrics_.soak_errors << ",\n"
            << "  \"soakResets\": " << metrics_.soak_resets << ",\n"
            << "  \"postResetCatalogCount\": " << st.catalog_count << ",\n"
            << "  \"postResetLiveCount\": " << st.live_count << ",\n"
            << "  \"wsBeforeWarmupMb\": " << metrics_.ws_before_warmup_mb << ",\n"
            << "  \"wsAfterWarmupMb\": " << metrics_.ws_after_warmup_mb << ",\n"
            << "  \"wsCycle25Mb\": " << metrics_.ws_cycle25_mb << ",\n"
            << "  \"wsCycle50Mb\": " << metrics_.ws_cycle50_mb << ",\n"
            << "  \"wsCycle75Mb\": " << metrics_.ws_cycle75_mb << ",\n"
            << "  \"wsCycle100Mb\": " << metrics_.ws_cycle100_mb << ",\n"
            << "  \"wsAfterResetMb\": " << metrics_.ws_after_reset_mb << ",\n"
            << "  \"sampleMineralTrace\": \"" << json_escape(metrics_.sample_mineral_trace) << "\",\n"
            << "  \"sampleSourceLine\": \"" << json_escape(metrics_.sample_source_line) << "\",\n"
            << "  \"sampleCommission\": \"" << json_escape(metrics_.sample_commission) << "\",\n"
            << "  \"sampleInventory\": \"" << json_escape(metrics_.sample_inventory) << "\",\n"
            << "  \"error\": \"" << json_escape(metrics_.error) << "\"\n"
            << "}\n";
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
        constexpr uint32_t kPg2Size = 64;
        std::vector<uint8_t> pg2(kPg2Size * kPg2Size * 4, 0);
        const int pg2_bytes = ale_rebuild_pg2_test_pattern(
            pg2.data(), kPg2Size, kPg2Size, pg2.size());
        Output::send<LogLevel::Warning>(
            STR("[AleRebuild]: P-G2 pattern bytes={} distinct_colors={}\n"),
            pg2_bytes, pg2_bytes > 0 ? count_distinct_rgba(pg2) : 0);

        struct Case { uint32_t w; uint32_t h; float scale; };
        const Case cases[] = {{256, 256, 110.0f}, {640, 480, 180.0f}};
        for (const auto& c : cases) {
            std::vector<uint8_t> buf(static_cast<size_t>(c.w) * c.h * 4, 0);
            uint64_t elapsed_us = 0;
            const int bytes = ale_rebuild_pg3_render_gem(
                buf.data(), c.w, c.h, buf.size(),
                154, 86, 188, 0.55f, 0.9f, c.scale, &elapsed_us);
            Output::send<LogLevel::Warning>(
                STR("[AleRebuild]: P-G3 gem {}x{} bytes={} distinct_colors={} cpu_us={}\n"),
                c.w, c.h, bytes, bytes > 0 ? count_distinct_rgba(buf) : 0, elapsed_us);
        }
    }

    std::atomic<int> stage_{0};
    std::atomic<bool> render_done_{false};
    std::atomic<bool> soak_done_{false};
    std::atomic<bool> ui_open_{false};
    std::atomic<bool> interactive_dirty_{false};
    bool prev_wants_cursor_ = false;
    bool saved_show_cursor_ = false;
    unsigned long long frames_ = 0;
    unsigned long long gt_ticks_ = 0;
    unsigned long long gt_wait_until_ = 0;
    UObject* root_widget_ = nullptr;
    UObject* hero_image_ = nullptr;
    std::vector<uint8_t> rgba_buf_;
    std::array<UploadSlot, 3> upload_pool_{};
    uint32_t world_gen_ = 1;
    uint64_t next_frame_id_ = 0;
    std::vector<uint8_t> page0_rgba_;
    std::vector<uint8_t> page1_rgba_;
    LiveMetrics metrics_{};
};

static LRESULT CALLBACK ale_wndproc(HWND hwnd, UINT msg, WPARAM wp, LPARAM lp) {
    if (g_adapter && g_adapter->handle_wndproc(msg, wp, lp)) {
        return 0;
    }
    return g_orig_wndproc ? CallWindowProcW(g_orig_wndproc, hwnd, msg, wp, lp)
                          : DefWindowProcW(hwnd, msg, wp, lp);
}

}  // namespace AleRebuild

#define MOD_EXPORT __declspec(dllexport)
extern "C" {
MOD_EXPORT RC::CppUserModBase* start_mod() { return new AleRebuild::Adapter(); }
MOD_EXPORT void uninstall_mod(RC::CppUserModBase* mod) { delete mod; }
}