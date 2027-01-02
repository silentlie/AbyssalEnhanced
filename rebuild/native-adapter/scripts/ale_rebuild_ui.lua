-- Direction A (Native game extension) live catalogue powered by real DT_MineralMaterial
-- rows and the proven Rust/gem-proto -> PNG -> UTexture2D -> UImage pipeline.
-- Zero SceneCapture2D, zero mod-spawned actors, zero FName dependency.

local OUT_DIR = "C:\\UnrealCI\\Artifacts\\rebuild-smoke"
local INGEST_FILE = OUT_DIR .. "\\catalog_ingest.txt"
local INGEST_DONE = OUT_DIR .. "\\catalog_done.txt"
local RUST_JSON = OUT_DIR .. "\\catalog_from_rust.json"
local RESET_FILE = OUT_DIR .. "\\world_reset.txt"
local RESET_DONE = OUT_DIR .. "\\world_reset_done.txt"
local REQ_FILE = OUT_DIR .. "\\render_req.txt"
local DONE_FILE = OUT_DIR .. "\\render_done.txt"
local PHASE_FILE = OUT_DIR .. "\\phase.txt"
local DT_PATH = "/Game/AGCMC/OreAndGem/DT_MineralMaterial.DT_MineralMaterial"

-- Direction A palette (linear RGB converted from sRGB hex per ale_theme.lua)
local function srgb_to_lin(c)
    local x = c / 255.0
    if x <= 0.04045 then return x / 12.92 end
    return ((x + 0.055) / 1.055) ^ 2.4
end
local function hex(r, g, b, a)
    return { R = srgb_to_lin(r), G = srgb_to_lin(g), B = srgb_to_lin(b), A = a or 1.0 }
end

local THEME = {
    shell     = hex(0x18, 0x15, 0x12, 0.96), -- near-black charcoal
    top       = hex(0x22, 0x1D, 0x17, 1.00), -- dark header plaque
    listBg    = hex(0x21, 0x1C, 0x16, 1.00), -- sidebar panel
    brass     = hex(0xB6, 0x8C, 0x4E, 1.00), -- brass frame/accent
    parchment = hex(0xE4, 0xCD, 0xA7, 1.00), -- parchment detail surface
    ink       = hex(0x23, 0x1A, 0x12, 1.00), -- dark ink on parchment
    mutedInk  = hex(0x5B, 0x48, 0x34, 1.00), -- muted brown on parchment
    listText  = hex(0xEC, 0xE0, 0xCB, 1.00), -- parchment text on dark
    selPlum   = hex(0x51, 0x2A, 0x63, 1.00), -- amethyst selection highlight
    selText   = hex(0xF5, 0xEC, 0xFA, 1.00),
}

local function log(msg)
    print("[AleRebuildUI]: " .. tostring(msg) .. "\n")
end

local function write_file(path, text)
    local f = io.open(path, "w")
    if not f then return false end
    f:write(text)
    f:close()
    return true
end

local function read_file(path)
    local f = io.open(path, "r")
    if not f then return nil end
    local s = f:read("*a")
    f:close()
    return s
end

local function lin_to_srgb_u8(v)
    local x = tonumber(v) or 0.0
    if x < 0.0 then x = 0.0 end
    if x > 1.0 then x = 1.0 end
    local s = (x <= 0.0031308) and (x * 12.92) or (1.055 * (x ^ (1.0 / 2.4)) - 0.055)
    local u = math.floor(s * 255.0 + 0.5)
    if u < 0 then return 0 end
    if u > 255 then return 255 end
    return u
end

local function scalar(v)
    if v == nil then return nil end
    local t = type(v)
    if t == "string" or t == "number" or t == "boolean" then return v end
    local ok, s = pcall(function() return v:ToString() end)
    if ok and type(s) == "string" then return s end
    return tostring(v)
end

local function safe_get(obj, key)
    local ok, v = pcall(function() return obj[key] end)
    if ok then return v end
    return nil
end

local function valid(obj)
    if obj == nil then return false end
    local ok, v = pcall(function() return obj:IsValid() end)
    return ok and v == true
end

local function obj_name(v)
    if v == nil then return "" end
    if type(v) == "string" then return v end
    local ok, s = pcall(function() return v:GetFullName() end)
    if ok and type(s) == "string" then return s end
    local ok2, s2 = pcall(function() return v:GetFName():ToString() end)
    if ok2 and type(s2) == "string" then return s2 end
    return tostring(scalar(v) or "")
end

local function read_minerals()
    local dt = StaticFindObject(DT_PATH)
    if not valid(dt) then
        pcall(function() dt = LoadAsset(DT_PATH) end)
        if not valid(dt) then dt = StaticFindObject(DT_PATH) end
    end
    if not valid(dt) then
        return nil, "DT_MineralMaterial unavailable at " .. DT_PATH
    end

    local rows = {}
    local err_count = 0
    local ok, err = pcall(function()
        dt:ForEachRow(function(id, row)
            local rok, rec = pcall(function()
                local col = safe_get(row, "Color")
                local r = col and lin_to_srgb_u8(scalar(safe_get(col, "R"))) or 160
                local g = col and lin_to_srgb_u8(scalar(safe_get(col, "G"))) or 160
                local b = col and lin_to_srgb_u8(scalar(safe_get(col, "B"))) or 160
                local ore = obj_name(safe_get(row, "OreAsMaterial"))
                ore = ore:gsub("[\t\r\n]+", " ")
                local name = scalar(safe_get(row, "MineralName"))
                if name == nil or name == "" then name = tostring(id) end
                name = tostring(name):gsub("[\t\r\n]+", " ")
                local rid = tostring(id):gsub("[\t\r\n]+", "_")
                local price = tonumber(scalar(safe_get(row, "Price"))) or 0
                return {
                    id = rid,
                    name = name,
                    raw_family = ore,
                    family = "Unknown",
                    rank = tonumber(scalar(safe_get(row, "GemRank"))) or 0,
                    hidden = scalar(safe_get(row, "bHideInCodex")) == true,
                    hardness = tonumber(scalar(safe_get(row, "Hardness"))) or 0,
                    toughness = tonumber(scalar(safe_get(row, "Toughness"))) or 0,
                    price = price,
                    rgb = { r, g, b },
                }
            end)
            if rok and rec then
                rows[#rows + 1] = rec
            else
                err_count = err_count + 1
            end
        end)
    end)
    if not ok then return nil, "ForEachRow failed: " .. tostring(err) end
    table.sort(rows, function(a, b)
        if a.rank ~= b.rank then return a.rank > b.rank end
        return a.id < b.id
    end)
    return rows, nil, err_count
end

local function pick_two_distinct_gems(rows)
    local gems = {}
    for _, r in ipairs(rows) do
        if not r.hidden and r.rank > 0 then
            gems[#gems + 1] = r
        end
    end
    if #gems < 2 then gems = rows end
    if #gems == 0 then return nil, nil end
    local first = gems[1]
    local best = gems[2] or gems[1]
    local best_dist = -1
    for i = 2, #gems do
        local g = gems[i]
        local dr = g.rgb[1] - first.rgb[1]
        local dg = g.rgb[2] - first.rgb[2]
        local db = g.rgb[3] - first.rgb[3]
        local d = dr * dr + dg * dg + db * db
        if d > best_dist then
            best_dist = d
            best = g
        end
    end
    return first, best
end

-- UMG widget helpers
local cls = {}
local function uclass(path)
    if not cls[path] then cls[path] = StaticFindObject(path) end
    return cls[path]
end

local function place(canvas, widget, x0, y0, x1, y1)
    local slot = canvas:AddChildToCanvas(widget)
    slot:SetAnchors({ Minimum = { X = x0, Y = y0 }, Maximum = { X = x1, Y = y1 } })
    slot:SetOffsets({ Left = 0, Top = 0, Right = 0, Bottom = 0 })
    return slot
end

local function make_panel(tree, canvas, x0, y0, x1, y1, color)
    local b = StaticConstructObject(uclass("/Script/UMG.Border"), tree)
    b:SetBrushColor(color)
    b:SetVisibility(3) -- HitTestInvisible
    place(canvas, b, x0, y0, x1, y1)
    return b
end

local function make_text(tree, canvas, x0, y0, x1, y1, str, color, size)
    local t = StaticConstructObject(uclass("/Script/UMG.TextBlock"), tree)
    t:SetText(FText(str))
    t:SetColorAndOpacity({ SpecifiedColor = color, ColorUseRule = 0 })
    pcall(function()
        local font = t.Font
        font.Size = size or 16
        t:SetFont(font)
    end)
    place(canvas, t, x0, y0, x1, y1)
    return t
end

local S = {
    tries = 0,
    rows = {},
    visible = {},
    row_bg = {},
    row_txt = {},
    root = nil,
    pc = nil,
    krl = nil,
    hero_img = nil,
    detail_title = nil,
    detail_id = nil,
    detail_meta = nil,
    detail_stats = nil,
    detail_colour = nil,
    status_line = nil,
}

local function build_ui()
    local lib = StaticFindObject("/Script/UMG.Default__WidgetBlueprintLibrary")
    local root = lib:Create(S.pc, uclass("/Script/UMG.UserWidget"), S.pc)
    local tree = StaticConstructObject(uclass("/Script/UMG.WidgetTree"), root)
    root.WidgetTree = tree
    local canvas = StaticConstructObject(uclass("/Script/UMG.CanvasPanel"), tree)
    tree.RootWidget = canvas

    -- Outer brass frame + charcoal shell
    make_panel(tree, canvas, 0.04, 0.05, 0.96, 0.95, THEME.brass)
    make_panel(tree, canvas, 0.045, 0.058, 0.955, 0.942, THEME.shell)

    -- Header plaque
    make_panel(tree, canvas, 0.045, 0.058, 0.955, 0.145, THEME.top)
    make_panel(tree, canvas, 0.045, 0.142, 0.955, 0.146, THEME.brass)
    make_text(tree, canvas, 0.065, 0.072, 0.62, 0.132,
        "ABYSSAL LAPIDARY — Native Catalogue", THEME.brass, 20)
    make_text(tree, canvas, 0.64, 0.080, 0.935, 0.130,
        "LIVE DT_MineralMaterial (" .. tostring(#S.rows) .. " rows)", THEME.listText, 12)

    -- Left master list panel
    make_panel(tree, canvas, 0.06, 0.165, 0.42, 0.92, THEME.listBg)
    make_text(tree, canvas, 0.075, 0.180, 0.40, 0.220,
        "VISIBLE SPECIMENS (Direction A)", THEME.brass, 12)

    local max_rows = math.min(#S.visible, 10)
    local row_h = 0.062
    for i = 1, max_rows do
        local r = S.visible[i]
        local y0 = 0.230 + (i - 1) * (row_h + 0.005)
        local y1 = y0 + row_h
        S.row_bg[i] = make_panel(tree, canvas, 0.072, y0, 0.408, y1, THEME.shell)
        S.row_txt[i] = make_text(tree, canvas, 0.084, y0 + 0.010, 0.398, y1 - 0.006,
            string.format("%s  ·  %s (R%d)", r.name, r.family, r.rank), THEME.listText, 12)
    end

    -- Right parchment detail panel with brass border
    make_panel(tree, canvas, 0.44, 0.165, 0.94, 0.92, THEME.brass)
    make_panel(tree, canvas, 0.444, 0.172, 0.936, 0.913, THEME.parchment)

    -- Square SizeBox for the hero gem (no 16:9 horizontal stretch!)
    local size_box = StaticConstructObject(uclass("/Script/UMG.SizeBox"), tree)
    size_box:SetWidthOverride(200.0)
    size_box:SetHeightOverride(200.0)
    local img = StaticConstructObject(uclass("/Script/UMG.Image"), tree)
    size_box:SetContent(img)
    local sb_slot = canvas:AddChildToCanvas(size_box)
    sb_slot:SetAnchors({ Minimum = { X = 0.47, Y = 0.21 }, Maximum = { X = 0.47, Y = 0.21 } })
    sb_slot:SetOffsets({ Left = 0, Top = 0, Right = 200, Bottom = 200 })
    S.hero_img = img

    -- Detail fields on parchment
    S.detail_title  = make_text(tree, canvas, 0.70, 0.21, 0.92, 0.29, "—", THEME.ink, 22)
    S.detail_id     = make_text(tree, canvas, 0.70, 0.29, 0.92, 0.34, "—", THEME.mutedInk, 12)
    S.detail_meta   = make_text(tree, canvas, 0.70, 0.36, 0.92, 0.46, "—", THEME.ink, 14)
    S.detail_stats  = make_text(tree, canvas, 0.47, 0.62, 0.92, 0.74, "—", THEME.ink, 14)
    S.detail_colour = make_text(tree, canvas, 0.47, 0.74, 0.92, 0.80, "—", THEME.mutedInk, 12)
    S.status_line   = make_text(tree, canvas, 0.47, 0.82, 0.92, 0.89,
        "Display colour approx. · Procedural gem (Rust/gem-proto) · Read-only", THEME.mutedInk, 11)

    root:AddToViewport(1000)
    S.root = root
    log("Direction A live catalogue widget mounted (z=1000)")
end

local function update_selection_ui(gem)
    for i = 1, #S.row_bg do
        local r = S.visible[i]
        local selected = (r and r.id == gem.id)
        S.row_bg[i]:SetBrushColor(selected and THEME.selPlum or THEME.shell)
        S.row_txt[i]:SetColorAndOpacity({
            SpecifiedColor = selected and THEME.selText or THEME.listText,
            ColorUseRule = 0,
        })
    end
    S.detail_title:SetText(FText(gem.name))
    S.detail_id:SetText(FText(gem.id))
    S.detail_meta:SetText(FText(string.format("Family: %s\nGem Rank: %d", gem.family, gem.rank)))
    S.detail_stats:SetText(FText(string.format(
        "Hardness: %.2f   ·   Toughness: %.2f   ·   Base Price: %.0f",
        gem.hardness, gem.toughness, gem.price)))
    S.detail_colour:SetText(FText(string.format(
        "Game Color (sRGB): rgb(%d, %d, %d) — rendered live via Rust gem-proto",
        gem.rgb[1], gem.rgb[2], gem.rgb[3])))
end

local function parse_rust_catalog(json_str)
    -- Minimal parser for serde_json output of Vec<CatalogRecord>.
    -- Each record has: "id":"...","display_name":"...","family":"...","colour_rgb":[r,g,b],"rank":N,"value_minor":N,"hidden":true|false
    local by_id = {}
    local raw_ptr_hits = 0
    for obj in json_str:gmatch("%b{}") do
        local id = obj:match('"id"%s*:%s*"([^"]*)"')
        local name = obj:match('"display_name"%s*:%s*"([^"]*)"')
        local fam = obj:match('"family"%s*:%s*"([^"]*)"')
        local r, g, b = obj:match('"colour_rgb"%s*:%s*%[%s*(%d+)%s*,%s*(%d+)%s*,%s*(%d+)%s*%]')
        local rank = obj:match('"rank"%s*:%s*(%d+)')
        local hidden = obj:match('"hidden"%s*:%s*(true)')
        if fam and (fam:find("UObject:", 1, true) or fam:find("^0x")) then
            raw_ptr_hits = raw_ptr_hits + 1
        end
        if id then
            by_id[id] = {
                id = id,
                name = name or id,
                family = fam or "Unknown",
                rgb = { tonumber(r) or 160, tonumber(g) or 160, tonumber(b) or 160 },
                rank = tonumber(rank) or 0,
                hidden = (hidden == "true"),
            }
        end
    end
    return by_id, raw_ptr_hits
end

local function request_and_show(phase_id, gem, next_fn)
    local out_png = OUT_DIR .. "\\live_gem_" .. phase_id .. ".png"
    pcall(os.remove, DONE_FILE)
    local safe_id = gem.id:gsub("%s+", "_")
    write_file(REQ_FILE, string.format("LIVE %s %s\n", safe_id, out_png))
    log("phase " .. phase_id .. " requested LIVE gem=" .. gem.id .. " family=" .. gem.family ..
        " rgb=(" .. gem.rgb[1] .. "," .. gem.rgb[2] .. "," .. gem.rgb[3] .. ")")

    local waits = 0
    local function poll_done()
        waits = waits + 1
        local done = read_file(DONE_FILE)
        if not done then
            if waits > 60 then
                log("phase " .. phase_id .. " FAILED: timed out waiting for Rust render_done.txt")
                write_file(PHASE_FILE, "error:render_timeout:" .. phase_id)
                return
            end
            ExecuteInGameThreadAfterFrames(5, poll_done)
            return
        end
        local trimmed = done:gsub("[\r\n]+", "")
        local _, rc_str = trimmed:match("^(%S+)%s+(%-?%d+)")
        local rc_num = tonumber(rc_str) or -99
        log("phase " .. phase_id .. " rust render done: " .. trimmed)
        if rc_num ~= 0 then
            write_file(PHASE_FILE, "error:render_rc:" .. tostring(rc_num) .. ":" .. phase_id)
            return
        end
        local ok, err = pcall(function()
            update_selection_ui(gem)
            local tex = S.krl:ImportFileAsTexture2D(S.pc, out_png)
            assert(valid(tex), "ImportFileAsTexture2D returned invalid texture")
            local brushed = pcall(function() S.hero_img:SetBrushFromTexture(tex, false) end)
            if not brushed then S.hero_img:SetBrushFromTexture(tex) end
            local rok, ro = pcall(function() return S.hero_img.Brush.ResourceObject end)
            log("phase " .. phase_id .. " LIVE brush_ok=" .. tostring(rok) .. " tex=" .. tostring(scalar(ro)))
        end)
        if not ok then
            log("phase " .. phase_id .. " UI error: " .. tostring(err))
            write_file(PHASE_FILE, "error:ui:" .. tostring(err))
            return
        end
        write_file(PHASE_FILE, phase_id)
        if next_fn then
            ExecuteInGameThreadAfterFrames(90, next_fn)
        end
    end
    ExecuteInGameThreadAfterFrames(5, poll_done)
end

local function run_lifecycle_and_reset(g1, g2)
    -- Exercise 5 open/switch/close visibility toggles and then reset Rust state for world change.
    local ok, err = pcall(function()
        for cycle = 1, 5 do
            S.root:SetVisibility(1) -- Collapsed
            update_selection_ui((cycle % 2 == 1) and g1 or g2)
            S.root:SetVisibility(0) -- Visible
        end
    end)
    log("lifecycle_cycles count=5 ok=" .. tostring(ok) .. (err and (" err=" .. tostring(err)) or ""))

    pcall(os.remove, RESET_DONE)
    write_file(RESET_FILE, "2\n")
    local waits = 0
    local function poll_reset()
        waits = waits + 1
        local done = read_file(RESET_DONE)
        if not done then
            if waits > 60 then
                log("world_reset FAILED: timed out")
                write_file(PHASE_FILE, "error:world_reset_timeout")
                return
            end
            ExecuteInGameThreadAfterFrames(5, poll_reset)
            return
        end
        local trimmed = done:gsub("[\r\n]+", "")
        log("world_reset done: " .. trimmed)
        write_file(PHASE_FILE, "done")
    end
    ExecuteInGameThreadAfterFrames(5, poll_reset)
end

local function bootstrap()
    S.tries = S.tries + 1
    if S.tries > 40 then
        log("FAILED: timed out waiting for player controller / DT_MineralMaterial")
        write_file(PHASE_FILE, "error:timeout")
        return
    end
    local pc_ok, pc = pcall(function() return require("UEHelpers").GetPlayerController() end)
    if not (pc_ok and valid(pc)) then
        ExecuteInGameThreadAfterFrames(15, bootstrap)
        return
    end
    local rows, rerr, err_count = read_minerals()
    if not rows or #rows == 0 then
        log("waiting for DT_MineralMaterial (" .. tostring(rerr) .. ")")
        ExecuteInGameThreadAfterFrames(15, bootstrap)
        return
    end

    S.pc = pc
    S.krl = StaticFindObject("/Script/Engine.Default__KismetRenderingLibrary")

    -- Push raw rows into Rust via CppMod so Rust performs family sanitization & owns CatalogRecord.
    local lines = {}
    for _, r in ipairs(rows) do
        local price_int = math.floor(r.price + 0.5)
        lines[#lines + 1] = string.format("%s\t%s\t%s\t%d\t%d\t%d\t%d\t%d\t%d",
            r.id, r.name, r.raw_family, r.rank, r.hidden and 1 or 0, price_int,
            r.rgb[1], r.rgb[2], r.rgb[3])
    end
    pcall(os.remove, INGEST_DONE)
    pcall(os.remove, RUST_JSON)
    write_file(INGEST_FILE, table.concat(lines, "\n") .. "\n")
    log(string.format("catalog_ingest submitted rows=%d row_errors=%d", #rows, err_count or 0))

    local waits = 0
    local function poll_ingest()
        waits = waits + 1
        local done = read_file(INGEST_DONE)
        if not done then
            if waits > 80 then
                log("FAILED: timed out waiting for catalog_done.txt")
                write_file(PHASE_FILE, "error:ingest_timeout")
                return
            end
            ExecuteInGameThreadAfterFrames(5, poll_ingest)
            return
        end
        local json_str = read_file(RUST_JSON) or ""
        local by_id, raw_ptr_hits = parse_rust_catalog(json_str)
        local merged_count = 0
        for _, r in ipairs(rows) do
            local rr = by_id[r.id]
            if rr then
                r.name = rr.name
                r.family = rr.family
                r.rgb = rr.rgb
                r.rank = rr.rank
                r.hidden = rr.hidden
                merged_count = merged_count + 1
            end
        end
        log(string.format("catalog_ingest rust_ack=%s merged=%d/%d raw_ptr_hits=%d",
            done:gsub("[\r\n]+", ""), merged_count, #rows, raw_ptr_hits))

        S.rows = rows
        S.visible = {}
        for _, r in ipairs(rows) do
            if not r.hidden then S.visible[#S.visible + 1] = r end
        end
        if #S.visible == 0 then S.visible = rows end

        local g1, g2 = pick_two_distinct_gems(rows)
        S.visible[1] = g1
        if g2 and g2.id ~= g1.id and #S.visible >= 2 then
            local found = false
            for i = 1, math.min(#S.visible, 10) do
                if S.visible[i].id == g2.id then found = true break end
            end
            if not found then S.visible[2] = g2 end
        end

        log(string.format("DT_MineralMaterial loaded: total=%d row_errors=%d rust_merged=%d raw_ptr_hits=%d gem1=%s fam1=%s rgb=(%d,%d,%d) gem2=%s fam2=%s rgb=(%d,%d,%d)",
            #rows, err_count or 0, merged_count, raw_ptr_hits,
            g1.id, g1.family, g1.rgb[1], g1.rgb[2], g1.rgb[3],
            g2.id, g2.family, g2.rgb[1], g2.rgb[2], g2.rgb[3]))

        local ok, berr = pcall(build_ui)
        if not ok then
            log("build_ui FAILED: " .. tostring(berr))
            write_file(PHASE_FILE, "error:build_ui:" .. tostring(berr))
            return
        end

        request_and_show("1", g1, function()
            request_and_show("2", g2, function()
                run_lifecycle_and_reset(g1, g2)
            end)
        end)
    end
    ExecuteInGameThreadAfterFrames(5, poll_ingest)
end

log("Direction A live catalogue loaded — scheduling game-thread bootstrap")
ExecuteInGameThreadAfterFrames(30, bootstrap)
