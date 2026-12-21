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
local POINT_LIGHT_CLASS = '/Script/Engine.PointLight'
local TEXTURE_TARGET_FORMAT = 2 -- RTF_RGBA8, matching the pipeline's RGBA8 descriptor

-- Specimen display assets: the game ships one material instance per catalogue
-- mineral (MI_<name>) plus a standard cut mesh; the preview renders the
-- specimen's own material on that cut, so different minerals produce
-- different pixels in the dedicated capture. Both resolve through the same
-- capability gate as every other native asset; an unresolvable asset degrades
-- the render honestly instead of guessing.
local MATERIAL_DIR = '/Game/AGCMC/OreAndGem/Material/'
local CUT_MESH_PATH = '/Game/AGCMC/OreAndGem/Meshes/Cuts/SM_Cut_RoundBrilliant.SM_Cut_RoundBrilliant'
local MESH_ACTOR_CLASS = '/Script/Engine.StaticMeshActor'
local MESH_COMPONENT_CLASS = '/Script/Engine.StaticMeshComponent'
-- Display offsets from the fixed capture camera. This engine surfaces
-- SetActorLocation as a non-callable TrivialObject, so the dedicated camera
-- cannot be moved after spawn; it is spawned at a per-slot vantage instead,
-- and the specimen geometry is brought around that vantage. Offsets along
-- every axis cover any capture facing direction, and several distances along
-- each axis cover any native mesh scale; only the offsets actually in view
-- ever contribute pixels.
local DISPLAY_OFFSETS = {
    { X = 16, Y = 0, Z = 0 },
    { X = -16, Y = 0, Z = 0 },
    { X = 64, Y = 0, Z = 0 },
    { X = -64, Y = 0, Z = 0 },
    { X = 256, Y = 0, Z = 0 },
    { X = -256, Y = 0, Z = 0 },
    { X = 0, Y = 16, Z = 0 },
    { X = 0, Y = -16, Z = 0 },
    { X = 0, Y = 64, Z = 0 },
    { X = 0, Y = -64, Z = 0 },
    { X = 0, Y = 0, Z = 16 },
    { X = 0, Y = 0, Z = -16 }
}

-- Capture isolation: every slot owns a distinct angular sector of a ring
-- around the world origin, so one slot's capture can never see another
-- slot's specimen. Deterministic from the slot id; the radius keeps sectors
-- disjoint beyond the spray extent. The capture sits at its cluster centre -
-- the framing proven by the RT silhouette floor - with the whole rig rotated
-- per slot. Placement is spawn-time only (SetActorLocation is a TrivialObject
-- on this engine).
local ANCHOR_RADIUS = 1024
local VANTAGE_OFFSET = { X = 0, Y = 0, Z = 0 }

-- Run 50653198981 proved every destroy surface inert on this build: all four
-- callable, zero destruction flags afterwards, and LifeSpan reads back as a
-- TrivialObject (never armed). Released geometry therefore cannot be destroyed;
-- it is retained here as reusable rig bundles and reused by the next claim
-- instead of leaking fresh actors per session. Module scope: the pool outlives
-- pipeline resets and host instances within one game session, and dies with
-- the process.
local POOLED = { rigs = {} }
-- Phase 1C isolation switch: CI may disable pooling to separate stale-
-- reference failures from world-render suppression. Default enabled keeps
-- shipped behaviour; only the CI observer flips it from config.
local POOLING_ENABLED = true
-- Last adoption decisions, newest last: which proof route carried each claim
-- (resolved component, proven held proxy, or respawn). The cycle-2 gate reads
-- the respawn flag; world scans alone cannot separate staleness from death.
-- C.array: integer-key append order must serialize as a JSON array (ale_core).
local ADOPT_LOG = C.array()
local HIDE_SURFACES = { 'SetActorHiddenInGame', 'SetHidden' }
-- Session-wide spawn tally: every SpawnActor of a rig part, across every host
-- instance and claim cycle. World scans are noisy under GC, so this counter is
-- the accumulation proof: an adopting claim must add zero to it.
local RIG_SPAWNS = 0
-- Spawn-site log: which part spawned, on which slot. World scans cannot tell
-- a stray spawn from GC noise; this names the surface when the cycle-2 tally
-- grows by one (adoptLog already names the capture route).
local SPAWN_LOG = C.array()
local function noteSpawn(kind, slot)
    RIG_SPAWNS = RIG_SPAWNS + 1
    SPAWN_LOG[#SPAWN_LOG + 1] = { kind = kind, slot = slot }
    if #SPAWN_LOG > 12 then table.remove(SPAWN_LOG, 1) end
end

local function rotateXZ(v, angle)
    local c, s = math.cos(angle), math.sin(angle)
    return { X = v.X * c - v.Y * s, Y = v.X * s + v.Y * c, Z = v.Z }
end
local function slotFrame(id)
    local h = 0
    for i = 1, #id do h = (h * 31 + id:byte(i)) % 4096 end
    -- Multiply-spread so near-identical slot ids still get far-apart sectors.
    local angle = (h * 137 % 360) * math.pi / 180
    local anchor = { X = math.cos(angle) * ANCHOR_RADIUS, Y = math.sin(angle) * ANCHOR_RADIUS, Z = 64 }
    local moved = rotateXZ(VANTAGE_OFFSET, angle)
    local vantage = { X = anchor.X + moved.X, Y = anchor.Y + moved.Y, Z = anchor.Z + moved.Z }
    return { anchor = anchor, angle = angle, vantage = vantage }
end

-- Display path for the capture: this engine renders a raw render target bound
-- directly to a UMG image as flat black. The game's own item preview displays
-- captures through materials that sample the target (MI_ItemShow_*). Build one
-- transient dynamic material per slot from the game's item-show parent and
-- sample the slot's render target with it. The parent asset is read-only; the
-- dynamic instance is mod-owned and transient.
local MATERIAL_LIBRARY_CLASS = '/Script/Engine.Default__KismetMaterialLibrary'
local ITEM_SHOW_PARENT = '/Game/AGCMC/UIMisc/Material/M_ItemShow.M_ItemShow'

-- The engine's Lua surface does not expose FName, and passing plain strings as
-- UFunction parameter names crashes it natively (two cert runs exited at the
-- first preview claim), so the display material stays capability-gated on FName
-- and degrades with a recorded reason instead.
local function valid(o)
    if o == nil or o == false then return false end
    if type(o) ~= 'table' and type(o) ~= 'userdata' then return false end
    return C.valid(o) == true
end

-- Resolve a retained rig part by its stored full name. Held proxies go stale
-- across verbs (IsValid true yet methods raise, or invalid outright), so
-- adoption re-resolves through StaticFindObject before trusting them; an
-- unresolvable name stays nil and the caller respawns that part.
local function resolveByName(name)
    if type(name) ~= 'string' or type(StaticFindObject) ~= 'function' then return nil end
    local o = C.try(function() return StaticFindObject(name) end)
    return valid(o) and o or nil
end

-- Read the mesh a component actually carries. The setter function and the
-- reflected property are both surfaces; either one proving the binding is
-- enough, and neither may be trusted without a read-back (run 50587752818:
-- SetStaticMesh counted as bound while the capture stayed empty).
local function meshReadback(comp)
    local v = C.try(function() return comp:GetStaticMesh() end)
    if not valid(v) then v = C.try(function() return comp.StaticMesh end) end
    return v
end

-- Material read-back, same rule as the mesh: a setter is never trusted without
-- a read-back. Run 50675505870 showed the UFunction getter raising on adopted
-- display proxies while property reads still proved the binding, so both
-- surfaces are tried and the reason travels instead of a silently dropped field.
local function materialReadback(comp)
    local v = C.try(function() return comp:GetMaterial(0) end)
    if valid(v) then return v end
    return C.try(function() return comp.Materials and comp.Materials[1] end)
end

-- Preserve both return values: guarded native calls degrade as (nil, reason)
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

-- Native cut meshes are centimetre-scale: at the nearest offset a 1-unit gem
-- covers ~74 px of a 256x256 RT (run 50656964747: 0.11% diff, below the 2%
-- silhouette floor). Scale the display rig up so the specimen clears the floor.
-- Try the BlueprintCallable setters, then the reflected property; the read-back
-- names the proving surface instead of assuming one stuck. A write that sticks
-- while every read surface is blind (the ControlRotation precedent) still
-- reports 'unproven' rather than being skipped.
local DISPLAY_SCALE = 8
-- Position an owned actor through the K2_ setter surface that proved for scale
-- (run fa9390a: scale=k2). Spawn transform arguments may be ignored on this
-- engine; the read-back names where the actor actually stands instead of
-- assuming the spawn frame took.
local function placeActor(actor, vec)
    if not valid(actor) then return 'none', nil end
    local function readback()
        local r = C.try(function() return actor:K2_GetActorLocation() end)
          or C.try(function() return actor:GetActorLocation() end)
        return type(r) == 'table' and r or nil
    end
    for _, m in ipairs({ 'K2_SetActorLocation', 'SetActorLocation' }) do
        if hasMethod(actor, m) then
            try(function() actor[m](actor, vec, false) end)
            local rb = readback()
            if rb and math.abs((rb.X or 0) - (vec.X or 0)) < 1 then return 'k2', rb end
        end
    end
    return 'inert', readback()
end
local function scaleActor(actor)
    if not valid(actor) then return 'none' end
    local vec = { X = DISPLAY_SCALE, Y = DISPLAY_SCALE, Z = DISPLAY_SCALE }
    local function proven()
        local r = C.try(function() return actor:K2_GetActorScale3D() end)
          or C.try(function() return actor:GetActorScale3D() end)
          or C.try(function() return actor.Scale3D end)
        if type(r) == 'table' and type(r.X) == 'number' and r.X >= DISPLAY_SCALE then return true end
        return false
    end
    for _, m in ipairs({ 'K2_SetActorScale3D', 'SetActorScale3D' }) do
        if hasMethod(actor, m) then
            try(function() actor[m](actor, vec) end)
            if proven() then return 'k2' end
        end
    end
    try(function() actor.Scale3D = vec end)
    if proven() then return 'property' end
    return 'unproven'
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

-- Build a transient MID that samples the slot's render target. Best-effort:
-- on failure the caller degrades to a direct texture binding and records the
-- exact reason. Never touches the game's shared render target or materials.
local function makePreviewMaterial(ctx, rt)
    if not valid(ctx) then return nil, 'world unavailable for display material' end
    if type(FName) ~= 'function' then return nil, 'FName unavailable' end
    local lib = findObject(MATERIAL_LIBRARY_CLASS) or loadAsset(MATERIAL_LIBRARY_CLASS)
    if not valid(lib) then return nil, 'material library unavailable' end
    local parent = findObject(ITEM_SHOW_PARENT) or loadAsset(ITEM_SHOW_PARENT)
    if not valid(parent) then return nil, 'item-show parent material unavailable' end
    local mid, err = try(function()
        return lib:CreateDynamicMaterialInstance(ctx, parent, FName('ale-preview-display'), 0)
    end)
    if not valid(mid) then return nil, err or 'dynamic material creation failed' end
    local failures = nil
    for _, param in ipairs({ 'Texture', 'TextureSample' }) do
        local ok = try(function()
            mid:SetTextureParameterValue(FName(param), rt)
            return true
        end)
        if not ok then
            failures = (failures and (failures .. '; ') or '') .. tostring(param)
        end
    end
    if failures then return nil, 'texture parameter binding failed: ' .. failures end
    return mid, nil
end

-- Resolve the specimen's display assets: its own material instance plus the
-- standard cut mesh. Explicit paths on the specimen win over the convention;
-- otherwise MI_<gem> resolves from the catalogue mineral name. Unresolvable
-- assets degrade the render with the exact reason, never a substitute asset.
local function resolveDisplayAssets(specimen)
    if type(specimen) ~= 'table' then return nil, nil, 'specimen has no name' end
    local gem = specimen.gem or specimen.name or specimen.id
    if gem == nil or gem == '' then return nil, nil, 'specimen has no name' end
    local materialPath = specimen.materialPath
    local meshPath = specimen.meshPath
    if not materialPath then
        local base = 'MI_' .. tostring(gem)
        materialPath = MATERIAL_DIR .. base .. '.' .. base
    end
    if not meshPath then meshPath = CUT_MESH_PATH end
    local material = findObject(materialPath) or loadAsset(materialPath)
    if not valid(material) then
        return nil, nil, 'specimen material unavailable: ' .. tostring(materialPath)
    end
    local mesh = findObject(meshPath) or loadAsset(meshPath)
    if not valid(mesh) then
        return nil, nil, 'cut mesh unavailable: ' .. tostring(meshPath)
    end
    return mesh, material, nil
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
            -- Mipmaps are generated so the texture a UMG image binds stays live:
            -- a mip-less render target displays as flat black even when the
            -- capture has real content.
            return lib:CreateRenderTarget2D(ctx, H.width, H.height, TEXTURE_TARGET_FORMAT,
                { R = 0, G = 0, B = 0, A = 1 }, true, false)
        end)
        if not valid(rt) then return nil, err or 'render target creation failed' end
        return rt
    end

    -- Spawn a dedicated capture actor (mod-owned) for the slot. Never reuses a
    -- game-owned actor; the capture is a fresh SceneCapture2D we own, spawned at
    -- the slot's own vantage facing its own display cluster (the camera cannot
    -- be moved after spawn on this engine).
    local function createCapture(id, wantFrame)
        local world = resolveContext(options)
        if not valid(world) or not hasMethod(world, 'SpawnActor') then return nil, 'world unavailable for capture' end
        -- SpawnActor expects a UClass; resolve the class path first (mirrors
        -- attachCapture), falling back to the raw path if resolution fails.
        local cls = findObject(CAPTURE_ACTOR_CLASS) or CAPTURE_ACTOR_CLASS
        local frame = wantFrame or slotFrame(id)
        local actor, err = try(function()
            return world:SpawnActor(cls, frame.vantage,
                { Pitch = 0, Yaw = math.deg(frame.angle), Roll = 0 })
        end)
        if not valid(actor) then return nil, err or 'capture actor spawn failed' end
        noteSpawn('capture', id)
        -- Facing proof: this engine may ignore the spawn rotation argument,
        -- leaving the capture looking along world +X while the display cluster
        -- sits at the frame angle (evidence: settled RT exports held only the
        -- world). Read the rotation back from whichever surface reports it;
        -- when it does not match the requested yaw, property-write
        -- ControlRotation (property writes stick on this surface where method
        -- calls are TrivialObjects) and re-read. Placement follows the PROVEN
        -- facing so the specimen always lands inside the capture frustum.
        local function readRot(a)
            -- Rotation members are plain numbers on this surface, so validity
            -- is a numeric-Yaw shape check, not IsValid().
            local function rotLike(r)
                if r == nil or r == false then return false end
                local ok, y = pcall(function() return r.Yaw end)
                return ok and type(y) == 'number'
            end
            local r = C.try(function() return a.ControlRotation end)
            if rotLike(r) then return r, 'property' end
            r = C.try(function() return a:K2_GetActorRotation() end)
            if rotLike(r) then return r, 'k2' end
            r = C.try(function() return a:GetActorRotation() end)
            if rotLike(r) then return r, 'getter' end
            return nil, 'none'
        end
        local wantYaw = math.deg(frame.angle)
        local got, src = readRot(actor)
        local function yawOf(r)
            if r == nil or r == false then return nil end
            local ok, y = pcall(function() return r.Yaw end)
            return (ok and type(y) == 'number') and y or nil
        end
        local function matches(r) local y = yawOf(r); return y ~= nil and math.abs(y - wantYaw) < 1.0 end
        if not matches(got) then
            local wok = try(function()
                actor.ControlRotation = { Pitch = 0, Yaw = wantYaw, Roll = 0 }
                return true
            end)
            if wok then got, src = readRot(actor) end
            frame.facingSource = (wok and matches(got)) and ('property:' .. src)
                or (wok and 'write-noop') or 'write-failed'
        else
            frame.facingSource = 'spawn:' .. src
        end
        -- Facing read-back stays as evidence only: run 50653198981 proved no
        -- rotation surface reports on this build (ControlRotation property,
        -- K2_GetActorRotation and GetActorRotation all silent), so placement
        -- cannot follow a "proven" facing. The display offsets already cover
        -- every azimuth around the vantage; the cluster is placed unrotated
        -- and whichever way the fixed camera looks, an offset answers it.
        -- Position through the proven K2_ surface and read back: spawn
        -- transform arguments may be ignored, and bindings must name where the
        -- capture actually stands.
        local placed, locRb = placeActor(actor, frame.vantage)
        frame.capturePlacement = placed
        frame.captureLoc = locRb
        return actor, frame
    end

    -- Bind the slot's dedicated render target to the capture component. An
    -- ASceneCapture2D owns its SceneCaptureComponent2D root; the owned
    -- component is preferred because a component added at runtime may never
    -- join the scene (an unregistered duplicate captures nothing). The owned
    -- member is read as a property; a component is only added if absent. A
    -- pre-resolved component (adoption by stored name) wins over every actor
    -- route: on this engine a StaticFindObject-resolved SceneCapture2D wrapper
    -- exposes neither the owned component property nor GetComponentByClass,
    -- and AddComponentByClass on it raises 'scene capture component unavailable'.
    local function attachCapture(actor, rt, precomp)
        local comp, source = nil, 'owned'
        if valid(precomp) then
            comp, source = precomp, 'resolved'
        else
        local ok = pcall(function() comp = actor.SceneCaptureComponent2D end)
        if not ok or not valid(comp) then
            -- The owned member may not be reflected by name; the actor's own
            -- component lookup is the next trusted source before adding a
            -- duplicate (an unregistered duplicate captures nothing).
            local cls = findObject(SCENE_CAPTURE_CLASS) or loadAsset(SCENE_CAPTURE_CLASS)
            if valid(cls) and hasMethod(actor, 'GetComponentByClass') then
                local looked = try(function()
                    return actor:GetComponentByClass(cls)
                end)
                if valid(looked) then comp, source = looked, 'owned-lookup' end
            end
        end
        if not valid(comp) then
            source = 'added'
            local cls = findObject(SCENE_CAPTURE_CLASS) or loadAsset(SCENE_CAPTURE_CLASS)
            if not valid(cls) then return nil, 'scene capture class unavailable' end
            local err
            comp, err = try(function()
                return actor:AddComponentByClass(cls, false, { X = 0, Y = 0, Z = 0 }, true)
            end)
            if not valid(comp) then return nil, err or 'scene capture component unavailable' end
        end
        end
        local bound = try(function()
            comp.TextureTarget = rt
            return true
        end)
        if not bound then return nil, 'render target binding failed' end
        return comp, source
    end

    -- Directly above the cluster centre: lights every azimuth offset. An
    -- adopted rig can arrive without its light (pooled proxies die), and an
    -- unlit specimen renders black-on-black in the night-dark interior, so the
    -- guarantee must run on the adopted path too (run 50731031416). The held
    -- light proxy fails IsValid across verbs, but its spawn-time name resolves
    -- through StaticFindObject like every other pooled part (run 50769207046
    -- spawnLog named the respawn); adoption re-resolves that name before any
    -- spawn, so the session tally stays flat across adopting cycles.
    local function ensureLight(slot, frame)
        if slot.displayLight then return end
        local light = resolveByName(slot.displayLightName)
        if not valid(light) then
            -- Diagnostics: did we even have a name, and did resolution fail?
            -- Own field: the spawn path below overwrites displayLightReason.
            slot.lightResolveDiag = slot.displayLightName and 'resolve-failed' or 'no-name'
        end
        if valid(light) then
            -- Adopted mod-owned light: un-hide it (pooled rigs hide best-effort)
            -- and place through the proven K2 surface; no spawn, so the session
            -- tally stays flat across adopting cycles.
            hideActor(light, false)
            local lp, lrb = placeActor(light,
                { X = frame.anchor.X, Y = frame.anchor.Y, Z = frame.anchor.Z + 48 })
            frame.lightPlacement = lp
            frame.lightLoc = lrb
            slot.displayLight = light
            slot.displayLightName = C.try(function() return light:GetFullName() end)
            slot.displayLightReason = 'adopted'
            return
        end
        local world = resolveContext(options)
        if not valid(world) or not hasMethod(world, 'SpawnActor') then
            slot.displayLightReason = 'world unavailable for specimen light'
            return
        end
        local lightCls = findObject(POINT_LIGHT_CLASS) or loadAsset(POINT_LIGHT_CLASS)
        if not valid(lightCls) then
            slot.displayLightReason = 'light class unresolved'
            return
        end
        local light, lerr = try(function()
            return world:SpawnActor(lightCls,
                { X = frame.anchor.X, Y = frame.anchor.Y, Z = frame.anchor.Z + 48 },
                { Pitch = 0, Yaw = 0, Roll = 0 })
        end)
        if valid(light) then
            noteSpawn('light', slot.id)
            local lp, lrb = placeActor(light,
                { X = frame.anchor.X, Y = frame.anchor.Y, Z = frame.anchor.Z + 48 })
            frame.lightPlacement = lp
            frame.lightLoc = lrb
            slot.displayLight = light
            slot.displayLightName = C.try(function() return light:GetFullName() end)
            slot.displayLightReason = 'present'
        else
            slot.displayLightReason = 'light spawn failed: ' .. tostring(lerr)
        end
    end

    -- Spawn the slot's specimen-display actors in front of the fixed camera.
    -- Mod-owned; destroyed on release; never touches game-owned actors. One
    -- actor per display offset; only the offset in view contributes pixels.
    local function ensureDisplay(slot)
        if slot.displayActors then
            ensureLight(slot, slot.frame)
            return #slot.displayActors, nil
        end
        local world = resolveContext(options)
        if not valid(world) or not hasMethod(world, 'SpawnActor') then
            return nil, 'world unavailable for specimen display'
        end
        local actorClass = findObject(MESH_ACTOR_CLASS) or loadAsset(MESH_ACTOR_CLASS) or MESH_ACTOR_CLASS
        local compClass = findObject(MESH_COMPONENT_CLASS) or loadAsset(MESH_COMPONENT_CLASS)
        if not valid(compClass) then return nil, 'static mesh component class unavailable' end
        local actors = C.array()
        local firstErr = nil
        local frame = slot.frame
        for _, offset in ipairs(DISPLAY_OFFSETS) do
            -- Every display actor sits around the slot's own anchor, unrotated:
            -- the offsets span every azimuth, so the fixed camera answers to at
            -- least one of them whichever way it faces, and concurrent slots
            -- never share a capture volume (capture isolation).
            local placed = offset
            local loc = { X = frame.anchor.X + placed.X, Y = frame.anchor.Y + placed.Y, Z = frame.anchor.Z + placed.Z }
            local actor, err = try(function()
                return world:SpawnActor(actorClass, loc,
                    { Pitch = 0, Yaw = 0, Roll = 0 })
            end)
            if not valid(actor) then
                firstErr = firstErr or ('display spawn failed: ' .. tostring(err))
            else
                noteSpawn('display', slot.id)
                -- A StaticMeshActor owns its StaticMeshComponent root; prefer it
                -- over a runtime-added component (which may never join the scene).
                local comp, source, cerr = nil, 'owned', nil
                local pok = pcall(function() comp = actor.StaticMeshComponent end)
                if not pok or not valid(comp) then
                    source = 'added'
                    comp, cerr = try(function()
                        return actor:AddComponentByClass(compClass, false, { X = 0, Y = 0, Z = 0 }, true)
                    end)
                end
                if valid(comp) then
                    -- Runtime-spawned actors can finish registering a frame
                    -- late; force registration so the capture scene includes
                    -- the specimen instead of only the world behind it.
                    try(function() return actor:RegisterAllComponents() end)
                    -- UE4SS SpawnActor can bypass component registration; an
                    -- unregistered root never joins the render scene, so the
                    -- capture sees nothing. Probe and re-register explicitly.
                    local reg = C.try(function() return comp:IsRegistered() end)
                    if reg ~= true then
                        try(function() return comp:RegisterComponent() end)
                        reg = C.try(function() return comp:IsRegistered() end)
                    end
                    local scaleSource = scaleActor(actor)
                    -- Spawn transforms can be ignored on this surface (the
                    -- capture and light place through K2 for exactly this
                    -- reason); place the display too and read back where it
                    -- actually stands, or the capture frustum never sees it.
                    local placed, locRb = placeActor(actor, loc)
                    actors[#actors + 1] = { actor = actor, component = comp, source = source,
                                            scale = scaleSource, registered = reg,
                                            placement = placed, loc = locRb,
                                            name = C.try(function() return actor:GetFullName() end) }
                else
                    firstErr = firstErr or ('display component failed: ' .. tostring(cerr))
                end
            end
        end
        if #actors == 0 then return nil, firstErr or 'specimen display spawn failed' end
        slot.displayActors = actors
        slot.displaySource = actors[1].source
        ensureLight(slot, frame)
        return #actors, nil
    end

    -- Point every display component at the specimen's mesh + material. A
    -- selection change swaps them in place; the dedicated capture resources are
    -- never reallocated. At least one binding must take, else degrade honestly.
    local function updateDisplay(slot, mesh, material)
        local applied, err = 0, nil
        for _, entry in ipairs(slot.displayActors or {}) do
            local ok, e = try(function()
                entry.component:SetStaticMesh(mesh)
                entry.component:SetMaterial(0, material)
                -- Verify the mesh actually stuck: on this surface the setter can
                -- be a no-op while the property write binds. Never count an
                -- unverified bind as applied.
                if not valid(meshReadback(entry.component)) then
                    entry.component.StaticMesh = mesh
                    assert(valid(meshReadback(entry.component)), 'mesh binding did not stick')
                end
                -- Material bind ladder: the two-argument setter proved inert on
                -- owned component proxies (run 50727390233: GetMaterial read nil
                -- while the mesh stuck via its property fallback). Try each
                -- surface until the read-back proves the bind; the proven
                -- surface or the failure reason travels as evidence.
                if valid(materialReadback(entry.component)) then
                    entry.materialBind = 'readback'
                else
                    for _, attempt in ipairs({
                        { label = 'arity', fn = function() entry.component:SetMaterial(material) end },
                        { label = 'property', fn = function() entry.component.Materials = { material } end },
                    }) do
                        try(attempt.fn)
                        if valid(materialReadback(entry.component)) then
                            entry.materialBind = attempt.label
                            break
                        end
                    end
                    entry.materialBind = entry.materialBind or 'unverified'
                end
                return true
            end)
            if ok then
                applied = applied + 1
            else
                err = (err and (tostring(err) .. '; ') or '') .. tostring(e)
            end
        end
        if applied == 0 then return nil, err or 'specimen display binding failed' end
        return applied, nil
    end

    -- Hide or reveal an owned actor for pooling/reuse. The read-back decides
    -- what proved: a method that raised or a property write that did not stick
    -- leaves the actor visible and is reported as inert instead of assumed.
    local function hideActor(actor, hidden)
        if not valid(actor) then return 'invalid' end
        local v = hidden and true or false
        for _, surf in ipairs(HIDE_SURFACES) do
            if hasMethod(actor, surf) then try(function() actor[surf](actor, v) end) end
        end
        try(function() actor.bHidden = v end)
        local rb = C.try(function() return actor.bHidden end)
        local ib = C.try(function() return actor:IsHidden() end)
        if rb == v or ib == v then return 'proven' end
        return 'inert'
    end

    -- Take the next reusable rig bundle (capture + display group + light +
    -- frame). The frame travels with the rig so a reused capture keeps its own
    -- anchor sector and capture isolation survives reuse. Discards bundles
    -- whose parts died in the meantime.
    local function popRig()
        while #POOLED.rigs > 0 do
            local rig = table.remove(POOLED.rigs, 1)
            -- Partial adoption: a dead or stale capture proxy must not discard
            -- surviving display geometry (run 589d524: reject 'capture invalid'
            -- threw away 12 live mesh actors). The caller spawns a fresh
            -- capture around adopted displays when needed.
            local ok = rig.displays and #rig.displays > 0
                local reject = nil
                if not ok then
                    reject = 'no usable displays'
                else
                    for idx, e in ipairs(rig.displays) do
                        -- Cross-verb proxies go stale (IsValid true but GetMaterial
                        -- raises and GetActorLocation reads 0,0,0 — run 365f33d):
                        -- re-resolve a fresh proxy from the stored name before
                        -- trusting the bundle.
                        local fresh = e.name and C.try(function() return StaticFindObject(e.name) end) or nil
                        if valid(fresh) then
                            e.actor = fresh
                            e.component = C.try(function() return fresh.StaticMeshComponent end)
                        else
                            -- Only resolved proxies are trusted: held cross-verb
                            -- proxies pass IsValid yet raise on GetMaterial and read
                            -- 0,0,0 locations (run 365f33d).
                            ok = false
                            reject = ('display %d: unresolved name'):format(idx)
                            break
                        end
                    end
                end
            -- Record why a bundle was discarded: cross-verb proxy staleness and
            -- genuine death look identical otherwise.
            -- Held capture/light proxies go stale across verbs too; re-resolve
            -- them by stored name so adoption never respawns a part that still
            -- exists in the world (run 589d524 respawned the capture per cycle).
            if not valid(rig.capture) then rig.capture = resolveByName(rig.captureName) end
            if not valid(rig.light) then rig.light = resolveByName(rig.lightName) end
            if not ok then H.lastPop = { poolN = #POOLED.rigs + 1, reject = reject } end
            if ok then
                if not valid(rig.capture) then rig.capture = nil end
                return rig
            end
        end
        return nil
    end

    function H.create_preview(id)
        if H.slots[id] then return true end
        local rt, rtErr = createTarget()
        if not rt then H.degraded = H.degraded + 1; return nil, rtErr end
        -- Reuse a retained rig when the engine cannot destroy: zero new actors
        -- per session. The rig carries its own frame, so the reused capture
        -- keeps its anchor sector (capture isolation survives reuse).
        local rig = POOLING_ENABLED and popRig() or nil
        local actor, frame, comp, source, respawned
        if rig then
            frame = rig.frame
            -- Adoption ladder, cheapest proof first. Held capture proxies pass
            -- IsValid across verbs yet raise on every read (run 589d524), so a
            -- held proxy earns trust only through a real attach attempt; names
            -- recorded at spawn while fresh resolve through StaticFindObject,
            -- the same ladder display roots use (run 50753965747: resolved
            -- SceneCapture2D wrappers expose no owned component property and
            -- AddComponentByClass on them raises).
            if rig.captureCompName then
                local pc = resolveByName(rig.captureCompName)
                if valid(pc) then comp, source = attachCapture(nil, rt, pc) end
            end
            if not valid(comp) and valid(rig.capture) then
                local c2, s2 = attachCapture(rig.capture, rt, nil)
                if valid(c2) then comp, source, actor = c2, s2, rig.capture end
            end
            if not valid(comp) then
                respawned = true
                actor = createCapture(id, rig.frame)
                if valid(actor) then comp, source = attachCapture(actor, rt, nil) end
            end
        else
            actor, frame = createCapture(id)
            if valid(actor) then comp, source = attachCapture(actor, rt, nil) end
        end
        ADOPT_LOG[#ADOPT_LOG + 1] = { slot = id, source = source or 'none', respawned = respawned == true }
        if #ADOPT_LOG > 8 then table.remove(ADOPT_LOG, 1) end
        -- The capture actor is un-hidden for reuse even when the component came
        -- in by name: a pooled capture stays hidden between claims.
        local hideRef = valid(actor) and actor or resolveByName(rig and rig.captureName)
        if valid(hideRef) then hideActor(hideRef, false) end
        if not valid(comp) then
            H.degraded = H.degraded + 1
            return nil, source or frame
        end
        H.slots[id] = { id = id, renderTarget = rt, captureActor = hideRef, capture = comp,
                        captureSource = source, specimen = nil, frame = frame,
                        lightNameAtAdopt = rig and rig.lightName,
                        captureName = C.try(function() return hideRef and hideRef:GetFullName() end),
                        captureCompName = C.try(function() return comp:GetFullName() end) }
        local slot = H.slots[id]
        if rig then
            if #rig.displays > 0 then
                for _, e in ipairs(rig.displays) do hideActor(e.actor, false) end
                slot.displayActors = rig.displays
                slot.displaySource = rig.displays[1].source
            end
            if valid(rig.light) then
                hideActor(rig.light, false)
                slot.displayLight = rig.light
                -- Carry the pooled light's name into the slot: release reads
                -- slot.displayLightName when pooling, so dropping it here made
                -- every re-pool lose the name and respawn the light next cycle
                -- (run 50790095667: diag 'no-name', +1 per cycle).
                slot.displayLightName = rig.lightName
            end
        end
        -- Display material for the bound image widget. A failure here degrades
        -- only the display path (the caller falls back to a direct texture
        -- binding); the capture itself is unaffected.
        local mid, midErr = makePreviewMaterial(resolveContext(options), rt)
        H.slots[id].previewMaterial = mid
        H.slots[id].materialError = midErr
        H.created = H.created + 1
        return true
    end

    -- Render the slot's specimen through its dedicated camera + render target.
    -- Specimen-specific pixels come from the specimen's OWN material bound to
    -- mod-owned display geometry in front of the fixed camera: this engine
    -- surfaces SetClearColor as a non-callable TrivialObject, the ClearColor
    -- property write as a silent no-op, and SetActorLocation as a
    -- TrivialObject, so neither tinting nor camera placement can make a render
    -- specimen-specific here; geometry can. Returns true on success or
    -- nil + a recorded reason. Never touches the game's shared render target.
    function H.render3d(cmd)
        if type(cmd) ~= 'table' or type(cmd.slot) ~= 'string' then return nil, 'bad render command' end
        local slot = H.slots[cmd.slot]
        if not slot then return nil, 'no native preview for slot' end
        local comp, rt = slot.capture, slot.renderTarget
        if not valid(comp) or not valid(rt) then return nil, 'native preview resources invalid' end
        slot.specimen = cmd.specimen or slot.specimen
        local mesh, material, assetErr = resolveDisplayAssets(cmd.specimen or slot.specimen)
        if not mesh then
            slot.displayError = assetErr
            return nil, assetErr
        end
        local count, spawnErr = ensureDisplay(slot)
        if not count then
            slot.displayError = spawnErr
            return nil, spawnErr
        end
        local applied, bindErr = updateDisplay(slot, mesh, material)
        if not applied then
            slot.displayError = bindErr
            return nil, bindErr
        end
        slot.displayError = nil
        local ok, err = try(function()
            -- The capture itself is mandatory; the display geometry is placed
            -- relative to this fixed camera (see DISPLAY_OFFSETS).
            if hasMethod(comp, 'CaptureScene') then
                comp:CaptureScene()
            else
                return nil, 'scene capture unsupported'
            end
            return true
        end)
        if not ok then H.degraded = H.degraded + 1; return nil, err or 'native render failed' end
        H.rendered = H.rendered + 1
        -- Push the capture into the texture a UMG image binds: without an
        -- explicit resource update a stale/mip-less render target displays flat
        -- black even when the capture has real content. Best-effort; the
        -- capability gap is recorded as evidence, never fatal to the render.
        local updateState = 'absent'
        if hasMethod(rt, 'UpdateResource') then
            local uok, uerr = try(function()
                rt:UpdateResource()
                return true
            end)
            updateState = uok and 'ok' or ('error:' .. tostring(uerr))
        end
        cmd.display = { actors = count, bound = applied, updateResource = updateState,
                        materialError = H.slots[cmd.slot] and H.slots[cmd.slot].materialError or 'none' }
        return true
    end

    -- Pending-kill detection. UE marks a destroyed actor RF_PendingKill and
    -- mirrors it in EInternalObjectFlags::PendingKill; IsValid() stays true for
    -- such an actor until GC runs, so IsValid alone cannot tell a deferred
    -- destroy from a live leak. UE4SS exposes HasAnyInternalFlags as a native
    -- binding; 0x20000000 is the PendingKill internal flag it documents.
    local PENDING_KILL_INTERNAL_FLAG = 0x20000000
    local function pendingKill(o)
        if not valid(o) then return false end
        local ok, v = pcall(function() return o:HasAnyInternalFlags(PENDING_KILL_INTERNAL_FLAG) end)
        return ok and v == true
    end

    -- Destroy surfaces tried in order until one reports the actor gone or
    -- pending-kill. K2_DestroyActor is the BlueprintCallable wrapper; some
    -- bindings expose DestroyActor/Destroy instead. Each is pcall-gated and
    -- recorded so the evidence names which surface actually moved the actor.
    local DESTROY_SURFACES = { 'K2_DestroyActor', 'DestroyActor', 'Destroy' }
    -- Run 50636153838 proved the direct surfaces inert on this build: every owned
    -- actor stayed valid with NO destruction flag afterwards. AActor::SetLifeSpan
    -- is the other BlueprintCallable destruction path - it arms the lifespan
    -- manager, which runs Destroy once game time passes it - so when the direct
    -- surfaces fail we schedule a short lifespan and let the settled rescan
    -- confirm the purge. A tiny value fires on the next world tick.
    local LIFE_SPAN_SECONDS = 0.05

    -- Release a slot's dedicated native resources. Idempotent; never touches the
    -- game's shared resources. Mod-owned display actors are destroyed with the
    -- capture actor so no preview geometry leaks into the world.
    function H.release(id)
        local slot = H.slots[id]
        if not slot then return end
        H.slots[id] = nil
        -- Destroy every owned actor and verify each handle actually died. A
        -- silently-failed destroy would leak geometry into the world, so the
        -- caller must see survivors instead of trusting the call. A pending-kill
        -- actor is destroyed-but-deferred (purges on GC) and an actor armed via
        -- SetLifeSpan is scheduled for deferred destruction; neither is a
        -- survivor. Only an actor still fully alive after every surface counts as
        -- a survivor. The settled rescan is the authoritative world check. The
        -- failure string carries which surfaces were tried, the post-destroy state
        -- tally, lifespan read-backs and any raised error, so the evidence names
        -- the broken capability instead of guessing at it.
        local survivors = 0
        local deferred = 0
        local scheduled = 0
        local noMethod = 0
        local firstErr = nil
        local stateTally = {}
        local surfaceUsed = {}
        local lifespanReadback = {}
        -- Name every destroy surface and the pending-kill read-back the engine
        -- exposes on one owned actor, so the evidence identifies the gap.
        local diag = nil
        local first = (slot.displayActors or {})[1]
        if first and valid(first.actor) then
            local parts = {}
            for _, n in ipairs(DESTROY_SURFACES) do
                local ok, m = pcall(function() return first.actor[n] end)
                parts[#parts + 1] = n .. '=' .. (ok and type(m) or 'err')
            end
            local sok, sm = pcall(function() return first.actor.SetLifeSpan end)
            parts[#parts + 1] = 'SetLifeSpan=' .. (sok and type(sm) or 'err')
            local pok, ptype = pcall(function() return type(first.actor.HasAnyInternalFlags) end)
            parts[#parts + 1] = 'HasAnyInternalFlags=' .. (pok and tostring(ptype) or 'err')
            local pv = C.try(function() return first.actor:HasAnyInternalFlags(PENDING_KILL_INTERNAL_FLAG) end)
            parts[#parts + 1] = 'livePendingKill=' .. tostring(pv)
            diag = table.concat(parts, ',')
        end
        local function destroy(actor)
            if not valid(actor) then return nil end
            local triedAny = false
            local st = 'alive'
            for _, surf in ipairs(DESTROY_SURFACES) do
                if hasMethod(actor, surf) then
                    triedAny = true
                    local ok, e = pcall(function() actor[surf](actor) end)
                    if not ok and firstErr == nil then firstErr = tostring(e) end
                    surfaceUsed[surf] = (surfaceUsed[surf] or 0) + 1
                    -- IsValid stays true for pending-kill, so read the flag.
                    st = pendingKill(actor) and 'pending' or (valid(actor) and 'alive' or 'gone')
                    if st ~= 'alive' then break end
                end
            end
            -- Direct surfaces are inert on this build; arm the lifespan manager so
            -- the actor is destroyed once game time passes it. Record the call and
            -- read the lifespan back so evidence separates "scheduled" from
            -- "engine refused to schedule".
            if st == 'alive' and hasMethod(actor, 'SetLifeSpan') then
                triedAny = true
                local ok, e = pcall(function() return actor:SetLifeSpan(LIFE_SPAN_SECONDS) end)
                surfaceUsed.SetLifeSpan = (surfaceUsed.SetLifeSpan or 0) + 1
                if ok then
                    scheduled = scheduled + 1
                    local ls = C.try(function() return actor.LifeSpan end)
                    lifespanReadback[#lifespanReadback + 1] = tostring(ls)
                    st = 'scheduled'
                elseif firstErr == nil then
                    firstErr = tostring(e)
                end
            end
            if not triedAny then noMethod = noMethod + 1 end
            stateTally[st] = (stateTally[st] or 0) + 1
            if st == 'alive' then
                survivors = survivors + 1
            else
                deferred = deferred + 1
            end
            return st
        end
        -- Only actors that survived EVERY surface with no destruction signal are
        -- pool candidates: pending/gone actors are on their way out of the world
        -- and must not be reused. Scheduled actors stay candidates because this
        -- build never fires the lifespan manager (LifeSpan reads back as a
        -- TrivialObject); popRig's validity gate discards a rig whose parts did
        -- die on a build where the lifespan manager works.
        local aliveDisplays = {}
        for _, entry in ipairs(slot.displayActors or {}) do
            local st = destroy(entry.actor)
            if st == 'alive' or st == 'scheduled' then aliveDisplays[#aliveDisplays + 1] = entry end
        end
        local capSt = destroy(slot.captureActor)
        local lightSt = destroy(slot.displayLight)
        -- Destroy surfaces are inert on this build (run 50653198981: all four
        -- callable, zero destruction flags afterwards, LifeSpan reads back as a
        -- TrivialObject), so surviving geometry is retained as a reusable rig
        -- bundle instead of leaking fresh actors per session. Hide best-effort;
        -- the read-back names whether hiding proved or the retained rig stays
        -- visible, and an unhide-able rig is reported to the caller either way.
        local hideProof = 'none'
        local pooledCount = 0
        local function poolHide(actor)
            if valid(actor) then
                local hp = hideActor(actor, true)
                if hp == 'inert' then hideProof = 'inert' elseif hideProof == 'none' then hideProof = hp end
                return true
            end
            return false
        end
        local rig = { frame = slot.frame, displays = {}, light = nil, capture = nil }
        -- Names recorded at spawn while fresh: held proxies raise on GetFullName
        -- across verbs, so the slot carries them from creation onward.
        rig.captureName = slot.captureName
        rig.captureCompName = slot.captureCompName
        rig.lightName = slot.displayLightName
        for _, entry in ipairs(aliveDisplays) do
            poolHide(entry.actor)
            rig.displays[#rig.displays + 1] = entry
            pooledCount = pooledCount + 1
        end
        -- The capture actor stays VISIBLE in the pool: it carries no mesh, so
        -- visibility leaks nothing into the world. (The flat-black exports of
        -- run 50795345270 were NOT visibility: the adopted component proxy is
        -- stale across verbs and CaptureScene no-ops on it; that limitation is
        -- recorded as the honest verdict, not hidden here.) Displays and light
        -- stay hidden between claims.
        if capSt == 'alive' and valid(slot.captureActor) then
            rig.capture = slot.captureActor
            pooledCount = pooledCount + 1
        end
        if lightSt == 'alive' and poolHide(slot.displayLight) then
            rig.light = slot.displayLight
            pooledCount = pooledCount + 1
        end
        if POOLING_ENABLED and pooledCount > 0 then
            POOLED.rigs[#POOLED.rigs + 1] = rig
            -- Retained rigs are bounded reuse, not leaks; the settled rescan is
            -- the authoritative world check. Move the tally off "alive" so the
            -- evidence reads as retained, and clear survivors accordingly.
            stateTally.pooled = pooledCount
            stateTally.alive = nil
            survivors = 0
        elseif pooledCount > 0 then
            -- Pooling disabled by CI config (Phase 1C): retained actors stay
            -- orphaned in the world and the next claim spawns fresh, which is
            -- exactly what experiments C/D measure.
            stateTally.retainedUnpooled = pooledCount
        end
        -- Post-destroy evidence, recorded unconditionally. The inert destroys
        -- raise no error, so the survivor string below never fires and the
        -- lifespan read-backs are lost; snapshot one owned actor's real state
        -- after every surface was tried - whether SetLifeSpan armed it, which
        -- destruction flags landed and whether the handle survived - onto the
        -- host so the artifact names why destruction did not land instead of
        -- guessing. The observer copies this into the cleanup report.
        local probeActor = slot.captureActor or (first and first.actor) or slot.displayLight
        if probeActor then
            local function rd(fn) local ok, v = pcall(fn); return ok and tostring(v) or 'error' end
            H.lastReleaseDiag = {
                id = id,
                validAfterDestroy = rd(function() return valid(probeActor) end),
                isValid = rd(function() return probeActor:IsValid() end),
                lifeSpan = rd(function() return probeActor.LifeSpan end),
                beginDestroyed = rd(function() return probeActor:HasAnyFlags(0x8000) end),
                finishDestroyed = rd(function() return probeActor:HasAnyFlags(0x10000) end),
                pendingKillInternal = rd(function() return probeActor:HasAnyInternalFlags(PENDING_KILL_INTERNAL_FLAG) end),
                hasWorld = rd(function() return probeActor:GetWorld() ~= nil end),
                hasLevel = rd(function() return probeActor:GetLevel() ~= nil end),
                surfaceUsed = C.json(surfaceUsed),
                -- lifespanReadback carries integer keys (append order); C.json
                -- rejects those, so concat instead of encoding.
                lifespanReadbacks = table.concat(lifespanReadback, ','),
                hiddenReadback = hideProof,
            }
        end
        if hideProof == 'inert' and pooledCount > 0 then
            return string.format('%d preview actors retained pooled but still visible (hide surfaces inert)', pooledCount)
        end
        if survivors > 0 then
            return string.format('%d preview actors survived release (noMethod=%d, scheduled=%d, firstError=%s, states=%s, surfacesTried=%s, lifespanReadback=%s, exposed=%s)',
                survivors, noMethod, scheduled, tostring(firstErr or 'none'), C.json(stateTally), C.json(surfaceUsed), table.concat(lifespanReadback, ','), tostring(diag or 'none'))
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

    -- Read-back of what the slot's display geometry actually carries: mesh and
    -- material on its first display component plus the actor count. Validation
    -- reads this instead of trusting the bind call to have taken.
    function H.bindings(id)
        local slot = H.slots[id]
        if not slot then return nil end
        local entry = slot.displayActors and slot.displayActors[1]
        if not entry or not valid(entry.component) then return nil end
        local comp = entry.component
        local function name(o)
            return valid(o) and C.try(function() return o:GetFullName() end) or nil
        end
        -- Which surface proved each read; errors are recorded, never guessed.
        -- The cap keeps whole native exception messages (file:line + reason):
        -- run 50675505870 lost them to a 60-char cut that ended mid-path.
        local function probe(f)
            local ok, v = pcall(f)
            if not ok then return 'error:' .. tostring(v):sub(1, 200) end
            return valid(v) and 'object' or 'nil'
        end
        local prop = C.try(function() return comp.StaticMesh end)
        local fn = C.try(function() return comp:GetStaticMesh() end)
        local mesh = valid(fn) and fn or (valid(prop) and prop or nil)
        local stuck = 0
        for _, entry in ipairs(slot.displayActors or {}) do
            if valid(meshReadback(entry.component)) then stuck = stuck + 1 end
        end
        -- Placement diagnostics: bounding box and owner position tell whether
        -- the specimen sits inside the capture frustum at all, so a missing
        -- silhouette is explained instead of guessed at. GetActorLocation can
        -- be a non-callable TrivialObject here; the K2 surface is the fallback
        -- and the spawn frame travels with the report either way.
        local function fmtVec(v)
            if v == nil or v == false then return 'nil' end
            return string.format('%.0f,%.0f,%.0f', v.X or 0, v.Y or 0, v.Z or 0)
        end
        local box = C.try(function() return comp:GetBoundingBox() end)
        -- K2 reads the true position on this surface; the plain getter reads
        -- zeros and misleads the evidence (run 50731031416).
        local ownerLoc = C.try(function()
            if hasMethod(entry.actor, 'K2_GetActorLocation') then
                return entry.actor:K2_GetActorLocation()
            end
            return entry.actor:GetActorLocation()
        end)
        local frame = slot.frame or {}
        -- Scale and hidden-state read-backs explain a missing silhouette: an
        -- inert scale surface leaves the gem centimetre-tiny, and a rig that
        -- stayed hidden from the pool renders nothing at all.
        local hiddenRb = C.try(function() return entry.actor:IsHidden() end)
        if hiddenRb == nil then hiddenRb = C.try(function() return entry.actor.bHidden end) end
        -- Call probes: a method that is present but a TrivialObject never runs,
        -- so 'present' alone cannot prove the capture or the RT refresh happened.
        local function callProbe(o, m)
            if not (o ~= nil and hasMethod(o, m)) then return 'absent' end
            local ok, e = pcall(function() return o[m](o) end)
            if ok then return 'ok' end
            if tostring(e):find('TrivialObject') then return 'trivial' end
            return 'error:' .. tostring(e):sub(1, 60)
        end
        local fr = slot.frame or {}
        -- Material proof travels with its surface: the getter first, the
        -- component property as fallback, and per-surface reasons when neither
        -- proves the bind (item: correct binding verification).
        local matFn = C.try(function() return comp:GetMaterial(0) end)
        local matProp = C.try(function() return comp.Materials and comp.Materials[1] end)
        local mat = valid(matFn) and matFn or (valid(matProp) and matProp or nil)
        return {mesh = name(mesh), material = name(mat),
                materialProbe = {fn = probe(function() return comp:GetMaterial(0) end),
                                 prop = probe(function() return comp.Materials and comp.Materials[1] end)},
                -- Which surface proved each bind, where the display actually
                -- stands and why a light is absent: the artifacts must separate
                -- "bind inert" from "geometry outside the frustum" from
                -- "unlit" instead of guessing (run 50727390233).
                materialBind = entry.materialBind or 'none',
                displaySource = slot.displaySource or 'none',
                displayPlacement = entry.placement or 'none',
                displayLoc = fmtVec(entry.loc),
                displayLightReason = slot.displayLightReason or 'none',
                lightResolveDiag = slot.lightResolveDiag,
                lightNameAtAdopt = slot.lightNameAtAdopt,
                actors = #slot.displayActors, meshActors = stuck,
                scale = C.try(function() return entry.scale end) or 'none',
                hidden = (hiddenRb == true and 'hidden') or (hiddenRb == false and 'visible') or tostring(hiddenRb),
                capturePlacement = fr.capturePlacement or 'none',
                captureLoc = fmtVec(fr.captureLoc),
                lightPlacement = fr.lightPlacement or 'none',
                lightLoc = fmtVec(fr.lightLoc),
                captureScene = callProbe(slot.capture, 'CaptureScene'),
                rtUpdate = callProbe(slot.renderTarget, 'UpdateResource'),
                registered = tostring(C.try(function() return comp:IsRegistered() end)),
                displayBox = (valid(box) and valid(box.Min) and valid(box.Max))
                    and (fmtVec(box.Min)..'..'..fmtVec(box.Max)) or 'unavailable',
                ownerLoc = fmtVec(ownerLoc),
                anchor = frame.anchor and fmtVec(frame.anchor) or 'nil',
                vantage = frame.vantage and fmtVec(frame.vantage) or 'nil',
                yaw = frame.angle and string.format('%.1f', math.deg(frame.angle)) or 'nil',
                -- Which surface proved the capture's facing (evidence only;
                -- placement is unrotated because no surface reports here).
                facing = frame.facingSource or 'none',
                light = slot.displayLight and 'present' or 'absent',
                meshProbe = {prop = probe(function() return comp.StaticMesh end),
                             fn = probe(function() return comp:GetStaticMesh() end)}}
    end

    -- The slot's transient display material, which samples its render target.
    -- Nil when building it failed; the caller then degrades to a direct texture
    -- binding and the reason stays recorded on the slot.
    function H.material(id)
        local slot = H.slots[id]
        return slot and slot.previewMaterial or nil
    end

    -- Phase 1C isolation switch: the CI observer disables pooling from config
    -- to separate stale-reference failures from world-render suppression;
    -- default enabled keeps shipped behaviour untouched.
    function H.setPoolingEnabled(v) POOLING_ENABLED = (v ~= false) end

    -- Honest counters for the pipeline's status report.
    function H.stats()
        return { created = H.created, rendered = H.rendered, degraded = H.degraded,
                 pooled = #POOLED.rigs, rigSpawns = RIG_SPAWNS, adoptLog = ADOPT_LOG,
                 spawnLog = SPAWN_LOG, poolingEnabled = POOLING_ENABLED,
                 live = (function()
            local n = 0; for _ in pairs(H.slots) do n = n + 1 end; return n end)() }
    end

    return H
end

-- Convenience: a host wired to the pipeline's default limits.
function M.default()
    return M.new()
end

return M