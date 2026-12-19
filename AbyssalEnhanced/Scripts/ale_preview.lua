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
    function P.claim(id,source)
        if not token(id) then return nil,'bad_slot' end
        if type(source)~='string' or source=='' or #source>1024 then return nil,'bad_source' end
        local s=slots[id]
        if s then
            if s.state=='locked' then return nil,'locked' end
            s.source=source; s.reason=nil
            if s.state=='unavailable' then
                local ok=attemptNative(id,s)
                if ok then s.state='ready' end
            elseif s.state~='ready' then
                s.state='ready'
            end
            return true
        end
        if #order>=maxSlots then dropped=dropped+1; return nil,'budget' end
        s={id=id,source=source,state='ready',reason=nil}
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
        s.state='empty'; s.source=nil; s.reason=nil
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
        return {slots=#order,ready=count('ready'),locked=count('locked'),empty=count('empty'),unmatched=count('unmatched'),unavailable=count('unavailable'),dropped=dropped,maxSlots=maxSlots,hostAttached=host~=nil}
    end
    function P.reset()
        slots={}; order=C.array(); dropped=0; host=nil
    end
    return P
end

local default=nil
function M.default()
    if not default then default=M.new() end
    return default
end
return M