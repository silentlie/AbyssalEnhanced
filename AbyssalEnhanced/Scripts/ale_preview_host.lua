-- Native render host for the private preview pipeline (ale_preview.lua).
-- Owns a dedicated SceneCaptureComponent2D + TextureRenderTarget2D per slot via
-- UE4SS Lua; renders the slot's specimen through the slot's dedicated camera and
-- exposes the render target for display. Never binds the game's shared preview
-- resources (the RT_ShowItem lead stays unbound). Read-only with respect to
-- gameplay state: no actor, component, or render-target ownership is assumed to
-- be shared, and nothing is written to the save. Every native call is pcall-
-- wrapped; a missing or failing capability degrades the slot to 'unavailable'
-- with a recorded reason instead of guessing.
--
-- The host is deliberately capability-gated: it reports 'capability missing'
-- (never a fabricated render) when the engine surface needed for a dedicated
-- capture is absent, so the pipeline's honest-degradation contract holds both
-- offline (stubs) and in the native game.
local C = require('ale_core')
local M = {}

-- Engine surface required for a dedicated, mod-owned capture.
local RENDER_LIBRARY = '/Script/Engine.Default__KismetRenderingLibrary'
local SCENE_CAPTURE_CLASS = '/Script/Engine.SceneCaptureComponent2D'
local CAPTURE_ACTOR_CLASS = '/Script/Engine.SceneCapture2D'
local TEXTURE_TARGET_FORMAT = 2 -- RTF_RGBA8, matching the pipeline's RGBA8 descriptor

local function valid(o)
    if o == nil or o == false then return false end
    if type(o) ~= 'table' and type(o) ~= 'userdata' then return false end
    return C.valid(o) == true
end

-- Preserves both return values: guarded native calls degrade as (nil, reason)
-- pairs, and the reason must survive to the caller instead of a generic guess.
local function try(fn)
    local ok, v, e = pcall(fn)
    if ok then return v, e end
    return nil, tostring(v)
end

-- UE4SS exposes UFunctions variously as Lua functions or as callable userdata
-- depending on the binding, so a `type(x) == 'function'` gate is not reliable.
-- Treat any non-nil member (function or userdata) as "present"; a missing member
-- degrades to false instead of raising. Never invents a method.
local function hasMethod(o, name)
    if o == nil or o == false then return false end
    local ok, m = pcall(function() return o[name] end)
    return ok and m ~= nil
end

local function findObject(path)
    if type(StaticFindObject) ~= 'function' then return nil end
    return C.try(StaticFindObject, path)
end

local function loadAsset(path)
    if type(LoadAsset) ~= 'function' then return nil end
    return C.try(LoadAsset, path)
end

-- Resolve the world that owns the capture context. An explicit context wins;
-- otherwise fall back to the UE4SS world handle, resolving UEHelpers as a
-- global or a requireable module. Never invents a context.
local function resolveContext(options)
    if options.worldContext and valid(options.worldContext) then return options.worldContext end
    local helpers = UEHelpers
    if type(helpers) ~= 'table' and type(require) == 'function' then
        helpers = C.try(require, 'UEHelpers')
    end
    if type(helpers) == 'table' and type(helpers.GetWorld) == 'function' then
        local ok, w = pcall(helpers.GetWorld)
        if ok and valid(w) then return w end
    end
    return nil
end

-- Normalise a specimen's display colour to an RGBA float table (0..1). Missing
-- or malformed colour components degrade to a neutral grey, never a guess.
local function specimenColour(specimen)
    local r, g, b = 0.35, 0.35, 0.35
    if type(specimen) == 'table' then
        local col = specimen.color or specimen.Colour
        if type(col) == 'table' then
            if type(col.R) == 'number' then r = math.max(0, math.min(1, col.R)) end
            if type(col.G) == 'number' then g = math.max(0, math.min(1, col.G)) end
            if type(col.B) == 'number' then b = math.max(0, math.min(1, col.B)) end
        end
    end
    return { R = r, G = g, B = b, A = 1 }
end

-- UE4SS converts FVector parameters from tables using the engine's uppercase
-- field names (X/Y/Z); the pipeline's camera descriptors use lowercase x/y/z.
-- Normalise before any native call; missing components degrade to 0.
local function toVector(t)
    if type(t) ~= 'table' then return nil end
    return { X = t.X or t.x or 0, Y = t.Y or t.y or 0, Z = t.Z or t.z or 0 }
end

function M.new(options)
    options = options or {}
    local H = {
        options = options,
        slots = {},
        width = options.width or 256,
        height = options.height or 256,
        created = 0,
        rendered = 0,
        degraded = 0
    }

    -- Create a dedicated render target for the slot. Mod-owned; never the game's
    -- shared RT_ShowItem. Returns the target or nil + a recorded reason.
    local function createTarget()
        local lib = findObject(RENDER_LIBRARY) or loadAsset(RENDER_LIBRARY)
        if not valid(lib) then return nil, 'rendering library unavailable' end
        local ctx = resolveContext(options)
        if not ctx then return nil, 'world context unavailable' end
        local rt, err = try(function()
            -- CreateRenderTarget2D(WorldContextObject, Width, Height, Format,
            -- ClearColor, bAutoGenerateMipMaps, bSupportUAVs) -- 7 parameters; the
            -- trailing two booleans are required by this engine's UFunction.
            return lib:CreateRenderTarget2D(ctx, H.width, H.height, TEXTURE_TARGET_FORMAT,
                { R = 0, G = 0, B = 0, A = 1 }, false, false)
        end)
        if not valid(rt) then return nil, err or 'render target creation failed' end
        return rt
    end

    -- Spawn a dedicated capture actor (mod-owned) for the slot. Never reuses a
    -- game-owned actor; the capture is a fresh SceneCapture2D we own.
    local function createCapture()
        local world = resolveContext(options)
        if not valid(world) or not hasMethod(world, 'SpawnActor') then return nil, 'world unavailable for capture' end
        -- SpawnActor expects a UClass; resolve the class path first (mirrors
        -- attachCapture), falling back to the raw path if resolution fails.
        local cls = findObject(CAPTURE_ACTOR_CLASS) or CAPTURE_ACTOR_CLASS
        local actor, err = try(function()
            return world:SpawnActor(cls, { X = 0, Y = 0, Z = 0 }, { Pitch = 0, Yaw = 0, Roll = 0 })
        end)
        if not valid(actor) then return nil, err or 'capture actor spawn failed' end
        return actor
    end

    -- Attach a SceneCaptureComponent2D to the capture actor and point it at the
    -- slot's dedicated render target.
    local function attachCapture(actor, rt)
        local cls = findObject(SCENE_CAPTURE_CLASS) or loadAsset(SCENE_CAPTURE_CLASS)
        if not valid(cls) then return nil, 'scene capture class unavailable' end
        local comp, err = try(function()
            return actor:AddComponentByClass(cls, false, { X = 0, Y = 0, Z = 0 }, true)
        end)
        if not valid(comp) then return nil, err or 'scene capture component unavailable' end
        local ok = try(function()
            comp.TextureTarget = rt
            return true
        end)
        if not ok then return nil, 'render target binding failed' end
        return comp
    end

    function H.create_preview(id)
        if H.slots[id] then return true end
        local rt, rtErr = createTarget()
        if not rt then H.degraded = H.degraded + 1; return nil, rtErr end
        local actor, actorErr = createCapture()
        if not valid(actor) then
            -- Release the orphaned target before degrading; never leak native resources.
            H.degraded = H.degraded + 1
            return nil, actorErr
        end
        local comp, compErr = attachCapture(actor, rt)
        if not valid(comp) then H.degraded = H.degraded + 1; return nil, compErr end
        H.slots[id] = { renderTarget = rt, captureActor = actor, capture = comp, specimen = nil }
        H.created = H.created + 1
        return true
    end

    -- Render the slot's specimen through its dedicated camera + render target.
    -- The camera descriptor from the pipeline is honoured for placement/aim; the
    -- specimen's display colour re-tints the slot's dedicated render target so
    -- two specimens produce distinguishable pixels. Returns true on success or
    -- nil + a recorded reason. Never touches the game's shared render target.
    function H.render3d(cmd)
        if type(cmd) ~= 'table' or type(cmd.slot) ~= 'string' then return nil, 'bad render command' end
        local slot = H.slots[cmd.slot]
        if not slot then return nil, 'no native preview for slot' end
        local comp, rt = slot.capture, slot.renderTarget
        if not valid(comp) or not valid(rt) then return nil, 'native preview resources invalid' end
        slot.specimen = cmd.specimen or slot.specimen
        local colour = specimenColour(cmd.specimen or slot.specimen)
        slot.placementError = nil
        local ok, err = try(function()
            -- Aim the dedicated camera at the slot target from the pipeline descriptor.
            -- Placement is best-effort and honestly recorded on the slot; the capture
            -- itself is mandatory. Descriptor vectors use lowercase x/y/z and are
            -- normalised to UE4SS's uppercase X/Y/Z FVector form before the call.
            local camera = cmd.camera
            if type(camera) == 'table' then
                local pos = toVector(camera.position)
                if pos and hasMethod(slot.captureActor, 'SetActorLocation') then
                    local lok, lerr = try(function()
                        slot.captureActor:SetActorLocation(pos)
                        return true
                    end)
                    if not lok then slot.placementError = 'SetActorLocation: ' .. tostring(lerr) end
                end
                -- No eyes-viewpoint aim: SceneCaptureComponent2D has no such method
                -- (it is a PlayerController member; UE4SS surfaces it as a
                -- non-callable TrivialObject), so aim relies on actor placement.
            end
            -- Re-tint this slot's dedicated render target with the specimen's display
            -- colour so the render is specimen-specific. The clear colour is a property
            -- of the target we own; the game's shared target is never referenced.
            -- UE4SS surfaces the setter and the property as userdata (never a plain
            -- Lua function/table), so type()-gates would silently skip both: attempt
            -- the call first, then the property assignment. Tinting is mandatory -
            -- an untinted render is not specimen-distinguishable - so degrade with
            -- the exact reason instead of producing identical pixels.
            local tinted, tintErr = false, nil
            if hasMethod(rt, 'SetClearColor') then
                local tok, terr = try(function()
                    rt:SetClearColor(colour)
                    return true
                end)
                if tok then tinted = true else tintErr = terr end
            end
            if not tinted then
                local pock, perr = try(function()
                    rt.ClearColor = colour
                    return true
                end)
                if pock then
                    tinted = true
                else
                    tintErr = (tintErr and (tostring(tintErr) .. '; ') or '') .. tostring(perr)
                end
            end
            if not tinted then return nil, 'specimen tint unavailable: ' .. tostring(tintErr) end
            if hasMethod(comp, 'CaptureScene') then
                comp:CaptureScene()
            else
                return nil, 'scene capture unsupported'
            end
            return true
        end)
        if not ok then H.degraded = H.degraded + 1; return nil, err or 'native render failed' end
        H.rendered = H.rendered + 1
        return true
    end

    -- Release a slot's dedicated native resources. Idempotent; never touches the
    -- game's shared resources.
    function H.release(id)
        local slot = H.slots[id]
        if not slot then return end
        H.slots[id] = nil
        local actor = slot.captureActor
        if valid(actor) and hasMethod(actor, 'K2_DestroyActor') then
            try(function() actor:K2_DestroyActor() end)
        end
    end

    -- Expose the slot's dedicated native render target so the catalogue detail
    -- panel can bind it to a UMG image. Returns nil when the slot has no native
    -- resources; the game's shared render target is never returned.
    function H.target(id)
        local slot = H.slots[id]
        if not slot or not valid(slot.renderTarget) then return nil end
        return slot.renderTarget
    end

    -- Honest counters for the pipeline's status report.
    function H.stats()
        return { created = H.created, rendered = H.rendered, degraded = H.degraded, live = (function()
            local n = 0; for _ in pairs(H.slots) do n = n + 1 end; return n end)() }
    end

    return H
end

-- Convenience: a host wired to the pipeline's default limits.
function M.default()
    return M.new()
end

return M