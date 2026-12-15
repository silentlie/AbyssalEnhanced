-- Pure planning; no Unreal calls or simulated game economy.
local C=require('ale_core')
local P=require('ale_presentation')
local W=require('ale_where')
local M={}
function M.short(s)
    if type(s)~='string' then return '?' end
    return s:match('([^/]+)%.[^%.]+$') or s
end
function M.find(rows,query)
    query=(query or ''):lower()
    if query=='' then return nil,0 end
    for _,r in ipairs(rows) do if r.id:lower()==query then return r end end
    local exact={}
    for _,r in ipairs(rows) do if C.name(r):lower()==query then exact[#exact+1]=r end end
    if #exact==1 then return exact[1] elseif #exact>1 then return nil,#exact end
    local a=C.search(rows,query,{})
    if query~='' and #a==1 then return a[1] end
    return nil,#a
end
-- Prefer a friendly name only when it resolves to the intended mineral.
-- A row ID takes priority over an equally named but different display row.
function M.reference(rows,r)
    local name=C.name(r)
    local match=M.find(rows,name)
    if match and match.id==r.id then return name end
    return r.id
end
function M.compare(target,host)
    local n=P.number
    local out={C.name(target)..' vs '..C.name(host),'Raw mineral properties, not guaranteed extraction outcomes.','','PROPERTIES','Values: '..C.name(target)..' / '..C.name(host)}
    for _,p in ipairs({{'Hardness','Hardness'},{'Toughness','Toughness'},{'PhysicalMultiplier','Physical multiplier'},{'AcidMultiplier','Acid multiplier'},{'ThermalConductivity','Thermal conductivity'},{'AwarenessGrowth','Awareness growth'},{'ToolDurabilityLossFactor','Durability loss factor'}}) do
        out[#out+1]=p[2]..': '..n(target[p[1]])..' / '..n(host[p[1]])
    end
    if type(target.AcidMultiplier)=='number' and type(host.AcidMultiplier)=='number' then
        if target.AcidMultiplier>0 then out[#out+1]='Host/target acid multiplier ratio: '..n(host.AcidMultiplier/target.AcidMultiplier)
        elseif host.AcidMultiplier>0 then out[#out+1]='Target acid multiplier is zero; host is positive (raw fields).' end
    end
    out[#out+1]=''; out[#out+1]='HEAT THRESHOLDS'; out[#out+1]='Fahrenheit; configuration only'
    for _,r in ipairs({target,host}) do
        local stages={}
        for _,s in ipairs(r.HeatStages or {}) do
            for _,e in ipairs(s.Effects or {}) do stages[#stages+1]=n(s.TemperatureF)..' F type '..tostring(e.Type)..' value '..n(e.Value)..(e.TargetMineral and e.TargetMineral~='None' and (' -> '..e.TargetMineral) or '') end
        end
        out[#out+1]=C.name(r)..': '..(#stages>0 and table.concat(stages,'; ') or 'No recorded stages')
        local x=r.ExplosionProperty or {}
        if x.bExplodeByDestroy==true or x.bExplodeByTemperature==true then out[#out+1]='Explosion flags present for '..C.name(r)..'; temperature '..n(x.ExplosionTemperature) end
        if r.bEnableToolWorkOdor==true then out[#out+1]='Tool-work odour flag present for '..C.name(r) end
    end
    return table.concat(out,'\n')
end
function M.commission(rows,query,family,minRank,maxRank,colour)
    local out={}
    for _,r in ipairs(C.search(rows,query,{gems=true,family=family~='' and family or nil})) do
        if (not minRank or r.GemRank>=minRank) and (not maxRank or r.GemRank<=maxRank) and
            (not colour or colour=='' or P.colour(r):lower()==colour:lower()) then out[#out+1]=r end
    end
    return out
end
function M.batch(report,rows,queries,licence)
    local d={schema=1,kind='batch acquisition plan; no purchases',licence=licence,items=C.array()}
    local seen={}
    for _,q in ipairs(queries) do
        local r=M.find(rows,q)
        if r then
            if not seen[r.id] then
                seen[r.id]=true
                local matches=W.find(report,{r},licence,false)
                d.items[#d.items+1]={query=q,id=r.id,name=C.name(r),candidates=C.array(matches)}
            end
        else d.items[#d.items+1]={query=q,error='no unique mineral match'} end
    end
    return d
end
return M
