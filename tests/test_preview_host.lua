-- Native render host contract: dedicated per-slot capture resources, honest
-- degradation, specimen-specific rendering through mod-owned display geometry,
-- and pipeline integration. Pure Lua with a stubbed UE4SS render surface; no
-- game runtime required.
local C = require('ale_core')

-- Stub UE4SS objects carry IsValid/GetFullName like the real remote objects.
local function stub(name, fields)
    fields = fields or {}
    fields.IsValid = function() return true end
    fields.GetFullName = function() return name end
    return fields
end

-- Rendering library: CreateRenderTarget2D returns the slot's dedicated target.
local targets = {}
local lib = stub('KismetRenderingLibrary', {
    CreateRenderTarget2D = function(_, ctx, w, h, fmt, clear, srgb)
        local rt = stub('TextureRenderTarget2D', {
            SizeX = w, SizeY = h, ClearColor = clear,
            UpdateResource = function(self) self.updates = (self.updates or 0) + 1 end
        })
        targets[#targets + 1] = rt
        return rt
    end
})

-- Every spawned specimen-display component records its mesh/material binding;
-- destruction is counted so release can be proven not to leak preview actors.
local displayComps = {}
local displayDestroyed = 0
local failBind = false
local brokenMeshSetter = false
-- Run 50675505870: adopted display proxies raise on the UFunction material
-- getter while the reflected property still proves the binding.
local brokenMaterialGetter = false
-- Run 50727390233: the two-argument setter proved inert on owned component
-- proxies (GetMaterial read nil); the bind ladder must fall through.
local materialSetterInert = false
local meshActorClass = stub('StaticMeshActor class')
local function makeMeshComp()
    local comp = stub('StaticMeshComponent', {
        -- The engine reflects the bound mesh as a property; keep both surfaces.
        SetStaticMesh = function(self, mesh)
            if brokenMeshSetter then return end -- no-op surface: property must stick
            self.mesh = mesh; self.StaticMesh = mesh
        end,
        SetMaterial = function(self, idx, mat)
            if failBind then error('bind boom') end
            if materialSetterInert then return end -- inert on owned proxies
            -- Both surfaces, like the engine: setter state plus the reflected
            -- array property that a raising getter cannot reach.
            self.material = mat; self.Materials = { mat }
        end,
        GetMaterial = function(self, idx)
            if brokenMaterialGetter then error('attempt to call a TrivialObject value (GetMaterial)') end
            return self.material
        end,
        -- Registration read-back surface: spawned roots report as registered.
        IsRegistered = function(self) return true end
    })
    displayComps[#displayComps + 1] = comp
    return comp
end
-- Spawned actors OWN their root component (as the real engine does); the host
-- prefers the owned component over a runtime-added duplicate. The spawn
-- location is kept so placement read-back can be proven.
local function meshActorStub(loc)
    -- Mutable position: K2 placement must stick and read back, like the engine.
    local pos = { X = loc and loc.X or 0, Y = loc and loc.Y or 0, Z = loc and loc.Z or 0 }
    local function vec()
        local v = { X = pos.X, Y = pos.Y, Z = pos.Z }
        v.IsValid = function() return true end
        return v
    end
    local actor = stub('StaticMeshActor', {
        StaticMeshComponent = makeMeshComp(),
        AddComponentByClass = function(self, cls, a, loc2, d) return makeMeshComp() end,
        -- The engine reflects positions as IsValid-carrying vectors; mirror that
        -- so placement read-back is proven in pure Lua too.
        GetActorLocation = vec,
        K2_SetActorLocation = function(self, v) pos = { X = v.X, Y = v.Y, Z = v.Z } end,
        K2_GetActorLocation = vec,
        K2_DestroyActor = function() displayDestroyed = displayDestroyed + 1 end
    })
    -- Destroyed actors go invalid, as the engine does: release can verify its
    -- destroys instead of trusting the call.
    local dead = false
    actor.IsValid = function() return not dead end
    local kd = actor.K2_DestroyActor
    actor.K2_DestroyActor = function(self) dead = true; kd() end
    return actor
end

-- World spawns either the dedicated capture actor or specimen-display actors,
-- distinguished by the resolved class (identity comparison).
local captures = {}
local captureDestroyed = 0
local function makeCaptureComp()
    local comp = stub('SceneCaptureComponent2D', {
        TextureTarget = nil,
        CaptureScene = function(self) self.captured = (self.captured or 0) + 1 end
    })
    captures[#captures + 1] = comp
    return comp
end
-- Capture-facing emulation switches for section 11: stubFacing makes spawned
-- captures report a FIXED yaw regardless of the spawn rotation argument and
-- discard property writes (rotation ignored, write inert); stubFacingEcho makes
-- them echo the spawn rotation back through a writable ControlRotation.
-- Declared before the world stub so its SpawnActor closure binds them as
-- upvalues. Locations of spawned specimen-display actors, in spawn order.
local stubFacing, stubFacingEcho = nil, nil
local meshSpawns = {}
local world = stub('World', {
    SpawnActor = function(_, class, loc, rot)
        if class == meshActorClass then
            meshSpawns[#meshSpawns + 1] = loc
            return meshActorStub(loc)
        end
        local actor = stub('SceneCapture2D', {
            SceneCaptureComponent2D = makeCaptureComp(),
            AddComponentByClass = function(self, cls, a, b, c) return makeCaptureComp() end,
            K2_DestroyActor = function() captureDestroyed = captureDestroyed + 1 end
        })
        -- K2_ location surface behaves as on this build (scale=k2 proved it):
        -- the write sticks and the read-back returns the stored position.
        local capPos = nil
        actor.K2_SetActorLocation = function(_, v) capPos = { X = v.X, Y = v.Y, Z = v.Z } end
        actor.K2_GetActorLocation = function() return capPos end
        local dead = false
        actor.IsValid = function() return not dead end
        local kd = actor.K2_DestroyActor
        actor.K2_DestroyActor = function(self) dead = true; kd() end
        if stubFacing then
            -- Rotation ignored and property writes inert: ControlRotation reads
            -- back the fixed yaw forever. Applied after every field write so
            -- the discarding __newindex only affects host rotation writes.
            local fixed = { Pitch = 0, Yaw = stubFacing, Roll = 0 }
            setmetatable(actor, {
                __index = function(t, k) if k == 'ControlRotation' then return fixed end return rawget(t, k) end,
                __newindex = function() end
            })
        elseif stubFacingEcho then
            -- Spawn rotation honored: the read-back matches the request.
            actor.ControlRotation = { Pitch = 0, Yaw = (rot and rot.Yaw) or 0, Roll = 0 }
        end
        return actor
    end
})

local captureClass = stub('SceneCaptureComponent2D class')
local meshCompClass = stub('StaticMeshComponent class')
local cutMesh = stub('SM_Cut_RoundBrilliant')

-- Material surface: a dynamic material library builds transient MIDs from the
-- game's item-show parent; each MID records its texture parameters.
local mids = {}
local matlib = stub('KismetMaterialLibrary', {
    CreateDynamicMaterialInstance = function(_, ctx, parent, name, extra)
        local mid = stub('MaterialInstanceDynamic', {
            parent = parent,
            params = {},
            SetTextureParameterValue = function(self, pname, tex)
                -- Parameter names arrive as FName objects or plain strings.
                self.params[pname.Name or pname] = tex
            end
        })
        mids[#mids + 1] = mid
        return mid
    end
})
local itemShowParent = stub('M_ItemShow')
FName = function(s) return { Name = s } end

-- Engine surface: rendering library, capture/mesh classes, per-mineral material
-- instances (MI_<name>) and the standard cut mesh resolve; nothing else does.
-- Only minerals the test actually renders resolve, so an unshipped specimen
-- degrades honestly instead of silently binding.
local knownMaterials = { Amethyst = true, Ruby = true, Sapphire = true, Emerald = true }
local function engineSurface(path)
    if path:find('KismetRenderingLibrary', 1, true) then return lib end
    if path:find('KismetMaterialLibrary', 1, true) then return matlib end
    if path:match('^/Game/AGCMC/UIMisc/Material/M_ItemShow%.') then return itemShowParent end
    if path:find('/Script/Engine.SceneCaptureComponent2D', 1, true) then return captureClass end
    if path:find('/Script/Engine.StaticMeshComponent', 1, true) then return meshCompClass end
    if path:find('/Script/Engine.StaticMeshActor', 1, true) then return meshActorClass end
    local mi = path:match('^/Game/AGCMC/OreAndGem/Material/(MI_[%w%-_]+)%.')
    if mi and knownMaterials[mi:match('^MI_(.+)$')] then return stub(mi) end
    if path:find('SM_Cut_RoundBrilliant', 1, true) then return cutMesh end
    return nil
end
StaticFindObject = engineSurface
UEHelpers = { GetWorld = function() return world end }

local Host = require('ale_preview_host')

-- 1. Dedicated capture resources are created per slot and are mod-owned. The
-- specimen display geometry is spawned lazily on first render.
local h = Host.new()
assert(h.create_preview('slot-a') == true, 'create_preview failed')
assert(#targets == 1 and #captures == 1, 'native resources not created')
assert(targets[1].SizeX == 256 and targets[1].SizeY == 256, 'target size wrong')
assert(#displayComps == 0, 'display geometry must not spawn before a render')
assert(h.slots['slot-a'].captureSource == 'owned',
       'capture should bind the actor-owned component: ' .. tostring(h.slots['slot-a'].captureSource))
assert(h.material('slot-a') ~= nil and h.slots['slot-a'].materialError == nil,
       'display material not built: ' .. tostring(h.slots['slot-a'].materialError))
assert(mids[1].params.Texture ~= nil or mids[1].params.TextureSample ~= nil,
       'display material samples nothing')

-- 2. render3d captures the scene and binds the specimen's own material to the
-- mod-owned display geometry in front of the fixed camera.
local cmd = { slot = 'slot-a', camera = { position = {x=0,y=0,z=4}, target = {x=0,y=0,z=0} },
              specimen = { gem = 'Amethyst', color = { R = 0.5, G = 0.1, B = 0.9 } } }
assert(h.render3d(cmd) == true, 'render3d failed')
assert(captures[1].captured == 1, 'scene not captured')
assert(#displayComps == 12, 'expected one display actor per offset, got ' .. #displayComps)
for i = 1, 12 do
    assert(displayComps[i].mesh == cutMesh, 'display mesh not bound on component ' .. i)
    assert(displayComps[i].material ~= nil
        and displayComps[i].material:GetFullName() == 'MI_Amethyst',
        'specimen material not bound on component ' .. i)
end
assert(cmd.display and cmd.display.actors == 12 and cmd.display.bound == 12,
       'display counters missing: ' .. tostring(cmd.display))
assert(cmd.display.updateResource == 'ok' and targets[1].updates == 1,
       'capture not pushed to the bound texture: ' .. tostring(cmd.display.updateResource))
assert(h.slots['slot-a'].displaySource == 'owned',
       'display should use the actor-owned component: ' .. tostring(h.slots['slot-a'].displaySource))

-- 3. Specimen-specific: a second slot renders a different specimen's material;
-- a selection change re-binds the same display geometry in place (no respawn).
assert(h.create_preview('slot-b') == true, 'second slot failed')
assert(h.render3d({ slot = 'slot-b', specimen = { gem = 'Ruby' } }) == true)
assert(#displayComps == 24, 'second slot must spawn its own display geometry')
assert(displayComps[13].material:GetFullName() == 'MI_Ruby', 'slot-b not bound to Ruby')
assert(displayComps[1].material:GetFullName() == 'MI_Amethyst', 'slot-a binding disturbed')
assert(h.render3d({ slot = 'slot-a', specimen = { gem = 'Sapphire' } }) == true)
assert(#displayComps == 24, 'selection change must not respawn display geometry')
assert(displayComps[1].material:GetFullName() == 'MI_Sapphire', 'selection change not re-bound')
assert(captures[1].captured == 2 and captures[2].captured == 1, 'capture counts wrong')

-- 4. Honest degradation: a missing capability returns nil + a recorded reason.
local h2 = Host.new()
StaticFindObject = function() return nil end
local ok, reason = h2.create_preview('no-cap')
assert(ok == nil and type(reason) == 'string' and reason ~= '', 'missing capability not reported honestly')
StaticFindObject = engineSurface

-- 5. Pipeline integration: the host drives draw3d commands to hostRendered.
local P = require('ale_preview')
local pipe = P.new({ maxSlots = 4 })
local h3 = Host.new()
assert(pipe.attach(h3) == true, 'attach failed')
assert(pipe.claim('gem-x', '/Game/AGCMC/Items/SM_Amethyst', { gem = 'Amethyst', color = { R = 1, G = 0, B = 0 } }) == true)
local r = pipe.render3d('gem-x')
assert(r.command == 'draw3d' and r.hostRendered == true, 'pipeline did not render through host')
assert(r.hostError == nil, 'unexpected host error: ' .. tostring(r.hostError))
assert(r.display and r.display.bound > 0, 'pipeline render carried no display evidence')

-- 6. A failing host capability is caught, not propagated.
local bad = P.new({ maxSlots = 2 })
bad.attach({ create_preview = function() return true end,
             render3d = function() error('render boom') end })
bad.claim('b1', 'src', { gem = 'Garnet' })
local rb = bad.render3d('b1')
assert(rb.command == 'draw3d' and rb.hostRendered == false and rb.hostError:find('render boom'))

-- 6b. Degradation reasons survive: a host returning (nil, reason) without
-- raising surfaces the exact reason, never a generic fallback.
local degrading = P.new({ maxSlots = 2 })
degrading.attach({ create_preview = function() return true end,
                   render3d = function() return nil, 'scene capture unsupported' end })
degrading.claim('d1', 'src', { gem = 'Diamond' })
local rd = degrading.render3d('d1')
assert(rd.command == 'draw3d' and rd.hostRendered == false)
assert(rd.hostError == 'scene capture unsupported', 'reason truncated: ' .. tostring(rd.hostError))
-- Creation reasons propagate through the claim placeholder as well.
local nocap = P.new({ maxSlots = 2 })
nocap.attach({ create_preview = function() return nil, 'world context unavailable' end })
nocap.claim('d2', 'src')
local rd2 = nocap.render3d('d2')
assert(rd2.command == 'placeholder' and rd2.reason == 'unavailable')
assert(rd2.detail == 'world context unavailable', 'creation reason truncated: ' .. tostring(rd2.detail))

-- 6c. An unresolvable specimen material degrades honestly and never captures:
-- no substitute asset, no fabricated pixels.
local h4 = Host.new()
assert(h4.create_preview('slot-c') == true)
local totalBefore = 0
for _, comp in ipairs(captures) do totalBefore = totalBefore + (comp.captured or 0) end
local ok4, reason4 = h4.render3d({ slot = 'slot-c', specimen = { gem = 'Ghost' } })
assert(ok4 == nil and reason4:find('specimen material unavailable'),
       'missing material not reported honestly: ' .. tostring(reason4))
local totalAfter = 0
for _, comp in ipairs(captures) do totalAfter = totalAfter + (comp.captured or 0) end
assert(totalAfter == totalBefore, 'a degraded render must not capture')

-- 6d. Display binding failure degrades honestly with the exact native reason.
failBind = true
local h5 = Host.new()
assert(h5.create_preview('slot-d') == true)
local ok5, reason5 = h5.render3d({ slot = 'slot-d', specimen = { gem = 'Emerald' } })
failBind = false
assert(ok5 == nil and reason5:find('bind boom'),
       'binding failure not reported honestly: ' .. tostring(reason5))

-- 6e. Release destroys the slot's display actors and capture actor; it is
-- idempotent and never leaks preview geometry into the world.
local destroyedBefore = displayDestroyed + captureDestroyed
h.release('slot-b')
h.release('slot-b')
assert(displayDestroyed == 12, 'slot-b display actors not destroyed: ' .. displayDestroyed)
assert(captureDestroyed == 1, 'slot-b capture actor not destroyed: ' .. captureDestroyed)
h.release('slot-a')
assert(displayDestroyed == 24 and captureDestroyed == 2, 'release leaked or double-destroyed')
assert(displayDestroyed + captureDestroyed > destroyedBefore, 'release made no progress')
-- The post-destroy snapshot must be recorded unconditionally (the inert native
-- destroys raise no survivor string), naming the slot it probed.
assert(h.lastReleaseDiag ~= nil and h.lastReleaseDiag.id == 'slot-a',
       'post-destroy diagnostic snapshot missing: ' .. tostring(h.lastReleaseDiag))

-- 7. A display-material failure degrades only the display path: the slot still
-- captures and renders, and the exact reason stays recorded on the slot.
local noMatLib = function(path)
    if path:find('KismetMaterialLibrary', 1, true) then return nil end
    return engineSurface(path)
end
StaticFindObject = noMatLib
local h6 = Host.new()
assert(h6.create_preview('slot-e') == true)
assert(h6.material('slot-e') == nil
       and h6.slots['slot-e'].materialError == 'material library unavailable',
       'display-material degradation not recorded: ' .. tostring(h6.slots['slot-e'].materialError))
assert(h6.render3d({ slot = 'slot-e', specimen = { gem = 'Amethyst' } }) == true,
       'render must not depend on the display material')
StaticFindObject = engineSurface

-- 8. Bindings read-back proves what the display geometry actually carries, per
-- slot; the pipeline delegates to the same read-back.
local b = h6.bindings('slot-e')
assert(b and b.mesh == 'SM_Cut_RoundBrilliant' and b.material == 'MI_Amethyst' and b.actors == 12,
       'bindings read-back wrong: ' .. tostring(b))
assert(b.meshActors == 12 and b.meshProbe.prop == 'object',
       'mesh read-back surface not proven: ' .. tostring(b.meshProbe))
assert(h6.bindings('no-such-slot') == nil, 'bindings for a missing slot must be nil')
assert(pipe.bindings('gem-x') and pipe.bindings('gem-x').material == 'MI_Amethyst',
       'pipeline bindings delegate missing')

-- 8c. A setter that is a no-op on this surface must not count as bound: the
-- property-write fallback sticks and the read-back proves every actor carries
-- the specimen mesh (run 50587752818: unverified binds captured an empty scene).
brokenMeshSetter = true
local h9 = Host.new()
assert(h9.create_preview('slot-h') == true)
assert(h9.render3d({ slot = 'slot-h', specimen = { gem = 'Amethyst' } }) == true,
       'render must survive a no-op mesh setter via the property fallback')
local b9 = h9.bindings('slot-h')
assert(b9 and b9.meshActors == 12 and b9.mesh == 'SM_Cut_RoundBrilliant',
       'no-op setter not recovered by read-back: ' .. tostring(b9))
brokenMeshSetter = false

-- 8d. A material getter that raises must not drop the evidence silently: the
-- property fallback proves the bind and the per-surface reasons travel in the
-- report (run 50675505870: the getter raised on adopted proxies and the
-- material field vanished, so the gate could not tell why).
brokenMaterialGetter = true
local h13 = Host.new()
assert(h13.create_preview('slot-m') == true)
assert(h13.render3d({ slot = 'slot-m', specimen = { gem = 'Amethyst' } }) == true,
       'render must survive a raising material getter via the property fallback')
local b13 = h13.bindings('slot-m')
assert(b13 and b13.material == 'MI_Amethyst',
       'material read-back lost when the getter raises: ' .. tostring(b13))
assert(b13.materialProbe.fn:find('error:', 1, true) == 1 and b13.materialProbe.prop == 'object',
       'per-surface material reasons not recorded: ' .. tostring(b13.materialProbe))
brokenMaterialGetter = false

-- 8e. Display actors must be PLACED through the proven K2 surface and read
-- back: spawn transforms can be ignored, and an unplaced specimen sits at the
-- origin outside every capture frustum (run 50727390233: ownerLoc 0,0,0 and no
-- specimen pixels in the capture). An absent light carries its reason too.
local h14 = Host.new()
assert(h14.create_preview('slot-n') == true)
assert(h14.render3d({ slot = 'slot-n', specimen = { gem = 'Amethyst' } }) == true)
local b14 = h14.bindings('slot-n')
assert(b14 and b14.displayPlacement == 'k2' and b14.displayLoc ~= 'nil' and b14.displayLoc ~= '0,0,0',
       'display placement not proven by read-back: ' .. tostring(b14))
assert(h14.slots['slot-n'].displayLightReason == 'light class unresolved',
       'absent light reason not recorded: ' .. tostring(h14.slots['slot-n'].displayLightReason))

-- 8f. The material bind ladder proves a bind when the two-argument setter is
-- inert on owned proxies: the property surface sticks and the proof surface
-- travels in the report (run 50727390233: GetMaterial read nil, bind silent).
materialSetterInert = true
local h15 = Host.new()
assert(h15.create_preview('slot-o') == true)
assert(h15.render3d({ slot = 'slot-o', specimen = { gem = 'Amethyst' } }) == true)
local b15 = h15.bindings('slot-o')
assert(b15 and b15.material == 'MI_Amethyst',
       'material ladder did not prove the bind: ' .. tostring(b15))
assert(b15.materialBind == 'property',
       'ladder proof surface not recorded: ' .. tostring(b15.materialBind))
materialSetterInert = false

-- 8b. Without a global FName on the engine surface the display material degrades
-- with its recorded reason (string parameter names crash the engine natively);
-- with it, the material builds.
local savedFName = FName
FName = nil
local h7 = Host.new()
assert(h7.create_preview('slot-f') == true, 'create without FName failed')
assert(h7.material('slot-f') == nil and h7.slots['slot-f'].materialError == 'FName unavailable',
       'display material must degrade with a recorded reason without FName: '
           .. tostring(h7.slots['slot-f'].materialError))
FName = savedFName
local h8 = Host.new()
assert(h8.create_preview('slot-g') == true and h8.material('slot-g') ~= nil,
       'display material must build when FName is present')

-- 9. Capture isolation and camera positioning: each slot spawns its capture at
-- its own vantage facing its own cluster, and concurrent slots never share a
-- capture volume. Placement travels with the bindings read-back.
local spawnLog = {}
local baseSpawn = world.SpawnActor
world.SpawnActor = function(_, class, loc, rot)
    spawnLog[#spawnLog + 1] = { class = class, loc = loc, rot = rot }
    return baseSpawn(_, class, loc, rot)
end
local iso1 = Host.new()
assert(iso1.create_preview('iso-a') == true)
assert(iso1.render3d({ slot = 'iso-a', specimen = { gem = 'Amethyst' } }) == true)
local iso2 = Host.new()
assert(iso2.create_preview('iso-b') == true)
assert(iso2.render3d({ slot = 'iso-b', specimen = { gem = 'Ruby' } }) == true)
-- Spawn order: capture A, display A x12, capture B, display B x12.
assert(spawnLog[1].class ~= meshActorClass and spawnLog[14].class ~= meshActorClass,
       'capture actors not spawned first per slot')
for _, i in ipairs({ 1, 14 }) do
    local l = spawnLog[i].loc
    assert(l.X ~= 0 or l.Y ~= 0 or l.Z ~= 0, 'capture parked at the world origin (slot '..i..')')
end
local function dist(a, b)
    return math.sqrt((a.X - b.X) ^ 2 + (a.Y - b.Y) ^ 2 + (a.Z - b.Z) ^ 2)
end
local minSep = math.huge
for i = 2, 13 do
    for j = 15, 26 do
        local d = dist(spawnLog[i].loc, spawnLog[j].loc)
        if d < minSep then minSep = d end
    end
end
assert(minSep > 512, 'concurrent slots share a capture volume: separation '..tostring(minSep))
for i = 2, 13 do
    assert(dist(spawnLog[i].loc, { X = 0, Y = 0, Z = 0 }) > 700,
           'display geometry left at the world origin cluster')
end
local ba = iso1.bindings('iso-a')
assert(ba and ba.anchor ~= 'nil' and ba.vantage ~= 'nil' and ba.yaw ~= 'nil',
       'placement frame missing from bindings read-back')
assert(ba.ownerLoc ~= 'nil', 'owner location read-back missing')

-- 10. Capture facing evidence + unrotated placement: this engine reports no
-- rotation surface (run 50653198981: ControlRotation property, K2_GetActorRotation
-- and GetActorRotation all silent), so placement cannot follow a proven facing;
-- the offsets span every azimuth unrotated and the bindings name what the probe
-- saw instead of guessing.
meshSpawns = {}
stubFacing = 0 -- capture provably looks along +X regardless of spawn rotation
local h10 = Host.new()
assert(h10.create_preview('face-a') == true)
assert(h10.render3d({ slot = 'face-a', specimen = { gem = 'Ruby' } }) == true)
local f10 = h10.slots['face-a'].frame
assert(f10.facingSource ~= 'none', 'facing probe missing: ' .. tostring(f10.facingSource))
assert(math.abs(meshSpawns[1].X - (f10.anchor.X + 16)) < 0.001
   and math.abs(meshSpawns[1].Y - f10.anchor.Y) < 0.001
   and math.abs(meshSpawns[1].Z - f10.anchor.Z) < 0.001,
   'cluster not placed at the first unrotated offset around its own anchor')
local b10 = h10.bindings('face-a')
assert(b10.facing ~= 'none', 'bindings lack facing evidence')
local e10 = h10.slots['face-a'].displayActors[1]
assert(e10.scale ~= 'none' and e10.actor.Scale3D and e10.actor.Scale3D.X == 8,
       'display rig not scaled for the silhouette floor: ' .. tostring(e10.scale))
assert(b10.capturePlacement == 'k2' and b10.captureLoc ~= 'nil',
       'capture placement not proven through the K2_ surface: ' .. tostring(b10.capturePlacement))
assert(b10.registered == 'true',
       'display root registration not proven: ' .. tostring(b10.registered))
h10.release('face-a')

meshSpawns = {}
stubFacing = nil
stubFacingEcho = true -- spawn rotation honored: read-back matches the request
local h10b = Host.new()
assert(h10b.create_preview('face-b') == true)
local f10b = h10b.slots['face-b'].frame
assert(f10b.facingSource:find('^spawn:') == 1,
       'honored spawn rotation misreported: ' .. tostring(f10b.facingSource))
h10b.release('face-b')
stubFacingEcho = nil

-- 11. The post-destroy diagnostic must survive an armed SetLifeSpan: the
-- lifespan read-back is append-order (integer keys), which C.json rejects;
-- encoding it threw out of release() before the snapshot landed on the host
-- (run 50649077088: releaseErrors carried the JSON error, no diag recorded).
-- Cross-verb reuse needs name re-resolution: held proxies go stale even when
-- IsValid reports true (run 365f33d). Registry-backed StaticFindObject proves
-- adoption through resolved proxies; turning resolution off proves the discard
-- path spawns fresh instead of trusting stale bundles.
local registry12 = {}
local n12 = 0
local savedSFO12 = StaticFindObject
local resolveOn = true
StaticFindObject = function(path)
    if registry12[path] then
        if resolveOn then return registry12[path] end
        return nil
    end
    return savedSFO12(path)
end
local savedSpawn11 = world.SpawnActor
world.SpawnActor = function(_, class, loc, rot)
    n12 = n12 + 1
    if class ~= meshActorClass then
        local nm = 's11-cap-' .. n12
        local capStub = stub(nm, { SceneCaptureComponent2D = makeCaptureComp(),
                                        K2_DestroyActor = function() end })
        registry12[nm] = capStub
        return capStub
    end
    local nm = 's11-mesh-' .. n12
    local actor = meshActorStub(loc)
    actor.GetFullName = function() return nm end
    registry12[nm] = actor
    -- Inert direct destroy, as on this build: only the lifespan surface remains.
    actor.K2_DestroyActor = function() end
    actor.SetLifeSpan = function(self, s) self.LifeSpan = s end
    return actor
end
local h11 = Host.new()
assert(h11.create_preview('life-a') == true)
assert(h11.render3d({ slot = 'life-a', specimen = { gem = 'Ruby' } }) == true)
local ok11, res11 = pcall(function() return h11.release('life-a') end)
assert(ok11, 'release threw on scheduled lifespans: '..tostring(res11))
assert(h11.lastReleaseDiag ~= nil, 'post-destroy diagnostic missing after armed lifespan')
assert(tostring(h11.lastReleaseDiag.lifespanReadbacks) ~= '',
       'lifespan read-back not recorded in diagnostic')
world.SpawnActor = savedSpawn11

-- 12. Destroy surfaces are inert on this build (run 50653198981: all four
-- callable, zero flags afterwards), so release retains surviving geometry as a
-- reusable rig instead of leaking: a later host adopts the rig with ZERO new
-- actors, and the hide read-back proves whether the retained rig stays hidden.
local savedSpawn12 = world.SpawnActor
world.SpawnActor = function(_, class, loc, rot)
    n12 = n12 + 1
    if class ~= meshActorClass then
        local nm = 'ci-cap-' .. n12
        local capStub = stub(nm, { SceneCaptureComponent2D = makeCaptureComp() })
        registry12[nm] = capStub
        return capStub
    end
    local nm = 'ci-mesh-' .. n12
    local actor = meshActorStub(loc)
    actor.GetFullName = function() return nm end
    registry12[nm] = actor
    actor.K2_DestroyActor = function() end
    return actor
end
local h12 = Host.new()
assert(h12.create_preview('pool-a') == true)
assert(h12.render3d({ slot = 'pool-a', specimen = { gem = 'Ruby' } }) == true)
local rel12 = h12.release('pool-a')
assert(rel12 == nil, 'pooled-and-hidden release must not report survivors: ' .. tostring(rel12))
assert(h12.lastReleaseDiag ~= nil and h12.lastReleaseDiag.hiddenReadback == 'proven',
       'hide read-back missing: ' .. tostring(h12.lastReleaseDiag and h12.lastReleaseDiag.hiddenReadback))
-- Resolver ON: the pooled bundle re-resolves by name; displays are adopted
-- whole while the capture is respawned per claim (Phase 1C confirmed fix: a
-- pooled capture component held across verbs no-ops CaptureScene).
local compsBefore = #displayComps
local capBefore = #captures
local h12b = Host.new()
assert(h12b.create_preview('pool-b') == true)
assert(h12b.render3d({ slot = 'pool-b', specimen = { gem = 'Amethyst' } }) == true)
assert(#displayComps == compsBefore,
       'name-resolved adoption spawned new display actors: ' .. #displayComps)
assert(#captures == capBefore + 1,
       'name-resolved adoption must respawn only the capture: ' .. #captures)
local b12 = h12b.bindings('pool-b')
assert(b12 and b12.actors == 12 and b12.meshActors == 12
       and b12.material == 'MI_Amethyst',
       'adopted rig bindings wrong: ' .. tostring(b12))
-- Resolver OFF: stale bundles are discarded and fresh geometry spawns instead.
h12b.release('pool-b')
resolveOn = false
local h12c = Host.new()
assert(h12c.create_preview('pool-c') == true)
assert(h12c.render3d({ slot = 'pool-c', specimen = { gem = 'Amethyst' } }) == true)
assert(#displayComps == compsBefore + 12,
       'discard path must spawn fresh displays: ' .. #displayComps)
assert(#captures == capBefore + 2,
       'discard path must spawn a fresh capture on top of the pooled respawn: ' .. #captures)
StaticFindObject = savedSFO12
world.SpawnActor = savedSpawn12

print('Native render host contract, degradation, specimen-specific rendering and pipeline integration passed')