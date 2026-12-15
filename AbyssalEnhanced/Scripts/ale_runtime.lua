local C=require('ale_core')
local M={}
local base='/Game/AGCMC/OreAndGem/'
local function find(path) return C.try(StaticFindObject,path) end
function M.table(name)
    local path=base..name; local dt=find(path..'.'..name)
    if not C.valid(dt) then
        dt=C.try(LoadAsset,path..'.'..name)
        if not C.valid(dt) then dt=find(path..'.'..name) end
    end
    if not C.valid(dt) then error('DataTable unavailable: '..path) end
    return dt
end
function M.read(name,convert)
    local dt=M.table(name); local rows=C.array(); local errors=C.array()
    dt:ForEachRow(function(id,row)
        local ok,v=pcall(convert,id,row)
        if ok then rows[#rows+1]=v else errors[#errors+1]={id=id,error=tostring(v)} end
    end)
    table.sort(rows,function(a,b) return a.id<b.id end)
    local n=C.try(function() return #dt end)
    if n and n~=#rows+#errors then errors[#errors+1]={error='row count mismatch',expected=n,observed=#rows} end
    return rows,errors,n
end
function M.catalogue()
    local minerals,errors,expected=M.read('DT_MineralMaterial',C.mineral)
    local modifiers,modErrors,modExpected=C.array(),C.array(),nil
    local ok,a,b,c=pcall(M.read,'DT_MineralModifiers',C.modifier)
    if ok then modifiers,modErrors,modExpected=a,b,c else modErrors[1]={error=tostring(a)} end
    local required={'MaterialIndex','MineralName','bHideInCodex','GemRank','Hardness','Toughness','Price','OreAsMaterial','PhysicalMultiplier','AcidMultiplier','HeatStages'}
    local missing=C.array(); local visible,gems=0,0
    for _,r in ipairs(minerals) do
        local absent=C.array(); for _,k in ipairs(required) do if r[k]==nil then absent[#absent+1]=k end end
        if #absent>0 then missing[#missing+1]={id=r.id,fields=absent} end
        if r.bHideInCodex==false then visible=visible+1; if (r.GemRank or 0)>0 then gems=gems+1 end end
    end
    for _,r in ipairs(modifiers) do if r.ModifiersError or r.AnomalyVariantModifiersError then modErrors[#modErrors+1]={id=r.id,error=r.ModifiersError or r.AnomalyVariantModifiersError} end end
    return {schema=1,source='UE4SS runtime',minerals=minerals,modifiers=modifiers,diagnostics={expectedMinerals=expected,expectedModifiers=modExpected,visible=visible,gems=gems,rowErrors=errors,modifierErrors=modErrors,missingRequiredFields=missing}}
end
local sequence=0
function M.write(prefix,data)
    sequence=sequence+1
    local name=prefix..'-'..os.date('%Y%m%d-%H%M%S')..'-'..sequence..'.json'
    local roots={'Mods/AbyssalEnhanced/output/','ue4ss/Mods/AbyssalEnhanced/output/','GCMC/Binaries/Win64/ue4ss/Mods/AbyssalEnhanced/output/'}
    local contents=C.json(data)..'\n'
    for _,root in ipairs(roots) do
        local path=root..name; local probe=io.open(path,'rb'); if probe then probe:close() else
            local f=io.open(path,'wb'); if f then local ok,err=f:write(contents); local closed,ce=f:close(); assert(ok and closed,err or ce or 'write failed'); return path end
        end
    end
    error('Cannot write output directory; check installation and permissions')
end
function M.discover() return require('ale_discovery').discover() end
return M
