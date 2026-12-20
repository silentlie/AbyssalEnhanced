-- Private rendering pipeline: mod-owned preview slots for item previews.
-- Never binds to the game's shared render target: the RT_ShowItem lead from the
-- native resource audit is unverified (producer and update lifecycle unknown),
-- so this pipeline owns its own slots instead. Locked, empty, unmatched and
-- unavailable selections render explicit placeholders; a missing or failing
-- native capability degrades the slot to 'unavailable' with a recorded reason
-- instead of guessing. Read-only with respect to the game; no gameplay state
-- is written and nothing is inferred.
local C=require('ale_core')
local M={}

local function token(s)
    return type(s)=='string' and s:match('^[%w%-_]+$')~=nil and #s<=64
end

local PLACEHOLDERS={
    locked='Preview locked; no render.',
    empty='Preview empty; no render.',
    unmatched='Preview unmatched; no render.',
    unavailable='Preview renderer unavailable.',
    missing_slot='No preview registered for this slot.'
}

function M.new(limits)
    limits=limits or {}
    local maxSlots=limits.maxSlots or 32
    local slots={}
    local order=C.array()
    local dropped=0
    local host=nil
    local P={}
    local function count(state)
        local n=0
        for _,id in ipairs(order) do local s=slots[id]; if s.state==state then n=n+1 end end
        return n
    end
    -- Host contract: create_preview(id) returns non-nil on success. Every host
    -- call is pcall-wrapped; failure degrades the slot, never the pipeline.
    local function attemptNative(id,s)
        if not host or not host.create_preview then return nil,'capability missing' end
        local v,err=C.try(function() return host.create_preview(id) end)
        if v==nil then return nil,err or 'native preview creation failed' end
        return true
    end
    -- Dedicated, mod-owned camera and render target per slot. These are never
    -- the game's shared preview resources (the RT_ShowItem lead stays unbound);
    -- every slot owns its own camera and target, allocated once on first claim.
    local function makeCamera()
        return {owner='mod',position={x=0,y=0,z=limits.previewDistance or 4},
                target={x=0,y=0,z=0},fov=limits.previewFov or 60,
                near=limits.previewNear or 0.1,far=limits.previewFar or 1000}
    end
    local function makeRenderTarget()
        return {owner='mod',width=limits.previewWidth or 256,height=limits.previewHeight or 256,format='RGBA8'}
    end
    function P.claim(id,source,specimen)
        if not token(id) then return nil,'bad_slot' end
        if type(source)~='string' or source=='' or #source>1024 then return nil,'bad_source' end
        local s=slots[id]
        if s then
            if s.state=='locked' then return nil,'locked' end
            s.source=source; s.reason=nil
            -- Selection change: a re-claim swaps the specimen but keeps the
            -- slot's dedicated camera and render target (never reallocated).
            if specimen~=nil then s.specimen=specimen end
            -- A released slot's native resources were freed with the pipeline
            -- slot; re-claim recreates them while a host is attached.
            if s.state=='unavailable' or (s.state=='empty' and host) then
                local ok,err=attemptNative(id,s)
                if ok then s.state='ready'
                else s.state='unavailable'; s.reason=err end
            elseif s.state~='ready' then
                s.state='ready'
            end
            return true
        end
        if #order>=maxSlots then dropped=dropped+1; return nil,'budget' end
        s={id=id,source=source,state='ready',reason=nil,specimen=specimen,
           camera=makeCamera(),renderTarget=makeRenderTarget()}
        slots[id]=s; order[#order+1]=id
        if host then
            local ok,err=attemptNative(id,s)
            if not ok then s.state='unavailable'; s.reason=err end
        end
        return true
    end
    function P.lock(id)
        local s=slots[id]
        if not s then return nil,'missing_slot' end
        if s.state=='unavailable' then return nil,'unavailable' end
        s.state='locked'; s.reason=nil
        return true
    end
    function P.unlock(id)
        local s=slots[id]
        if not s then return nil,'missing_slot' end
        if s.state~='locked' then return nil,'not_locked' end
        s.state='ready'; s.reason=nil
        return true
    end
    function P.release(id)
        local s=slots[id]
        if not s then return nil,'missing_slot' end
        -- Free the slot's dedicated native resources with the pipeline slot so
        -- preview geometry never leaks into the world; a re-claim recreates
        -- them. A raising host is recorded, never swallowed silently.
        local ferr=nil
        if host and type(host.release)=='function' then
            local pok,r=pcall(function() return host.release(id) end)
            if not pok then ferr=tostring(r) elseif type(r)=='string' then ferr=r end
        end
        s.state='empty'; s.source=nil; s.reason=ferr
        return true
    end
    function P.invalidate(id,reason)
        local s=slots[id]
        if not s then return nil,'missing_slot' end
        if type(reason)~='string' or reason=='' then return nil,'bad_reason' end
        s.state='unmatched'; s.reason=reason
        return true
    end
    function P.render(id)
        local s=slots[id]
        if not s then
            return {slot=id,state='missing_slot',command='placeholder',reason='missing_slot',text=PLACEHOLDERS.missing_slot}
        end
        if s.state=='ready' then
            -- texture names live in the mod-owned 'private:' namespace; the
            -- game's shared render target is never referenced here.
            return {slot=id,state='ready',command='draw',source=s.source,texture=host and ('private:'..id) or nil}
        end
        return {slot=id,state=s.state,command='placeholder',reason=s.state,text=PLACEHOLDERS[s.state],detail=s.reason}
    end
    function P.renderAll(limit)
        local cap=limit or #order
        local out=C.array()
        local rendered=0
        for i=1,math.min(cap,#order) do
            local cmd=P.render(order[i])
            out[#out+1]=cmd
            if cmd.command=='draw' then rendered=rendered+1 end
        end
        return {commands=out,rendered=rendered,possiblyTruncated=#order>cap}
    end
    -- Dedicated camera / render-target accessors. A selection change keeps the
    -- same dedicated resources; only a fresh claim allocates new ones.
    function P.camera(id)
        local s=slots[id]; return s and s.camera or nil
    end
    function P.renderTarget(id)
        local s=slots[id]; return s and s.renderTarget or nil
    end
    -- The slot's dedicated NATIVE render target (the UE object the host owns),
    -- for binding to a UMG image. Nil when no native host is attached or the
    -- slot has no native resources; the game's shared target is never returned.
    function P.nativeTarget(id)
        if not host or type(host.target)~='function' then return nil end
        return host.target(id)
    end

    -- Read-back of the slot's bound display geometry/material (mesh + material
    -- full names); nil when the attached host cannot report bindings.
    function P.bindings(id)
        if not host or type(host.bindings)~='function' then return nil end
        return host.bindings(id)
    end
    -- The slot's transient display material (samples its dedicated render
    -- target); nil when the native host is absent or the material failed to
    -- build. Callers degrade to a direct texture binding on nil.
    function P.previewMaterial(id)
        if not host or type(host.material)~='function' then return nil end
        return host.material(id)
    end
    function P.aim(id,target)
        local s=slots[id]
        if not s then return nil,'missing_slot' end
        if type(target)~='table' or target.x==nil or target.y==nil or target.z==nil then return nil,'bad_target' end
        s.camera.target={x=target.x,y=target.y,z=target.z}
        return true
    end
    -- 3D render command: draws the slot's specimen through its dedicated camera
    -- and render target. Never references the game's shared render target; a
    -- missing or failing host capability degrades to a placeholder, never a guess.
    function P.render3d(id,specimen)
        local s=slots[id]
        if not s then
            return {slot=id,state='missing_slot',command='placeholder',reason='missing_slot',text=PLACEHOLDERS.missing_slot}
        end
        if s.state~='ready' then
            return {slot=id,state=s.state,command='placeholder',reason=s.state,text=PLACEHOLDERS[s.state],detail=s.reason}
        end
        local cmd={slot=id,state='ready',command='draw3d',source=s.source,
                   specimen=specimen or s.specimen,camera=s.camera,renderTarget=s.renderTarget}
        if host and host.render3d then
            local v,err=C.try(function() return host.render3d(cmd) end)
            cmd.hostRendered=(v~=nil)
            if v==nil then cmd.hostError=err or 'native 3D render failed' end
        else
            cmd.hostRendered=false
            cmd.hostReason='capability missing'
        end
        return cmd
    end
    -- Connect the pipeline to genuine mineral discovery state. Scans the
    -- discovery report's instances and assets, matches object names against
    -- catalogue mineral names, and claims one slot per match carrying a
    -- specimen. Honest counters: unmatched items are skipped, budget overflow
    -- is dropped; nothing is invented and the input report is never mutated.
    function P.connect(report,catalogue)
        local names={}
        for _,row in ipairs(catalogue or {}) do
            if type(row)=='table' then
                local n=row.MineralName or row.name or row.id
                if type(n)=='string' and n~='' then names[n:lower()]=true end
            end
        end
        local claimed=C.array(); local skipped=0; local dropped=0; local reasons=C.array()
        local function consider(item,bucket)
            if type(item)~='table' or type(item.name)~='string' then skipped=skipped+1; return end
            local lower=item.name:lower()
            local match
            for name in pairs(names) do
                if lower:find(name,1,true) then match=name; break end
            end
            if not match then skipped=skipped+1; return end
            -- One slot per matched object; an occurrence suffix avoids collisions.
            local base='gem-'..match:gsub('[^%w%-_]',''):sub(1,48)
            local id=base; local n=1
            while slots[id] do n=n+1; id=base..'-'..n end
            local kind=item.name:match('^(%S+)')
            local ok,err=P.claim(id,item.name,{gem=match,kind=kind,context=item.context,group=item.group,bucket=bucket})
            if ok then claimed[#claimed+1]=id
            elseif err=='budget' then dropped=dropped+1
            else reasons[#reasons+1]={slot=id,reason=err} end
        end
        if type(report)=='table' then
            for _,bucket in ipairs({'instances','assets'}) do
                local list=report[bucket]
                if type(list)=='table' then
                    for _,item in ipairs(list) do consider(item,bucket) end
                end
            end
        end
        return {claimed=claimed,matched=#claimed,skipped=skipped,dropped=dropped,reasons=reasons}
    end
    function P.attach(h)
        host=h
        if h then
            for _,id in ipairs(order) do
                local s=slots[id]
                if s.state=='ready' then
                    local ok,err=attemptNative(id,s)
                    if not ok then s.state='unavailable'; s.reason=err end
                end
            end
        end
        return true
    end
    function P.status()
        local nativeLive=nil
        if host and type(host.stats)=='function' then
            nativeLive=C.try(function() return host.stats().live end)
        end
        return {slots=#order,ready=count('ready'),locked=count('locked'),empty=count('empty'),unmatched=count('unmatched'),unavailable=count('unavailable'),dropped=dropped,maxSlots=maxSlots,hostAttached=host~=nil,nativeLive=nativeLive}
    end
    -- The attached native host (nil when detached); CI cleanup evidence reads
    -- its live-slot counter to prove released resources left the world.
    function P.host()
        return host
    end
    function P.reset()
        -- Free every slot's dedicated native resources before detaching, so a
        -- reset never leaks preview geometry into the world; release failures
        -- are returned instead of swallowed.
        local errs=C.array()
        if host then
            for _,id in ipairs(order) do
                local pok,r=pcall(function() return host.release(id) end)
                if not pok then errs[#errs+1]=tostring(r) elseif type(r)=='string' then errs[#errs+1]=r end
            end
        end
        slots={}; order=C.array(); dropped=0; host=nil
        return {errors=errs}
    end
    return P
end

local default=nil
-- Attach the native render host to the default pipeline. The host owns its own
-- dedicated capture resources and degrades honestly when a capability is
-- missing, so attachment is safe; it is only wired when the engine surface is
-- present (never in pure-Lua tests, which build their own pipelines).
local function ensureHost(P)
    if P.status().hostAttached then return end
    if type(StaticFindObject)~='function' then return end
    local ok,Host=pcall(require,'ale_preview_host')
    if ok and Host then P.attach(Host.new()) end
end
function M.default()
    if not default then default=M.new() end
    ensureHost(default)
    return default
end
return M