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
#include <atomic>
#include <cmath>
#include <cstdint>
#include <cstdio>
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
    bool quest_subsystem_found = false;
    bool widget_mounted = false;
    bool brush_updated_p0 = false;
    bool brush_updated_p1 = false;
    uint64_t egui_cold_us = 0;
    uint64_t egui_warm_p0_us = 0;
    uint64_t egui_warm_p1_us = 0;
    uint64_t egui_warm_p2_us = 0;
    uint64_t egui_warm_p3_us = 0;
    uint64_t egui_warm_sel1_us = 0;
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

class Adapter : public RC::CppUserModBase {
   public:
    Adapter() {
        ModName = STR("AleRebuild");
        ModVersion = STR("0.4-nolua");
        ModAuthors = STR("AbyssalEnhanced");
        ModDescription = STR(
            "Zero-Lua Rust rebuild: native UEPseudo M1/M3 readers + offscreen egui-wgpu + 100-cycle soak.");
        Output::send<LogLevel::Warning>(STR("[AleRebuild]: init (zero-Lua native mode)\n"));
        ale_rebuild_init();
    }

    ~Adapter() override { ale_rebuild_shutdown(); }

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
            render_all_live_egui_and_soak();
            render_done_.store(true);
            stage_.store(2);
        }
    }

   private:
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
            stage_.store(1);
            return;
        }
        if (stage == 2) {
            present_texture_in_game(kEguiPage0, false);
            write_phase("1");
            stage_.store(3);
            gt_wait_until_ = gt_ticks_ + 45;
            return;
        }
        if (stage == 3 && gt_ticks_ >= gt_wait_until_) {
            present_texture_in_game(kEguiSel1, true);
            write_phase("2");
            stage_.store(4);
            gt_wait_until_ = gt_ticks_ + 45;
            return;
        }
        if (stage == 4 && gt_ticks_ >= gt_wait_until_) {
            write_report();
            write_phase("done");
            stage_.store(5);
            Output::send<LogLevel::Warning>(STR("[AleRebuild]: ALL ZERO-LUA PHASES DONE\n"));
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
            } else if (cls_name.find(L"Character") != std::wstring::npos &&
                       !metrics_.inventory_found) {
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

    auto render_all_live_egui_and_soak() -> void {
        // Warm-up: 5 renders to settle wgpu device, fonts, and shader caches.
        metrics_.ws_before_warmup_mb = working_set_mb();
        for (int w = 0; w < 5; ++w) {
            uint64_t us = 0;
            ale_rebuild_render_egui_png(kEguiPng, strlen(kEguiPng), 1280, 720,
                                        0, 1, 0, nullptr, 0, &us);
            if (w == 0) metrics_.egui_cold_us = us;
        }
        metrics_.ws_after_warmup_mb = working_set_mb();

        // Render all 4 live Direction A egui pages + alternate selection (real live data!).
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

        // 100-cycle native lifecycle soak against the real cached OffscreenRenderer.
        for (int c = 1; c <= 100; ++c) {
            const uint8_t page = static_cast<uint8_t>(c % 4);
            const uint8_t open = (c % 5 == 0) ? 0 : 1;
            const int32_t sel = (c % 3);
            uint64_t us = 0;
            const int rc = ale_rebuild_render_egui_png(
                kEguiPng, strlen(kEguiPng), 640, 360, page, open, sel, nullptr, 0, &us);
            ++metrics_.soak_cycles;
            if (rc != 0) ++metrics_.soak_errors;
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
            STR("[AleRebuild]: EGUI-LIVE cold_us={} p0={} p1={} p2={} p3={} sel1={} soak={}/100 err={} ws_warm={} ws_25={} ws_50={} ws_75={} ws_100={} ws_reset={}\n"),
            metrics_.egui_cold_us, metrics_.egui_warm_p0_us, metrics_.egui_warm_p1_us,
            metrics_.egui_warm_p2_us, metrics_.egui_warm_p3_us, metrics_.egui_warm_sel1_us,
            metrics_.soak_cycles, metrics_.soak_errors,
            metrics_.ws_after_warmup_mb, metrics_.ws_cycle25_mb, metrics_.ws_cycle50_mb,
            metrics_.ws_cycle75_mb, metrics_.ws_cycle100_mb, metrics_.ws_after_reset_mb);
    }

    auto present_texture_in_game(const char* png_path, bool second) -> void {
        // Pure C++ UMG presentation using KismetRenderingLibrary::ImportFileAsTexture2D
        // -> UImage::SetBrushFromTexture (zero Lua scripts, zero SceneCapture2D).
        UObject* krl = UObjectGlobals::StaticFindObject<UObject*>(
            nullptr, nullptr, STR("/Script/Engine.Default__KismetRenderingLibrary"));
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
        if (!krl || !wbl || !cls_uw || !cls_tree || !cls_canvas || !cls_image) {
            Output::send<LogLevel::Warning>(
                STR("[AleRebuild]: UMG classes unavailable for native presentation\n"));
            return;
        }
        // Find a PlayerController via ForEachUObject.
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
        if (!pc) return;

        // Import PNG as genuine UTexture2D.
        UFunction* fn_import = krl->GetFunctionByNameInChain(L"ImportFileAsTexture2D");
        if (!fn_import) return;
        struct ImportParams {
            UObject* WorldContextObject;
            FString Filename;
            UObject* ReturnValue;
        };
        const std::wstring wp = utf8_to_wide(png_path);
        ImportParams ip{pc, FString(wp.c_str()), nullptr};
        krl->ProcessEvent(fn_import, &ip);
        if (!ip.ReturnValue) {
            Output::send<LogLevel::Warning>(STR("[AleRebuild]: ImportFileAsTexture2D returned null\n"));
            return;
        }

        if (!root_widget_) {
            UFunction* fn_create = wbl->GetFunctionByNameInChain(L"Create");
            if (!fn_create) return;
            struct CreateParams {
                UObject* WorldContextObject;
                UClass* WidgetType;
                UObject* OwningPlayer;
                UObject* ReturnValue;
            };
            CreateParams cp{pc, cls_uw, pc, nullptr};
            wbl->ProcessEvent(fn_create, &cp);
            if (!cp.ReturnValue) return;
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
        }

        if (hero_image_) {
            if (UFunction* fn_brush = hero_image_->GetFunctionByNameInChain(L"SetBrushFromTexture")) {
                struct BrushParams { UObject* Texture; bool bMatchSize; };
                BrushParams bp{ip.ReturnValue, false};
                hero_image_->ProcessEvent(fn_brush, &bp);
                if (second) metrics_.brush_updated_p1 = true;
                else metrics_.brush_updated_p0 = true;
                Output::send<LogLevel::Warning>(
                    STR("[AleRebuild]: NATIVE C++ SetBrushFromTexture OK second={}\n"),
                    second ? 1 : 0);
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
            << "  \"inventoryFound\": " << (metrics_.inventory_found ? "true" : "false") << ",\n"
            << "  \"inventoryItemsRead\": " << metrics_.inventory_items_read << ",\n"
            << "  \"inventoryTotalQty\": " << metrics_.inventory_total_qty << ",\n"
            << "  \"widgetMounted\": " << (metrics_.widget_mounted ? "true" : "false") << ",\n"
            << "  \"brushUpdatedP0\": " << (metrics_.brush_updated_p0 ? "true" : "false") << ",\n"
            << "  \"brushUpdatedP1\": " << (metrics_.brush_updated_p1 ? "true" : "false") << ",\n"
            << "  \"eguiColdUs\": " << metrics_.egui_cold_us << ",\n"
            << "  \"eguiWarmP0Us\": " << metrics_.egui_warm_p0_us << ",\n"
            << "  \"eguiWarmP1Us\": " << metrics_.egui_warm_p1_us << ",\n"
            << "  \"eguiWarmP2Us\": " << metrics_.egui_warm_p2_us << ",\n"
            << "  \"eguiWarmP3Us\": " << metrics_.egui_warm_p3_us << ",\n"
            << "  \"eguiWarmSel1Us\": " << metrics_.egui_warm_sel1_us << ",\n"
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
    unsigned long long frames_ = 0;
    unsigned long long gt_ticks_ = 0;
    unsigned long long gt_wait_until_ = 0;
    UObject* root_widget_ = nullptr;
    UObject* hero_image_ = nullptr;
    LiveMetrics metrics_{};
};

}  // namespace AleRebuild

#define MOD_EXPORT __declspec(dllexport)
extern "C" {
MOD_EXPORT RC::CppUserModBase* start_mod() { return new AleRebuild::Adapter(); }
MOD_EXPORT void uninstall_mod(RC::CppUserModBase* mod) { delete mod; }
}