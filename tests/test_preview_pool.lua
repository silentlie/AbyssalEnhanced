-- Preview pool lifecycle contract: freshly spawned actors versus pooled
-- actors, material read-back immediately after binding and after reuse,
-- component registration / transform / lighting proof, render-target binding
-- identity, cleanup evidence and bounded actor pooling. Pure Lua with a
-- stubbed UE4SS surface; no game runtime required. Stub fidelity: destroy
-- surfaces are inert exactly as on this build (callable, zero destruction
-- flags), so release must retain-and-hide rather than trust its destroys.
local C = require('ale_core')

local function stub(name, fields)
    fields = fields or {}
    fields.IsValid = function() return true end
    fields.GetFullName = function() return name end
    return fields
end

-- Spawn accounting: every actor the world creates is logged by kind so the
-- fresh-vs-pooled comparison counts real spawns instead of host claims. The
-- registry backs StaticFindObject name re-resolution for pooled adoption.
local spawnLog = {}
local registry = {}
local targets = {}
local destroyAttempts = 0
local registerCalls = 0
local unregisteredRoots = false
-- Held proxies go stale across verbs on this engine (IsValid false or methods
-- raise); StaticFindObject name resolution returns a fresh valid wrapper. The
-- flag makes the stub faithful so adoption-by-name is proven by test.
local staleHeld = false

local function heldProxy(nm, actor)
    local held = setmetatable({ GetFullName = function() return nm end }, { __index = actor })
    -- Staleness is cross-verb: a proxy held since an earlier verb goes stale,
    -- but a proxy spawned inside the CURRENT verb is valid even while the flag
    -- is on (native runs 50838124986/50841168849 render through fresh spawns).
    local createdWhileStale = staleHeld
    held.IsValid = function() return not staleHeld or createdWhileStale end
    return held
end

local meshActorClass = stub('StaticMeshActor class')
local captureActorClass = stub('SceneCapture2D class')
local lightClass = stub('PointLight class')
local meshCompClass = stub('StaticMeshComponent class')

local lib = stub('KismetRenderingLibrary', {
    CreateRenderTarget2D = function(_, ctx, w, h, fmt, clear, mips, uavs)
        local rt = stub('TextureRenderTarget2D', {
            SizeX = w, SizeY = h, ClearColor = clear,
            UpdateResource = function(self) self.updates = (self.updates or 0) + 1 end
        })
        targets[#targets + 1] = rt
        return rt
    end
})

local function makeMeshComp()
    local comp = stub('StaticMeshComponent', {
        SetStaticMesh = function(self, m) self.mesh = m; self.StaticMesh = m end,
        GetStaticMesh = function(self) return self.mesh end,
        SetMaterial = function(self, i, m) self.material = m end,
        GetMaterial = function(self, i) return self.material end,
        IsRegistered = function(self) return self.registered == true end,
        RegisterComponent = function(self)
            registerCalls = registerCalls + 1
            self.registered = true
            return true
        end
    })
    return comp
end

-- The K2_ destroy surface is callable but inert on this build: it counts the
-- attempt and changes nothing, so release must fall back to retain-and-hide.
local function inertDestroy() destroyAttempts = destroyAttempts + 1 end

local spawnN = 0
local function meshActor(loc)
    spawnN = spawnN + 1
    local nm = 'pm-mesh-' .. spawnN
    local comp = makeMeshComp()
    comp.registered = not unregisteredRoots
    local actor = stub(nm, {
        StaticMeshComponent = comp,
        K2_SetActorScale3D = function(self, v) self.scaleVec = { X = v.X, Y = v.Y, Z = v.Z } end,
        K2_GetActorScale3D = function(self) return self.scaleVec end,
        K2_DestroyActor = inertDestroy
    })
    -- Positions are reflected as IsValid-carrying vectors, as on the engine.
    actor.GetActorLocation = function()
        local v = { X = loc.X, Y = loc.Y, Z = loc.Z }
        v.IsValid = function() return true end
        return v
    end
    registry[nm] = actor
    return heldProxy(nm, actor)
end

local function captureActor(vantage, rot)
    spawnN = spawnN + 1
    local nm = 'pm-cap-' .. spawnN
    local pos = nil
    -- Component carries its own unique name and registry entry so adoption can
    -- resolve the component directly when the actor route is purged.
    local comp = stub(nm .. '.SceneCaptureComponent2D', {
        TextureTarget = nil,
        CaptureScene = function(self) self.captured = (self.captured or 0) + 1 end
    })
    registry[comp:GetFullName()] = comp
    local actor = stub(nm, {
        SceneCaptureComponent2D = comp,
        K2_SetActorLocation = function(self, v) pos = { X = v.X, Y = v.Y, Z = v.Z } end,
        K2_GetActorLocation = function() return pos end,
        K2_DestroyActor = inertDestroy
    })
    -- Spawn rotation honored: the facing probe reads it back from the property.
    actor.ControlRotation = { Pitch = 0, Yaw = (rot and rot.Yaw) or 0, Roll = 0 }
    registry[nm] = actor
    return heldProxy(nm, actor)
end

local function lightActor()
    spawnN = spawnN + 1
    local nm = 'pm-light-' .. spawnN
    local pos = nil
    local actor = stub(nm, {
        K2_SetActorLocation = function(self, v) pos = { X = v.X, Y = v.Y, Z = v.Z } end,
        K2_GetActorLocation = function() return pos end,
        K2_DestroyActor = inertDestroy
    })
    registry[nm] = actor
    return heldProxy(nm, actor)
end

local world = stub('World', {
    SpawnActor = function(_, class, loc, rot)
        local actor
        if class == meshActorClass then
            spawnLog[#spawnLog + 1] = { kind = 'mesh', loc = loc }
            actor = meshActor(loc)
        elseif class == lightClass then
            spawnLog[#spawnLog + 1] = { kind = 'light', loc = loc }
            actor = lightActor()
        else
            spawnLog[#spawnLog + 1] = { kind = 'capture', loc = loc, rot = rot }
            actor = captureActor(loc, rot)
        end
        spawnLog[#spawnLog].actor = actor
        return actor
    end
})

-- Engine surface: rendering library, the three spawnable classes, cut mesh and
-- per-mineral material instances. Nothing else resolves; unshipped specimens
-- degrade honestly instead of silently binding.
local knownMaterials = { Amethyst = true, Ruby = true, Sapphire = true }
local cutMesh = stub('SM_Cut_RoundBrilliant')
StaticFindObject = function(path)
    if registry[path] then return registry[path] end
    if path:find('KismetRenderingLibrary', 1, true) then return lib end
    if path == '/Script/Engine.StaticMeshActor' then return meshActorClass end
    if path == '/Script/Engine.SceneCapture2D' then return captureActorClass end
    if path:find('/Script/Engine.PointLight', 1, true) then return lightClass end
    if path:find('/Script/Engine.StaticMeshComponent', 1, true) then return meshCompClass end
    local mi = path:match('^/Game/AGCMC/OreAndGem/Material/(MI_[%w%-_]+)%.')
    if mi and knownMaterials[mi:sub(4)] then return stub(mi) end
    if path:find('SM_Cut_RoundBrilliant', 1, true) then return cutMesh end
    return nil
end
UEHelpers = { GetWorld = function() return world end }

local Host = require('ale_preview_host')

-- Production DISPLAY_OFFSETS mirrored here so placement is proven against the
-- contract, not against whatever the host happens to do.
local OFFSETS = {
    { X = 16, Y = 0, Z = 0 }, { X = -16, Y = 0, Z = 0 },
    { X = 64, Y = 0, Z = 0 }, { X = -64, Y = 0, Z = 0 },
    { X = 256, Y = 0, Z = 0 }, { X = -256, Y = 0, Z = 0 },
    { X = 0, Y = 16, Z = 0 }, { X = 0, Y = -16, Z = 0 },
    { X = 0, Y = 64, Z = 0 }, { X = 0, Y = -64, Z = 0 },
    { X = 0, Y = 0, Z = 16 }, { X = 0, Y = 0, Z = -16 }
}

local function counts()
    local c = { capture = 0, mesh = 0, light = 0 }
    for _, e in ipairs(spawnLog) do c[e.kind] = c[e.kind] + 1 end
    return c
end

-- 1. Fresh spawn: one capture at claim; the twelve display actors and the
-- light spawn lazily on first render; that render captures once and pushes
-- the bound target once; the material read-back immediately after binding
-- proves the specimen's own instance actually stuck on the component.
local h1 = Host.new()
assert(h1.create_preview('fresh') == true, 'fresh create failed')
local c0 = counts()
assert(c0.capture == 1 and c0.mesh == 0 and c0.light == 0,
       'claim must spawn only the capture (displays are lazy): ' .. C.json(counts()))
local slot = h1.slots['fresh']
local comp, rt = slot.capture, slot.renderTarget
local ok1, err1 = h1.render3d({ slot = 'fresh', specimen = { gem = 'Amethyst' } })
assert(ok1 == true, 'fresh render failed: ' .. tostring(err1))
local c1 = counts()
assert(c1.capture == 1 and c1.mesh == 12 and c1.light == 1,
       'first render did not spawn capture + 12 displays + light: ' .. C.json(counts()))
assert(comp.captured == 1 and rt.updates == 1,
       'render did not capture exactly once and push the bound target once')
local b1 = h1.bindings('fresh')
assert(b1.material == 'MI_Amethyst',
       'material read-back immediately after bind wrong: ' .. tostring(b1.material))
assert(b1.mesh == 'SM_Cut_RoundBrilliant' and b1.meshActors == 12,
       'mesh read-back after bind incomplete: ' .. tostring(b1.mesh))
-- Render-target binding identity: the capture renders into the slot's OWN
-- dedicated target, never the game's shared one.
assert(slot.capture.TextureTarget == rt, 'capture not bound to the slot render target')
assert(rt.SizeX == 256 and rt.SizeY == 256, 'target size wrong')

-- 2. Transforms, lighting and registration: every display actor stands at its
-- own unrotated offset around the slot anchor, the rig is scaled through the
-- K2_ surface, and a root that spawns unregistered is recovered by an explicit
-- RegisterComponent before it can miss the capture scene.
local frame = slot.frame
local meshEntries = {}
for _, e in ipairs(spawnLog) do if e.kind == 'mesh' then meshEntries[#meshEntries + 1] = e end end
assert(#meshEntries == 12, 'display spawn log incomplete')
for i, off in ipairs(OFFSETS) do
    local l = meshEntries[i].loc
    assert(math.abs(l.X - (frame.anchor.X + off.X)) < 1e-6
       and math.abs(l.Y - (frame.anchor.Y + off.Y)) < 1e-6
       and math.abs(l.Z - (frame.anchor.Z + off.Z)) < 1e-6,
       'display ' .. i .. ' not placed at its anchor+offset')
end
local entry = slot.displayActors[1]
assert(entry.scale == 'k2' and entry.actor:K2_GetActorScale3D().X == 8,
       'display scale not proven through the K2_ surface: ' .. tostring(entry.scale))
assert(b1.registered == 'true', 'display root registration not proven: ' .. tostring(b1.registered))
-- Lighting: the mod-owned point light sits above the cluster centre, placed
-- through the same proven K2_ surface as the capture.
assert(frame.lightPlacement == 'k2', 'light placement unproven: ' .. tostring(frame.lightPlacement))
assert(b1.light == 'present', 'display light missing from bindings read-back')
assert(math.abs(frame.lightLoc.Z - (frame.anchor.Z + 48)) < 1e-6,
       'light not above the display cluster')
local expectedOwner = string.format('%.0f,%.0f,%.0f',
    frame.anchor.X + OFFSETS[1].X, frame.anchor.Y + OFFSETS[1].Y, frame.anchor.Z + OFFSETS[1].Z)
assert(b1.ownerLoc == expectedOwner,
       'owner location read-back wrong: ' .. tostring(b1.ownerLoc) .. ' expected ' .. expectedOwner)

unregisteredRoots = true
local h2 = Host.new()
assert(h2.create_preview('reg') == true, 'registration-fallback host create failed')
assert(h2.render3d({ slot = 'reg', specimen = { gem = 'Amethyst' } }) == true,
       'registration-fallback render failed')
local b2 = h2.bindings('reg')
assert(b2.registered == 'true' and registerCalls == 12,
       'unregistered root not recovered by RegisterComponent: registered='
           .. tostring(b2.registered) .. ' calls=' .. registerCalls)
unregisteredRoots = false
assert(h2.release('reg') == nil, 'registration-host release reported survivors')

-- 3. Cleanup evidence: release destroys per handle (inert here), retains and
-- hides the surviving rig, records its diagnostic unconditionally, and is
-- idempotent; a second release changes nothing.
local attemptsBefore = destroyAttempts
local rel1 = h1.release('fresh')
assert(rel1 == nil, 'pooled-and-hidden release must not report survivors: ' .. tostring(rel1))
assert(destroyAttempts - attemptsBefore == 14,
       'every owned actor (capture + 12 displays + light) must carry a destroy attempt')
assert(h1.lastReleaseDiag ~= nil and h1.lastReleaseDiag.id == 'fresh'
       and h1.lastReleaseDiag.hiddenReadback == 'proven',
       'cleanup diagnostic missing: ' .. tostring(h1.lastReleaseDiag))
-- Retained actors: displays and light stay hidden between claims, but the
-- capture actor stays VISIBLE — hiding it deactivates its SceneCapture
-- component on this build (run 50792515076: flat-black RT exports).
for i = 1, #spawnLog do
    -- Unwritten bHidden reads as visible: the pooled capture is never hidden
    -- now, so its flag stays untouched. (No `and/or` ternary: it would
    -- collapse to true for the capture branch.)
    local want = true
    if spawnLog[i].kind == 'capture' then want = false end
    assert((spawnLog[i].actor.bHidden or false) == want,
           'retained actor ' .. i .. ' (' .. tostring(spawnLog[i].kind)
               .. ') hidden state wrong after release')
end
assert(h1.stats().live == 0 and h1.stats().pooled == 2,
       'pool state wrong after two releases: live=' .. h1.stats().live
           .. ' pooled=' .. h1.stats().pooled)
assert(h1.release('fresh') == nil, 'double release must be a silent no-op')
assert(destroyAttempts == attemptsBefore + 14, 'double release re-attempted destroys')

-- 4. Freshly spawned versus pooled actors: the next claim adopts a retained
-- rig with ZERO new spawns, un-hides it, and its read-backs match the fresh
-- spawn's proof fields; the material read-back AFTER reuse proves the reused
-- geometry carries the new specimen, and a selection change re-binds in place.
local before = counts()
local h3 = Host.new()
assert(h3.create_preview('adopt') == true, 'pooled adoption create failed')
local after = counts()
-- Phase 1C confirmed fix: a pooled capture component held across verbs no-ops
-- CaptureScene, so pooled claims respawn ONLY the capture; displays and light
-- are still adopted with zero respawns.
assert(after.capture == before.capture + 1 and after.mesh == before.mesh and after.light == before.light,
       'pooled adoption must respawn only the capture: ' .. C.json(counts()))
local slot3 = h3.slots['adopt']
assert(slot3.captureActor.bHidden == false and slot3.displayLight.bHidden == false,
       'adopted rig not un-hidden on adoption')
for _, e in ipairs(slot3.displayActors) do
    assert(e.actor.bHidden == false, 'adopted display left hidden')
end
assert(h3.render3d({ slot = 'adopt', specimen = { gem = 'Ruby' } }) == true,
       'render on adopted rig failed')
local b3 = h3.bindings('adopt')
assert(b3.material == 'MI_Ruby',
       'material read-back after reuse wrong: ' .. tostring(b3.material))
assert(b3.actors == 12 and b3.meshActors == 12 and b3.mesh == 'SM_Cut_RoundBrilliant'
       and b3.registered == 'true' and b3.scale == 'k2',
       'reused geometry lost its proof fields: ' .. tostring(b3.material))
local rt3 = slot3.renderTarget
assert(h3.render3d({ slot = 'adopt', specimen = { gem = 'Sapphire' } }) == true,
       'selection change on adopted rig failed')
assert(h3.bindings('adopt').material == 'MI_Sapphire', 'selection change not re-bound')
assert(slot3.renderTarget == rt3, 'selection change replaced the render target')
assert(counts().mesh == before.mesh, 'reuse must not respawn display geometry')

-- 5. Render-target pipeline independence: every render captures exactly once
-- on the component bound to the slot's own target and pushes that target once;
-- two specimens flow through the same RT without replacing it.
local comp3, rt3b = slot3.capture, slot3.renderTarget
local capBefore, updBefore = comp3.captured or 0, rt3b.updates or 0
assert(h3.render3d({ slot = 'adopt', specimen = { gem = 'Amethyst' } }) == true)
assert(comp3.captured == capBefore + 1,
       'each render must capture exactly once on the bound component')
assert(rt3b.updates == updBefore + 1,
       'each render must push the bound target exactly once')
assert(slot3.capture.TextureTarget == rt3b, 'capture drifted from the slot render target')

-- 6. Bounded actor pooling: repeated claim/release cycles adopt the retained
-- rigs forever — three full cycles add ZERO actors beyond the first rig's
-- worth, and the pool size never drifts. Unknown and already-released slots
-- are silent no-ops.
assert(h3.release('adopt') == nil, 'cycle host release reported survivors')
local base = counts()
assert(h3.stats().pooled == 2, 'pool must hold both retained rigs before cycling')
local gems = { 'Amethyst', 'Ruby', 'Sapphire' }
for cycle = 1, 3 do
    local hh = Host.new()
    local pre = counts()
    local sp0 = hh.stats().rigSpawns
    assert(hh.create_preview('cyc-' .. cycle) == true, 'cycle ' .. cycle .. ' create failed')
    local post = counts()
    assert(post.mesh == pre.mesh and post.light == pre.light and post.capture == pre.capture + 1,
           'cycle ' .. cycle .. ' must respawn only the capture from the pool')
    assert(hh.render3d({ slot = 'cyc-' .. cycle, specimen = { gem = gems[cycle] } }) == true,
           'cycle ' .. cycle .. ' render failed')
    assert(hh.release('cyc-' .. cycle) == nil, 'cycle ' .. cycle .. ' release reported survivors')
    assert(hh.stats().rigSpawns == sp0 + 1,
           'cycle ' .. cycle .. ' spawn tally must grow by exactly the capture respawn: ' .. hh.stats().rigSpawns)
    local fin = counts()
    assert(fin.mesh == base.mesh and fin.light == base.light and fin.capture == base.capture + cycle,
           'actor growth across pooling cycles must stay at the documented per-claim capture respawn: ' .. C.json(counts()))
    assert(hh.stats().pooled == 2 and hh.stats().live == 0,
           'pool drifted during cycling: pooled=' .. hh.stats().pooled)
end

-- 7. Stale held-proxy adoption: when held capture/light proxies go stale across
-- verbs, displays and light re-resolve by stored name with ZERO respawns, while
-- the capture is respawned per claim (Phase 1C confirmed fix: a pooled capture
-- component held across verbs no-ops CaptureScene). The session spawn tally
-- grows by exactly one capture per claim (world scans are noisy under GC; the
-- counter is not).
staleHeld = true
local h5 = Host.new()
local spPre = h5.stats().rigSpawns
local pre5 = counts()
local okStale, errStale = h5.create_preview('stale')
assert(okStale == true, 'stale-adoption create failed: ' .. tostring(errStale) .. ' poolN=' .. tostring(h5.stats().pooled) .. ' lastPop=' .. tostring(h5.lastPop and h5.lastPop.reject))
assert(counts().mesh == pre5.mesh and counts().capture == pre5.capture + 1 and counts().light == pre5.light,
       'stale adoption must respawn only the capture: ' .. C.json(counts()))
assert(h5.render3d({ slot = 'stale', specimen = { gem = 'Amethyst' } }) == true,
       'stale-adoption render failed')
assert(h5.bindings('stale').material == 'MI_Amethyst',
       'stale adoption lost the specimen bind: ' .. tostring(h5.bindings('stale').material))
assert(h5.stats().rigSpawns == spPre + 1,
       'stale adoption spawn tally must grow by exactly the capture respawn: ' .. h5.stats().rigSpawns)
staleHeld = false
assert(h5.release('stale') == nil, 'stale-adoption release reported survivors')

-- 8. Purged capture-actor route: when the pooled capture ACTOR name is gone
-- from the world but its component name still resolves, adoption ignores the
-- stale capture entirely and respawns a fresh capture for the claim (source
-- 'owned'); displays and light still re-resolve by name with zero respawns.
for k in pairs(registry) do
    if k:match('^pm%-cap%-%d+$') then registry[k] = nil end
end
staleHeld = true
local h6 = Host.new()
local spPre6 = h6.stats().rigSpawns
local pre6 = counts()
assert(h6.create_preview('purged') == true, 'purged-capture create failed')
assert(counts().mesh == pre6.mesh and counts().capture == pre6.capture + 1 and counts().light == pre6.light,
       'purged-capture adoption must respawn only the capture: ' .. C.json(counts()))
assert(h6.slots['purged'].captureSource == 'owned',
       'purged-capture attach source was ' .. tostring(h6.slots['purged'].captureSource))
assert(h6.render3d({ slot = 'purged', specimen = { gem = 'Ruby' } }) == true, 'purged-capture render failed')
assert(h6.bindings('purged').material == 'MI_Ruby', 'purged-capture lost the specimen bind')
assert(h6.stats().rigSpawns == spPre6 + 1, 'purged-capture spawn tally must grow by exactly the capture respawn')
staleHeld = false
assert(h6.release('purged') == nil, 'purged-capture release reported survivors')
local h4 = Host.new()
assert(h4.release('ghost') == nil, 'unknown slot release must be a silent no-op')
assert(h4.release('cyc-3') == nil and h4.stats().pooled == 2, 'double release re-pooled')

-- 9. Phase 1C isolation switch: disabling pooling stops adoption (every claim
-- spawns a fresh rig and retained actors stay unregistered), while re-enabling
-- restores pooled reuse from rigs retained before the switch was turned off.
local h7 = Host.new()
h7.setPoolingEnabled(false)
assert(h7.stats().poolingEnabled == false, 'stats must report pooling disabled')
local pre7 = counts()
local sp7 = h7.stats().rigSpawns
assert(h7.create_preview('nopool') == true, 'claim with pooling disabled failed')
assert(counts().capture == pre7.capture + 1,
       'disabled pooling must spawn a fresh capture instead of adopting: ' .. C.json(counts()))
assert(h7.render3d({ slot = 'nopool', specimen = { gem = 'Amethyst' } }) == true,
       'disabled-pooling render failed')
assert(counts().mesh == pre7.mesh + 12 and counts().light == pre7.light + 1,
       'disabled pooling must spawn fresh displays and light: ' .. C.json(counts()))
h7.release('nopool')
assert(h7.stats().pooled == 2, 'disabled pooling must not register retained rigs: pooled=' .. h7.stats().pooled)
assert(h7.stats().rigSpawns > sp7, 'disabled pooling must count its fresh spawns')
h7.setPoolingEnabled(true)
assert(h7.stats().poolingEnabled == true, 'stats must report pooling re-enabled')
local h8 = Host.new()
local pre8 = counts()
assert(h8.create_preview('readopt') == true, 'claim after re-enabling failed')
assert(counts().capture == pre8.capture + 1 and counts().mesh == pre8.mesh,
       're-enabled pooling must respawn only the capture from retained rigs: ' .. C.json(counts()))
h8.release('readopt')

print('Preview pool lifecycle contract passed: fresh-vs-pooled parity, material read-back after bind and reuse, registration/transform/lighting proof, RT binding identity, cleanup, bounded pooling and the Phase 1C isolation switch')