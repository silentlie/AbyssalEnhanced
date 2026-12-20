-- Trusted reader over discovery reports (schema 2). Re-validates at read time:
-- report schema, game provenance of every recorded item, and budget honesty
-- (seen == recorded + dropped per group/bucket; recorded totals never exceed
-- declared limits; bucket item counts match per-group counters; the
-- possiblyTruncated flag must agree with the dropped counters). Items that
-- fail validation are rejected with a recorded reason and never relayed.
-- Only recorded fields are relayed: this module never infers prices,
-- probabilities, eligibility or any other derived value. The input report is
-- never mutated. Untrusted reports serialize to nothing rather than to a
-- plausible-looking lie.
local C=require('ale_core')
local M={}

local GROUPS={'requests','merchant','inventory','player','processing','ui'}
local BUCKETS={'classes','instances','assets','structs','enums'}
local CONTEXTS={level=true,transient=true,asset=true,other=true}

local function game(s)
    return type(s)=='string' and (s:find('/Script/GCMC.',1,true) or s:find('/Game/AGCMC/',1,true) or s:find('/Script/Voxel.',1,true))~=nil
end

local function groupIn(g)
    for _,x in ipairs(GROUPS) do if x==g then return true end end
    return false
end

-- Integer-keyed 1..n tables (empty tables included) look like JSON arrays.
local function arrayShape(t)
    if type(t)~='table' then return false end
    for k in pairs(t) do
        if type(k)~='number' or k<1 or k~=math.floor(k) then return false end
    end
    return true
end

-- Deep copy that re-tags non-empty array-shaped tables (and already-tagged
-- tables) with C.array so C.json emits real JSON arrays. Empty tables stay
-- objects: live discovery reports serialize their zero counters as {}.
local function normalize(v,seen)
    if type(v)~='table' then return v end
    local copy=seen[v]
    if copy then return copy end
    local out
    if arrayShape(v) and (next(v)~=nil or getmetatable(v)~=nil) then out=C.array() else out={} end
    seen[v]=out
    for k,x in pairs(v) do out[k]=normalize(x,seen) end
    return out
end

-- 'Kind Path' split, mirroring discovery's name parser.
local function name_match(s) return s:match('^(%S+) (.+)$') end

-- Discovery derives the metadata bucket from the object kind; re-derive it the
-- same way and compare, so a report cannot file an Enum under classes.
local function expectedBucket(kind)
    if kind:find('Struct',1,true) then return 'structs' end
    if kind:find('Enum',1,true) then return 'enums' end
    return 'classes'
end

-- Discovery derives instance context from the object path; mirror it exactly.
local function derivedContext(path)
    local level=path:find('PersistentLevel',1,true)~=nil
    local transient=path:find('/Engine/Transient',1,true)~=nil
    local asset=not level and not transient and path:find('/Game/',1,true)~=nil and not path:find(':',1,true)
    return level and 'level' or transient and 'transient' or asset and 'asset' or 'other'
end

local function read(report)
    local reasons=C.array(); local rejected=C.array(); local items=C.array()
    local truncated=0
    local function bad(reason) reasons[#reasons+1]=reason end
    local function result(ok,verdict)
        return {ok=ok,verdict=verdict,items=items,rejected=rejected,reasons=reasons,
            counts={scanned=#items+#rejected,accepted=#items,rejected=#rejected,truncated=truncated},
            possiblyTruncated=(type(report)=='table' and report.possiblyTruncated)==true}
    end
    if type(report)~='table' then
        bad('missing report')
        return result(false,'untrusted')
    end
    -- Structure.
    if report.schema~=2 then bad('schema unsupported: '..tostring(report.schema)) end
    if type(report.source)~='string' or report.source=='' then bad('missing source provenance') end
    if type(report.visited)~='number' or report.visited<0 then bad('visited is not a non-negative number') end
    if type(report.possiblyTruncated)~='boolean' then bad('missing possiblyTruncated flag') end
    if type(report.limitsPerGroup)~='table' then bad('missing limitsPerGroup')
    else for _,b in ipairs(BUCKETS) do
        local l=report.limitsPerGroup[b]
        if type(l)~='number' or l<0 then bad('invalid '..b..' limit') end
    end end
    if type(report.samplesPerInstanceClass)~='number' or report.samplesPerInstanceClass<1 then bad('invalid samplesPerInstanceClass') end
    for _,g in ipairs(GROUPS) do
        local st=type(report.groups)=='table' and report.groups[g] or nil
        if type(st)~='table' then bad('missing group '..g)
        else for _,f in ipairs({'seen','recorded','dropped'}) do
            if type(st[f])~='table' then bad('invalid '..g..'.'..f) end
        end end
    end
    for _,b in ipairs(BUCKETS) do
        if type(report[b])~='table' then bad('missing bucket '..b) end
    end
    if #reasons>0 then return result(false,'untrusted') end
    -- Budget arithmetic per group. Missing counters mean zero, as discovery
    -- only writes counters it has touched.
    local totals={}
    for _,b in ipairs(BUCKETS) do totals[b]=0 end
    for _,g in ipairs(GROUPS) do
        local st=report.groups[g]
        local seen,recorded,dropped=st.seen,st.recorded,st.dropped
        for _,b in ipairs(BUCKETS) do
            local s=seen[b] or 0; local r=recorded[b] or 0; local d=dropped[b] or 0
            if type(s)~='number' or type(r)~='number' or type(d)~='number' or s<0 or r<0 or d<0 then bad('invalid '..g..'.'..b..' counter')
            elseif s~=r+d then bad('budget inconsistent: '..g..'.'..b..' seen '..s..' ~= recorded+dropped '..(r+d))
            elseif r>(report.limitsPerGroup[b] or 0) then bad('limit exceeded: '..g..'.'..b) end
            if type(r)=='number' then totals[b]=totals[b]+r end
        end
    end
    -- Truncation flag honesty: any dropped counter implies possiblyTruncated.
    local anyDropped=false
    for _,g in ipairs(GROUPS) do
        local st=report.groups[g]
        for _,b in ipairs(BUCKETS) do
            local d=st.dropped[b]
            if type(d)=='number' and d>0 then anyDropped=true end
        end
    end
    if report.possiblyTruncated~=anyDropped then bad('truncation flag inconsistent with dropped counters') end
    -- Item counts vs per-group recorded totals (record() appends and counts atomically).
    for _,b in ipairs(BUCKETS) do
        if #report[b]~=totals[b] then bad('bucket count mismatch: '..b..' holds '..#report[b]..' items, recorded totals sum to '..totals[b]) end
    end
    if #reasons>0 then return result(false,'untrusted') end
    -- Per-item provenance and shape; rejected items are recorded, never relayed.
    for _,b in ipairs(BUCKETS) do
        for _,item in ipairs(report[b]) do
            local problem
            if type(item.name)~='string' then problem='bad_name'
            else
                local kind,path=name_match(item.name)
                if not kind then problem='bad_name'
                elseif b~='instances' and b~='assets' and expectedBucket(kind)~=b then problem='bucket_mismatch'
                elseif not game(path) then problem='unprovenanced'
                elseif not groupIn(item.group) then problem='bad_group'
                elseif b=='instances' or b=='assets' then
                    if type(item.class)~='string' then problem='bad_class'
                    elseif not (game(item.class) or game(path)) then problem='unprovenanced'
                    elseif not CONTEXTS[item.context or ''] then problem='bad_context'
                    elseif item.context~=derivedContext(path) then problem='context_mismatch'
                    elseif (item.context=='asset')~=(b=='assets') then problem='bucket_mismatch'
                    end
                end
            end
            if problem then
                rejected[#rejected+1]={bucket=b,name=item.name,reason=problem}
            else
                local relay={name=item.name,group=item.group}
                if b=='instances' or b=='assets' then relay.class=item.class; relay.context=item.context end
                if item.propertyTruncated or item.functionsTruncated then
                    relay.truncated=true; truncated=truncated+1
                elseif item.signatures then
                    local sigTrunc=false
                    for _,sig in ipairs(item.signatures) do if sig.truncated then sigTrunc=true end end
                    if sigTrunc then relay.truncated=true; truncated=truncated+1 end
                end
                items[#items+1]=relay
            end
        end
    end
    local partial=#rejected>0 or truncated>0 or report.possiblyTruncated==true
    return result(true,partial and 'partial' or 'trusted')
end

function M.read(report) return read(report) end

function M.items(report)
    local v=read(report)
    if not v.ok then return nil,'untrusted' end
    return v.items
end

function M.json(report)
    local v=read(report)
    if not v.ok then return nil,'untrusted: '..(v.reasons[1] or 'validation failed') end
    return C.json(normalize(report,{}))
end
return M