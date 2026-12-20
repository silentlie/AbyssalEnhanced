-- Pure Lua data conversion, search and JSON; no Unreal writes.
local M = {}
local array_mt = {}
function M.array(t) return setmetatable(t or {}, array_mt) end
-- Preserves both return values: native helpers degrade as (nil, reason) pairs
-- and the reason must reach callers instead of a generic fallback.
function M.try(fn, ...) local ok,a,b=pcall(fn,...); if ok then return a,b end; return nil,tostring(a) end
function M.get(o,k) if o==nil then return nil end; return M.try(function() return o[k] end) end
function M.valid(o) return o~=nil and M.try(function() return o:IsValid() end)==true end
function M.unwrap(o)
    if type(o)=='userdata' then
        local typ=M.try(function() return o:type() end)
        if typ=='RemoteUnrealParam' or typ=='LocalUnrealParam' then return M.try(function() return o:get() end) end
    end
    return o
end
function M.scalar(o)
    o=M.unwrap(o); local t=type(o)
    if t=='string' or t=='number' or t=='boolean' then return o end
    if t=='table' then return o.LocalizedString or o.CultureInvariantString or o.SourceString or o.ObjectPath end
    if t=='userdata' then
        local typ=M.try(function() return o:type() end)
        if typ=='FText' or typ=='FString' or typ=='FName' then return M.try(function() return o:ToString() end) end
        if M.valid(o) then return M.try(function() return o:GetFullName() end) end
    end
end
local function quote(s)
    return '"'..s:gsub('[%z\1-\31\\"]',function(c)
        local e={['\\']='\\\\',['"']='\\"',['\n']='\\n',['\r']='\\r',['\t']='\\t',['\b']='\\b',['\f']='\\f'}
        return e[c] or string.format('\\u%04x',c:byte())
    end)..'"'
end
function M.json(v)
    local t=type(v)
    if t=='nil' then return 'null' elseif t=='boolean' then return tostring(v)
    elseif t=='number' then if v~=v or v==math.huge or v==-math.huge then return 'null' end; return string.format('%.17g',v)
    elseif t=='string' then return quote(v) elseif t~='table' then error('unsupported JSON type '..t) end
    local p={}
    if getmetatable(v)==array_mt then
        for i=1,#v do p[#p+1]=M.json(v[i]) end; return '['..table.concat(p,',')..']'
    end
    local keys={}; for k in pairs(v) do assert(type(k)=='string','JSON object key must be string'); keys[#keys+1]=k end; table.sort(keys)
    for _,k in ipairs(keys) do p[#p+1]=quote(k)..':'..M.json(v[k]) end
    return '{'..table.concat(p,',')..'}'
end
function M.fields(o, names)
    local out={}; for _,k in ipairs(names) do out[k]=M.scalar(M.get(o,k)) end; return out
end
function M.sequence(o, convert)
    if o==nil then return nil,'missing array' end
    local result=M.array(); local ok,err=pcall(function()
        if type(o)=='table' then for _,v in ipairs(o) do result[#result+1]=convert(v) end
        else o:ForEach(function(_,v) result[#result+1]=convert(M.unwrap(v)) end) end
    end)
    if not ok then return nil,tostring(err) end; return result
end
local mineral_fields={'MaterialIndex','MineralName','Description','Smell','bPreventOreMerchantProgressUnlock','bExcludeFromDailyRequests','bHideInCodex','Texture','DataAsset','Price','PriceExponent','GemRank','OreAsMaterial','Hardness','Toughness','PhysicalMultiplier','AcidMultiplier','MeltingTemperature','ThermalConductivity','AwarenessGrowth','bEnableToolWorkOdor','OdorAwarenessPerDestroyedVoxel','OdorEffectIntensity','bEnableQuality','MaxQualityName','ToolDurabilityLossFactor','CorruptionSpreadPossibilityFactor','MaterialMultiplier'}
function M.mineral(id,row)
    local out=M.fields(row,mineral_fields); out.id=id
    for k,fields in pairs({Color={'R','G','B','A'},OdorEffectColor={'R','G','B','A'},OpticalProperties={'RefractiveIndex','DispersionStrength','ScatteringDensity'},ExplosionProperty={'bExplodeByDestroy','bExplodeByTemperature','ExplosionTemperature','ExplosionPower'}}) do
        local v=M.get(row,k); if v~=nil then out[k]=M.fields(v,fields) end
    end
    out.HeatStages=M.sequence(M.get(row,'HeatStages'),function(v)
        local s=M.fields(v,{'StageId','TemperatureF'})
        s.Effects=M.sequence(M.get(v,'Effects'),function(e) return M.fields(e,{'Type','Value','TargetMineral','bReleaseOdor','bBurningVisual'}) end)
        return s
    end)
    out.CrystalHabits=M.sequence(M.get(row,'CrystalHabits'),function(v)
        local s=M.fields(v,{'Shape','Weight','CornerCutRatio','CapMode'})
        for _,k in ipairs({'ElongationRange','WidthRatioRange'}) do local x=M.get(v,k); if x then s[k]=M.fields(x,{'X','Y'}) end end; return s
    end)
    return out
end
local modifier_fields={'Source','Operation','Value','Duration','RemainingTime','bStackable','bDestroyNextDay','bSelectMax','SequenceNumber'}
function M.modifier(id,row)
    local out={id=id}
    for label,k in pairs({Modifiers='Modifiers_5_DB414121412DC71910ED21B99ADBFEBE',AnomalyVariantModifiers='AnomalyVariantModifiers_10_35EBD75A4F06D8038116448A03CCC1E5'}) do
        local map=M.get(row,k); local arr=M.array()
        if map~=nil then
            local ok,err=pcall(function()
                if type(map)=='table' then for _,e in ipairs(map) do arr[#arr+1]={Key=M.scalar(e.Key),Value=M.fields(e.Value,modifier_fields)} end
                else map:ForEach(function(key,value) arr[#arr+1]={Key=M.scalar(key),Value=M.fields(M.unwrap(value),modifier_fields)} end) end
            end)
            if ok then out[label]=arr else out[label..'Error']=tostring(err) end
        else out[label..'Error']='property unavailable' end
    end
    return out
end
function M.family(r)
    local s=r.OreAsMaterial or ''; return s:match('Material_([%w_]+)') or s
end
function M.name(r) return (r.MineralName and r.MineralName~='') and r.MineralName or r.id end
function M.search(rows,q,opts)
    opts=opts or {}; q=(q or ''):lower(); local out={}
    for _,r in ipairs(rows) do
        local name=M.name(r); local hay=(name..' '..r.id..' '..M.family(r)):lower()
        if (opts.hidden or r.bHideInCodex==false) and (not opts.gems or (r.GemRank or 0)>0) and (not opts.family or M.family(r):lower()==opts.family:lower()) and hay:find(q,1,true) then out[#out+1]=r end
    end
    table.sort(out,function(a,b) local x,y=M.name(a):lower(),M.name(b):lower(); if x==y then return a.id<b.id end; return x<y end); return out
end
function M.line(r) return string.format('%s | %s | H%s T%s | rank %s',M.name(r),M.family(r),tostring(r.Hardness or '?'),tostring(r.Toughness or '?'),tostring(r.GemRank or '?')) end
local heatTypes={[0]='Disintegrate',[1]='Set toughness',[2]='Set hardness',[3]='Set physical efficiency',[4]='Convert',[5]='Decompose'}
local modifierTypes={[0]='Add',[1]='Multiply'}
function M.detail(r,mods)
    local s={M.line(r),'ID: '..r.id,'Price coefficient: '..tostring(r.Price or '?'),'Physical: '..tostring(r.PhysicalMultiplier or '?')..'  Acid: '..tostring(r.AcidMultiplier or '?'),'Awareness growth: '..tostring(r.AwarenessGrowth or '?')}
    if r.HeatStages then for _,stage in ipairs(r.HeatStages) do for _,e in ipairs(stage.Effects or {}) do s[#s+1]=string.format('%s F: %s %s %s',tostring(stage.TemperatureF),tostring(heatTypes[e.Type] or e.Type),tostring(e.Value),tostring(e.TargetMineral or '')) end end end
    local m=mods and mods[r.id]; if m then for _,e in ipairs(m.Modifiers or {}) do s[#s+1]=string.format('Modifier: %s %s %s',tostring(e.Key),tostring(modifierTypes[e.Value.Operation] or e.Value.Operation),tostring(e.Value.Value)) end end
    return table.concat(s,'\n')
end
return M
