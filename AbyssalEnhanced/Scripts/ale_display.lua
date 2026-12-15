-- Display-only names and metadata; preserve original asset IDs in exports.
local C=require('ale_core')
local P=require('ale_presentation')
local M={}
local translations={['Misc_异象胶片']='Anomaly film',['Document_备用金指南']='Reserve fund guide',['Relic_老旧的戒环']='Old ring',['Relic_钟']='Clock',['Relic_锈蚀的钥匙']='Rusty key',['Relic_齿轮']='Gear'}
function M.short(s)
    if type(s)~='string' then return '?' end
    return s:match('%.([^%./]+)$') or s
end
function M.name(s)
    local name=M.short(s)
    if translations[name] then return translations[name]..' (translated)' end
    name=name:gsub('^FacetMethod_',''):gsub('^Material_',''):gsub('^Tool_',''):gsub('^Document_',''):gsub('^Relic_',''):gsub('^Indulgence_','')
    return (name:gsub('_',' '):gsub('(%l)(%u)','%1 %2'))
end
function M.details(r)
    local a={}
    for _,d in ipairs(r.details or {}) do if d.readable~=false and d.key then a[d.key]=d.value end end
    return a
end
function M.itemName(r,rows)
    local d=M.details(r)
    if d.MineralRowName then
        for _,m in ipairs(rows or {}) do if m.id==d.MineralRowName then return C.name(m)..' (faceted gem)' end end
        return tostring(d.MineralRowName)..' (gem item)'
    end
    if type(r.name)=='string' and r.name~='' then return r.name end
    return M.name(r.asset)
end
function M.facets(inventory)
    local out={}
    for _,r in ipairs(inventory.rows or {}) do
        if M.short(r.asset):find('FacetMethod_',1,true)==1 then
            out[r.asset]={count=r.count,details=M.details(r)}
        end
    end
    return out
end
function M.condition(c)
    local t=c.typeLabel or tostring(c.ConditionType or '?')
    if t=='Mineral_Color' then return t..': '..(#(c.acceptedColourLabels or {})>0 and table.concat(c.acceptedColourLabels,', ') or tostring(c.colourLabel or '?')) end
    if c.familyLabel then return t..': '..c.familyLabel end
    if c.shapeLabel then return t..': '..c.shapeLabel end
    local a={t}
    if #(c.AcceptedMinerals or {})>0 then a[#a+1]=table.concat(c.AcceptedMinerals,', ') end
    if c.NameValue and c.NameValue~='None' then a[#a+1]=c.NameValue end
    a[#a+1]='raw values '..P.number(c.FloatValue)..' / '..P.number(c.IntValue)
    if c.QualityValue~=nil then a[#a+1]='quality enum '..tostring(c.QualityValue) end
    return table.concat(a,' | ')
end
return M
) or s
end
function M.name(s)
    local name=M.short(s)
    if translations[name] then return translations[name]..' (translated)' end
    name=name:gsub('^FacetMethod_',''):gsub('^Material_',''):gsub('^Tool_',''):gsub('^Document_',''):gsub('^Relic_',''):gsub('^Indulgence_','')
    return (name:gsub('_',' '):gsub('(%l)(%u)','%1 %2'))
end
function M.details(r)
    local a={}
    for _,d in ipairs(r.details or {}) do if d.readable~=false and d.key then a[d.key]=d.value end end
    return a
end
function M.itemName(r,rows)
    local d=M.details(r)
    if d.MineralRowName then
        for _,m in ipairs(rows or {}) do if m.id==d.MineralRowName then return C.name(m)..' (faceted gem)' end end
        return tostring(d.MineralRowName)..' (gem item)'
    end
    if type(r.name)=='string' and r.name~='' then return r.name end
    return M.name(r.asset)
end
function M.facets(inventory)
    local out={}
    for _,r in ipairs(inventory.rows or {}) do
        if M.short(r.asset):find('FacetMethod_',1,true)==1 then
            out[r.asset]={count=r.count,details=M.details(r)}
        end
    end
    return out
end
function M.condition(c)
    local t=c.typeLabel or tostring(c.ConditionType or '?')
    if t=='Mineral_Color' then return t..': '..(#(c.acceptedColourLabels or {})>0 and table.concat(c.acceptedColourLabels,', ') or tostring(c.colourLabel or '?')) end
    if c.familyLabel then return t..': '..c.familyLabel end
    if c.shapeLabel then return t..': '..c.shapeLabel end
    local a={t}
    if #(c.AcceptedMinerals or {})>0 then a[#a+1]=table.concat(c.AcceptedMinerals,', ') end
    if c.NameValue and c.NameValue~='None' then a[#a+1]=c.NameValue end
    a[#a+1]='raw values '..P.number(c.FloatValue)..' / '..P.number(c.IntValue)
    if c.QualityValue~=nil then a[#a+1]='quality enum '..tostring(c.QualityValue) end
    return table.concat(a,' | ')
end
return M
