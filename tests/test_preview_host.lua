-- Native render host contract: dedicated per-slot capture resources, honest
-- degradation, specimen-specific rendering, and pipeline integration. Pure Lua
-- with a stubbed UE4SS render surface; no game runtime required.
local C = require('ale_core')

-- Stub UE4SS objects carry IsValid/GetFullName like the real remote objects.
local function stub(name, fields)
    fields = fields or {}
    fields.IsValid = function() return true end
    fields.GetFullName = function() return name end
    return fields
end

-- Rendering library: CreateRenderTarget2D returns a target that records its
-- clear colour so specimen-specific tinting can be asserted.
local targets = {}
local lib = stub('KismetRenderingLibrary', {
    CreateRenderTarget2D = function(_, ctx, w, h, fmt, clear, srgb)
        local rt = stub('TextureRenderTarget2D', {
            SizeX = w, SizeY = h, ClearColor = clear,
            SetClearColor = function(self, colour) self.ClearColor = colour end
        })
        targets[#targets + 1] = rt
        return rt
    end
})

-- World spawns a dedicated capture actor; the actor adds a scene-capture
-- component that records its bound target and captures.
local captures = {}
local world = stub('World', {
    SpawnActor = function(_, class, loc, rot)
        local actor = stub('SceneCapture2D', {
            AddComponentByClass = function(self, cls, a, b, c)
                local comp = stub('SceneCaptureComponent2D', {
                    TextureTarget = nil,
                    CaptureScene = function(self) self.captured = (self.captured or 0) + 1 end,
                    SetActorEyesViewPoint = function() end
                })
                captures[#captures + 1] = comp
                return comp
            end,
            SetActorLocation = function(self, loc) self.lastLocation = loc end,
            K2_DestroyActor = function() end
        })
        return actor
    end
})

local captureClass = stub('SceneCaptureComponent2D class')

-- Engine surface: only the rendering library and capture class resolve.
function StaticFindObject(path)
    if path:find('KismetRenderingLibrary', 1, true) then return lib end
    if path:find('SceneCaptureComponent2D', 1, true) then return captureClass end
    return nil
end
UEHelpers = { GetWorld = function() return world end }

local Host = require('ale_preview_host')

-- 1. Dedicated resources are created per slot and are mod-owned.
local h = Host.new()
assert(h.create_preview('slot-a') == true, 'create_preview failed')
assert(#targets == 1 and #captures == 1, 'native resources not created')
assert(targets[1].SizeX == 256 and targets[1].SizeY == 256, 'target size wrong')

-- 2. render3d renders the specimen and tints the dedicated target with its colour.
local cmd = { slot = 'slot-a', camera = { position = {x=0,y=0,z=4}, target = {x=0,y=0,z=0} },
              specimen = { gem = 'Amethyst', color = { R = 0.5, G = 0.1, B = 0.9 } } }
assert(h.render3d(cmd) == true, 'render3d failed')
assert(captures[1].captured == 1, 'scene not captured')
assert(targets[1].ClearColor.R == 0.5 and targets[1].ClearColor.G == 0.1, 'specimen colour not applied')
-- Lowercase pipeline camera descriptors are normalised to the uppercase
-- X/Y/Z FVector fields UE4SS expects before the native call.
local placed = h.slots['slot-a'].captureActor.lastLocation
assert(placed and placed.X == 0 and placed.Z == 4 and placed.x == nil, 'camera vector not normalised')

-- 3. Specimen-specific: a second specimen produces a different clear colour.
assert(h.create_preview('slot-b') == true, 'second slot failed')
assert(h.render3d({ slot = 'slot-b', specimen = { gem = 'Ruby', color = { R = 0.9, G = 0.1, B = 0.1 } } }) == true)
assert(targets[2].ClearColor.R == 0.9 and targets[1].ClearColor.R == 0.5, 'specimens not distinguishable')

-- 4. Honest degradation: a missing capability returns nil + a recorded reason.
local h2 = Host.new()
StaticFindObject = function() return nil end
local ok, reason = h2.create_preview('no-cap')
assert(ok == nil and type(reason) == 'string' and reason ~= '', 'missing capability not reported honestly')
StaticFindObject = function(path)
    if path:find('KismetRenderingLibrary', 1, true) then return lib end
    if path:find('SceneCaptureComponent2D', 1, true) then return captureClass end
    return nil
end

-- 5. Pipeline integration: the host drives draw3d commands to hostRendered.
local P = require('ale_preview')
local pipe = P.new({ maxSlots = 4 })
local h3 = Host.new()
assert(pipe.attach(h3) == true, 'attach failed')
assert(pipe.claim('gem-x', '/Game/AGCMC/Items/SM_Amethyst', { gem = 'Amethyst', color = { R = 1, G = 0, B = 0 } }) == true)
local r = pipe.render3d('gem-x')
assert(r.command == 'draw3d' and r.hostRendered == true, 'pipeline did not render through host')
assert(r.hostError == nil, 'unexpected host error: ' .. tostring(r.hostError))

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
-- 6c. Camera placement failures are recorded honestly and never abort the capture.
local h4 = Host.new()
assert(h4.create_preview('slot-c') == true)
h4.slots['slot-c'].captureActor.SetActorLocation = function() error('loc boom') end
assert(h4.render3d({ slot = 'slot-c', camera = { position = {x=0,y=0,z=4}, target = {x=0,y=0,z=0} },
                    specimen = { gem = 'Emerald' } }) == true, 'placement failure must not abort the capture')
assert(h4.slots['slot-c'].placementError and h4.slots['slot-c'].placementError:find('loc boom'),
       'placement failure not recorded: ' .. tostring(h4.slots['slot-c'].placementError))

-- 6d. Tint fallback: when the setter is absent, the property assignment tints.
local libNoSetter = stub('KismetRenderingLibraryNoSetter', {
    CreateRenderTarget2D = function(_, ctx, w, h, fmt, clear, srgb)
        return stub('TextureRenderTarget2D', { SizeX = w, SizeY = h, ClearColor = clear })
    end
})
StaticFindObject = function(path)
    if path:find('KismetRenderingLibrary', 1, true) then return libNoSetter end
    if path:find('SceneCaptureComponent2D', 1, true) then return captureClass end
    return nil
end
local h5 = Host.new()
assert(h5.create_preview('slot-d') == true, 'fallback-slot creation failed')
local rt5 = h5.slots['slot-d'].renderTarget
assert(rt5.SetClearColor == nil, 'stub unexpectedly has a setter')
assert(h5.render3d({ slot = 'slot-d', specimen = { gem = 'Opal', color = { R = 0.2, G = 0.9, B = 0.4 } } }) == true,
       'property-assignment tint failed')
assert(rt5.ClearColor.R == 0.2 and rt5.ClearColor.G == 0.9, 'fallback tint not applied')

-- 6e. Tint absence degrades honestly: no setter and a read-only target.
local rtNoTint = stub('TextureRenderTarget2DReadOnly', { SizeX = 256, SizeY = 256 })
setmetatable(rtNoTint, { __newindex = function() error('read-only target') end })
local libNoTint = stub('KismetRenderingLibraryNoTint', {
    CreateRenderTarget2D = function() return rtNoTint end
})
StaticFindObject = function(path)
    if path:find('KismetRenderingLibrary', 1, true) then return libNoTint end
    if path:find('SceneCaptureComponent2D', 1, true) then return captureClass end
    return nil
end
local h6 = Host.new()
assert(h6.create_preview('slot-e') == true, 'untintable-slot creation failed')
local ok6, reason6 = h6.render3d({ slot = 'slot-e', specimen = { gem = 'Onyx' } })
assert(ok6 == nil and reason6:find('specimen tint unavailable'),
       'tint absence not reported honestly: ' .. tostring(reason6))

-- Restore the standard engine surface.
StaticFindObject = function(path)
    if path:find('KismetRenderingLibrary', 1, true) then return lib end
    if path:find('SceneCaptureComponent2D', 1, true) then return captureClass end
    return nil
end

-- 7. Release is idempotent and never leaks.
h.release('slot-a')
h.release('slot-a')

print('Native render host contract, degradation, specimen-specific rendering and pipeline integration passed')