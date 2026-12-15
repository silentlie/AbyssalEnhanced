-- Display formatting only. Raw extraction and JSON precision are unchanged.
local C=require('ale_core')
local M={}
function M.number(n)
    if type(n)~='number' then return n==nil and '?' or tostring(n) end
    return string.format('%.6g',n)
end
local function srgb(n)
    n=math.max(0,math.min(1,n))
    return n<=0.0031308 and 12.92*n or 1.055*n^(1/2.4)-0.055
end
function M.colour(r)
    local c=r and r.Color
    if not c or type(c.R)~='number' or type(c.G)~='number' or type(c.B)~='number' then return 'Unknown',nil end
    local a,b,d=srgb(c.R),srgb(c.G),srgb(c.B)
    local hex=string.format('#%02X%02X%02X',math.floor(a*255+0.5),math.floor(b*255+0.5),math.floor(d*255+0.5))
    local high,low=math.max(a,b,d),math.min(a,b,d)
    local delta=high-low
    if high<0.13 then return 'Black',hex end
    if delta/high<0.15 then return high>0.85 and 'White' or 'Grey',hex end
    local h
    if high==a then h=((b-d)/delta)%6 elseif high==b then h=(d-a)/delta+2 else h=(a-b)/delta+4 end
    h=h*60
    if h>=345 or h<15 then return high>0.75 and delta/high<0.5 and 'Pink' or 'Red',hex end
    if h<45 then return high<0.65 and 'Brown' or 'Orange',hex end
    if h<70 then return 'Yellow',hex end
    if h<165 then return 'Green',hex end
    if h<200 then return 'Cyan',hex end
    if h<260 then return 'Blue',hex end
    if h<315 then return 'Purple',hex end
    return 'Pink',hex
end
local heats={[0]='Disintegrate',[1]='Set toughness',[2]='Set hardness',[3]='Set physical efficiency',[4]='Convert',[5]='Decompose',SetToughness='Set toughness',SetHardness='Set hardness',SetPhysicalEfficiency='Set physical efficiency'}
local function enum(v) return type(v)=='string' and (v:match('::(.+)$') or v) or v end
local function attr(k) return tostring(k or '?'):gsub('(%l)(%u)','%1 %2') end
function M.row(r)
    return string.format('%s | %s | R%s | H%s T%s',C.name(r),C.family(r),M.number(r.GemRank),M.number(r.Hardness),M.number(r.Toughness))
end
function M.detail(r,mods)
    local n=M.number
    local colour,hex=M.colour(r)
    local out={C.name(r),C.family(r)..' | Rank '..n(r.GemRank),'',
        'PROPERTIES','Hardness: '..n(r.Hardness)..'   Toughness: '..n(r.Toughness),
        'Price coefficient: '..n(r.Price),'Physical multiplier: '..n(r.PhysicalMultiplier)..'x',
        'Acid multiplier: '..n(r.AcidMultiplier)..'x','Awareness growth: '..n(r.AwarenessGrowth),
        'Display colour: '..colour..(hex and (' '..hex) or '')}
    if r.ThermalConductivity~=nil then out[#out+1]='Thermal conductivity: '..n(r.ThermalConductivity) end
    if r.MeltingTemperature~=nil then out[#out+1]='Melting temperature (raw): '..n(r.MeltingTemperature) end
    if r.ToolDurabilityLossFactor~=nil then out[#out+1]='Tool durability loss factor: '..n(r.ToolDurabilityLossFactor) end
    if #(r.HeatStages or {})>0 then
        out[#out+1]=''; out[#out+1]='HEAT EFFECTS'
        for _,stage in ipairs(r.HeatStages) do
            for _,e in ipairs(stage.Effects or {}) do
                local kind=enum(e.Type); local label=heats[kind] or tostring(kind or '?')
                local target=e.TargetMineral
                local hasTarget=type(target)=='string' and target~='' and target~='None'
                local suffix=label=='Convert' and hasTarget and (' -> '..target) or
                    ((e.Value~=nil and (' '..n(e.Value)) or '')..(hasTarget and (' -> '..target) or ''))
                out[#out+1]=n(stage.TemperatureF)..' F: '..label..suffix
            end
        end
    end
    local m=mods and mods[r.id]
    if m then
        for _,group in ipairs({{'JEWELLERY MODIFIERS',m.Modifiers},{'ANOMALY VARIANT MODIFIERS',m.AnomalyVariantModifiers}}) do
            if #(group[2] or {})>0 then
                out[#out+1]=''; out[#out+1]=group[1]
                for _,e in ipairs(group[2]) do
                    local v=e.Value or {}; local op=enum(v.Operation); local value=n(v.Value)
                    if op==1 or op=='Multiply' then value=value..'x'
                    elseif op==0 or op=='Add' then value=(type(v.Value)=='number' and v.Value>=0 and '+' or '')..value
                    else value=tostring(op or '?')..' '..value end
                    out[#out+1]=attr(e.Key)..': '..value
                end
            end
        end
    end
    if type(r.Description)=='string' and r.Description~='' then
        out[#out+1]=''; out[#out+1]='DESCRIPTION'; out[#out+1]=r.Description
    end
    return table.concat(out,'\n')
end
return M
