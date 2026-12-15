-- Read-only metadata discovery. Separate budgets prevent metadata crowding out instances.
local C=require('ale_core')
local M={}
local groups={
    {'requests',{'request','commission','customer','condition'}},
    {'merchant',{'oremerchant','merchant','supplyline','mineralhunter','license','licence','auction','reputation','shop'}},
    {'inventory',{'inventory','storage','backpack','item','basket'}},
    {'player',{'player','gamemode','gameinstance','savedata','savegame','attribute','currency','talent','indulgence','time'}},
    {'processing',{'facet','chisel','tool','voxelworld','mineral','ore','appraisal','identify','extract','jewelry','jewellery','codex'}},
    {'ui',{'widget','hud','window','controller','manager','mgr','subsystem'}}
}
local function group(s)
    s=s:lower()
    for _,g in ipairs(groups) do for _,t in ipairs(g[2]) do if s:find(t,1,true) then return g[1] end end end
end
local function full(o) return C.try(function() return o:GetFullName() end) end
local function game(s) return s:find('/Script/GCMC.',1,true) or s:find('/Game/AGCMC/',1,true) or s:find('/Script/Voxel.',1,true) end
local function sortNames(a) table.sort(a,function(x,y) return x.name<y.name end) end
local function inspect(obj,name,detail)
    local out={name=name,properties=C.array(),functions=C.array(),signatures=C.array()}
    local ok,err=pcall(function() obj:ForEachProperty(function(p)
        if #out.properties<300 then out.properties[#out.properties+1]=p:GetFullName() else out.propertiesTruncated=true end
    end) end)
    if not ok then out.propertyError=tostring(err) end
    ok,err=pcall(function() obj:ForEachFunction(function(f)
        if #out.functions>=300 then out.functionsTruncated=true; return end
        local n=f:GetFullName(); out.functions[#out.functions+1]=n
        if detail then
            local sig={name=n,parameters=C.array()}
            local good,e=pcall(function() f:ForEachProperty(function(p)
                if #sig.parameters<64 then sig.parameters[#sig.parameters+1]=p:GetFullName() else sig.truncated=true end
            end) end)
            if not good then sig.error=tostring(e) end
            sig.flags=C.try(function() return f:GetFunctionFlags() end)
            out.signatures[#out.signatures+1]=sig
        end
    end) end)
    if not ok then out.functionError=tostring(err) end
    return out
end
function M.discover()
    local report={schema=2,source='loaded metadata only; no gameplay property values',visited=0,groups={},classes=C.array(),instances=C.array(),assets=C.array(),structs=C.array(),enums=C.array()}
    local counts,seen={},{}
    local limits={classes=160,instances=240,assets=240,structs=160,enums=100}
    report.limitsPerGroup=limits; report.samplesPerInstanceClass=8
    for _,g in ipairs(groups) do report.groups[g[1]]={seen={},recorded={},dropped={}} end
    local function record(bucket,g,item,perClass)
        local stat=report.groups[g]; stat.seen[bucket]=(stat.seen[bucket] or 0)+1
        local key=g..'|'..bucket..'|'..(perClass or '')
        if (stat.recorded[bucket] or 0)>=limits[bucket] or (perClass and (counts[key] or 0)>=8) then
            stat.dropped[bucket]=(stat.dropped[bucket] or 0)+1; return false
        end
        counts[key]=(counts[key] or 0)+1; stat.recorded[bucket]=(stat.recorded[bucket] or 0)+1
        item.group=g; report[bucket][#report[bucket]+1]=item; return true
    end
    ForEachUObject(function(obj)
        report.visited=report.visited+1
        local name=full(obj); if type(name)~='string' then return end
        local kind,path=name:match('^(%S+) (.+)$'); if not kind then return end
        -- A function or package never consumes an instance or class budget.
        if kind=='Function' or kind=='DelegateFunction' or kind=='Package' then return end
        if kind=='Class' or kind:find('GeneratedClass',1,true) or kind=='ScriptStruct' or kind=='Enum' or kind=='UserDefinedStruct' or kind=='UserDefinedEnum' then
            local g=group(path:match('([^/%.]+)$') or path)
            if not g or not game(path) or seen[name] then return end
            seen[name]=true
            local bucket=(kind:find('Struct',1,true) and 'structs') or (kind:find('Enum',1,true) and 'enums') or 'classes'
            local item={name=name}
            if record(bucket,g,item) and bucket~='enums' then
                local meta=inspect(obj,name,g=='requests' or g=='merchant' or g=='inventory' or g=='player')
                for k,v in pairs(meta) do item[k]=v end
            end
            return
        end
        if path:find('Default__',1,true) then return end
        local g=group(kind) or group(path:match('([^/%.:]+)$') or path)
        if not g then return end
        local cls=C.try(function() return obj:GetClass() end); local cn=C.valid(cls) and full(cls) or nil
        if type(cn)~='string' or not (game(cn) or game(path)) then return end
        g=group(cn:match('([^/%.]+)$') or cn) or g
        local level=path:find('PersistentLevel',1,true)~=nil
        local transient=path:find('/Engine/Transient',1,true)~=nil
        local asset=not level and not transient and path:find('/Game/',1,true)~=nil and not path:find(':',1,true)
        local bucket=asset and 'assets' or 'instances'
        record(bucket,g,{name=name,class=cn,context=level and 'level' or transient and 'transient' or asset and 'asset' or 'other'},bucket=='instances' and cn or nil)
    end)
    report.possiblyTruncated=false
    for _,g in pairs(report.groups) do for _,n in pairs(g.dropped) do if n>0 then report.possiblyTruncated=true end end end
    for _,bucket in ipairs({'classes','instances','assets','structs','enums'}) do sortNames(report[bucket]) end
    -- Compatibility with existing command output; no duplicated object array in JSON.
    return report
end
return M
