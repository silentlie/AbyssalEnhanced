-- Read known generation fields without invoking generation or changing game state.
-- Pools are raw configuration candidates, not resolved mineral probabilities.
local C=require('ale_core')
local M={}
local function read(o,k) return C.unwrap(C.get(o,k)) end
local function diag(errors,source,k,err)
    errors[#errors+1]={source=source,field=k,error=tostring(err or 'unavailable')}
end
local function fields(o,keys) return C.fields(o,keys) end
local function pool(o,k,errors,source)
    local a,e=C.sequence(read(o,k),function(v)
        local row=fields(v,{'MineralName','Weight'})
        if row.MineralName==nil then diag(errors,source,k..'.MineralName') end
        if row.Weight==nil then diag(errors,source,k..'.Weight') end
        return row
    end)
    if not a then diag(errors,source,k,e) end
    return a
end
local function config(o,errors,source)
    if o==nil then diag(errors,source,'config'); return nil end
    local r=fields(o,{'SpawnChance','SpawnPositionMode','RequireFullyHiddenChance','bToSetValue'})
    r.MineralPool=pool(o,'MineralPool',errors,source)
    return r
end
function M.read(o,source,errors)
    local r=fields(o,{'HostStructure','WebMineral','InnerBorder_Name','Nodule_Spawn','Nodule_AttemptNum','Gem_FormType','Gem_SetValue','StructureMineralTable'})
    r.pools={}
    for _,k in ipairs({'MotherRockPool','MotherRock1Pool','GemPool','Gem1Pool','Gem2Pool'}) do
        r.pools[k]=pool(o,k,errors,source)
    end
    local a,e=C.sequence(read(o,'SDFGemConfigs'),function(v)
        local row=fields(v,{'LocalDesignRole'})
        local ref=read(v,'OreSDFGemConfig')
        row.externalAsset=C.scalar(ref)
        row.localConfig=config(read(v,'LocalConfig'),errors,source..':SDF local')
        if C.valid(ref) then
            row.externalDesignRole=C.scalar(read(ref,'DesignRole'))
            row.externalConfig=config(read(ref,'Config'),errors,source..':SDF external')
        end
        return row
    end)
    r.SDFGemConfigs=a
    if not a then diag(errors,source,'SDFGemConfigs',e) end
    local map=read(o,'Nodule_MaterialChance')
    local nodes=C.array()
    local ok,err=pcall(function()
        assert(map~=nil,'missing map')
        if type(map)=='table' then
            for k,v in pairs(map) do
                local key,value=C.scalar(k),C.scalar(v)
                if key==nil or value==nil then diag(errors,source,'Nodule_MaterialChance entry') end
                nodes[#nodes+1]={key=key,value=value}
            end
        else
            map:ForEach(function(k,v)
                local key,value=C.scalar(k),C.scalar(v)
                if key==nil or value==nil then diag(errors,source,'Nodule_MaterialChance entry') end
                nodes[#nodes+1]={key=key,value=value}
            end)
        end
    end)
    if ok then r.Nodule_MaterialChance=nodes else diag(errors,source,'Nodule_MaterialChance',err) end
    return r
end
return M
