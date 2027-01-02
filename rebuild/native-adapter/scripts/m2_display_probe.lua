-- M2 visible in-game presentation probe (game thread via UE4SS ExecuteInGameThreadAfterFrames).
-- Displays the real Rust-generated PNGs exported by AleRebuild.dll as genuine UTexture2D
-- brushes inside a mod-owned UMG UserWidget + Image, writing phase markers so CI captures
-- live WARP screenshots and measures actual displayed pixels.

local OUT_DIR = "C:\\UnrealCI\\Artifacts\\rebuild-smoke"
local PHASES = {
    { id = "1", name = "pg2_pattern",  path = OUT_DIR .. "\\pg2_pattern.png" },
    { id = "2", name = "pg3_amethyst", path = OUT_DIR .. "\\pg3_amethyst.png" },
    { id = "3", name = "pg3_emerald",  path = OUT_DIR .. "\\pg3_emerald.png" },
}

local function log(msg)
    print("[AleRebuildUI]: " .. tostring(msg) .. "\n")
end

local function write_file(path, text)
    local f = io.open(path, "w")
    if not f then
        log("failed to write " .. path)
        return false
    end
    f:write(text)
    f:close()
    return true
end

local function file_exists(path)
    local f = io.open(path, "rb")
    if f then
        f:close()
        return true
    end
    return false
end

local function find(name)
    return StaticFindObject(name)
end

local function safe_str(v)
    if v == nil then return "nil" end
    local ok, s = pcall(function() return v:GetFullName() end)
    if ok and type(s) == "string" then return s end
    return tostring(v)
end

local state = {
    tries = 0,
    root = nil,
    img = nil,
    pc = nil,
    krl = nil,
    phase = 0,
}

local function run_phase(idx)
    if idx > #PHASES then
        log("all phases completed")
        write_file(OUT_DIR .. "\\phase.txt", "done")
        return
    end
    local p = PHASES[idx]
    log("phase " .. p.id .. " start: " .. p.name .. " path=" .. p.path)
    local ok, err = pcall(function()
        local tex = state.krl:ImportFileAsTexture2D(state.pc, p.path)
        assert(tex ~= nil and tex:IsValid(), "ImportFileAsTexture2D returned invalid texture for " .. p.name)
        log("phase " .. p.id .. " imported tex=" .. safe_str(tex))
        local brush_ok = pcall(function() state.img:SetBrushFromTexture(tex, false) end)
        if not brush_ok then
            state.img:SetBrushFromTexture(tex)
        end
        local ro_ok, ro = pcall(function() return state.img.Brush.ResourceObject end)
        log("phase " .. p.id .. " brush_readback_ok=" .. tostring(ro_ok) .. " resource=" .. safe_str(ro))
        state.img:SetVisibility(0)
        state.root:SetVisibility(0)
    end)
    if not ok then
        log("phase " .. p.id .. " FAILED: " .. tostring(err))
        write_file(OUT_DIR .. "\\phase.txt", "error:" .. p.id .. ":" .. tostring(err))
        return
    end
    log("phase " .. p.id .. " LIVE")
    write_file(OUT_DIR .. "\\phase.txt", p.id)

    -- Hold each phase ~6 seconds at 15 fps cap (~90 frames) so CI captures a clean frame.
    ExecuteInGameThreadAfterFrames(90, function()
        run_phase(idx + 1)
    end)
end

local function init_widget()
    state.tries = state.tries + 1
    if state.tries > 40 then
        log("FAILED: timed out waiting for player controller and M2 PNGs")
        write_file(OUT_DIR .. "\\phase.txt", "error:timeout")
        return
    end

    local ready = true
    for _, p in ipairs(PHASES) do
        if not file_exists(p.path) then ready = false end
    end

    local pc_ok, pc = pcall(function() return require("UEHelpers").GetPlayerController() end)
    local valid_pc = pc_ok and pc ~= nil and pcall(function() return pc:IsValid() end) and pc:IsValid()
    if not ready or not valid_pc then
        ExecuteInGameThreadAfterFrames(15, init_widget)
        return
    end

    local ok, err = pcall(function()
        state.pc = pc
        state.krl = find("/Script/Engine.Default__KismetRenderingLibrary")
        assert(state.krl ~= nil and state.krl:IsValid(), "Default__KismetRenderingLibrary unavailable")

        local lib = find("/Script/UMG.Default__WidgetBlueprintLibrary")
        assert(lib ~= nil and lib:IsValid(), "Default__WidgetBlueprintLibrary unavailable")

        local uw_class = find("/Script/UMG.UserWidget")
        local tree_class = find("/Script/UMG.WidgetTree")
        local canvas_class = find("/Script/UMG.CanvasPanel")
        local image_class = find("/Script/UMG.Image")

        local root = lib:Create(pc, uw_class, pc)
        assert(root ~= nil and root:IsValid(), "Cannot create UserWidget")
        local tree = StaticConstructObject(tree_class, root)
        assert(tree ~= nil and tree:IsValid(), "Cannot create WidgetTree")
        root.WidgetTree = tree

        local canvas = StaticConstructObject(canvas_class, tree)
        assert(canvas ~= nil and canvas:IsValid(), "Cannot create CanvasPanel")
        tree.RootWidget = canvas

        local img = StaticConstructObject(image_class, tree)
        assert(img ~= nil and img:IsValid(), "Cannot create Image widget")
        local slot = canvas:AddChildToCanvas(img)
        assert(slot ~= nil and slot:IsValid(), "Cannot add Image to CanvasPanel")
        slot:SetAnchors({ Minimum = { X = 0.25, Y = 0.15 }, Maximum = { X = 0.75, Y = 0.85 } })
        slot:SetOffsets({ Left = 0, Top = 0, Right = 0, Bottom = 0 })

        root:AddToViewport(1000)
        state.root = root
        state.img = img
        log("widget created and added to viewport (z=1000, anchors=0.25,0.15..0.75,0.85)")
    end)

    if not ok then
        log("init_widget FAILED: " .. tostring(err))
        write_file(OUT_DIR .. "\\phase.txt", "error:init:" .. tostring(err))
        return
    end

    run_phase(1)
end

log("loaded — scheduling game-thread M2 display probe")
ExecuteInGameThreadAfterFrames(30, init_widget)
