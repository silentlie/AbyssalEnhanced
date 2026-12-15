-- Targeted read-only extraction; use only explicitly requested snapshots.
local C=require('ale_core')
local M={}
local Composition=require('ale_composition')
local function full(o)
    o=C.unwrap(o)
    if C.valid(o) then return C.try(function() return o:GetFullName() end) end
end
local function scalar(o,k)
    return C.scalar(C.get(o,k))
end
local function collect(wanted)
    local found={}
    for k in pairs(wanted) do found[k]=C.array() end
    ForEachUObject(function(o)
        local name=full(o)
        if type(name)~='string' then return end
        local kind,path=name:match('^(%S+) (.+)$')
        if wanted[kind] and path and not path:find('Default__',1,true) and not path:find('REINST_',1,true) then
            found[kind][#found[kind]+1]={object=o,name=name,path=path}
        end
    end)
    for _,a in pairs(found) do table.sort(a,function(x,y) return x.name<y.name end) end
    return found
end
local function diagnostic(errors,source,field,err)
    errors[#errors+1]={source=source,field=field,error=tostring(err or 'unavailable')}
end
local function required(out,o,names,errors,source)
    for _,k in ipairs(names) do
        out[k]=scalar(o,k)
        if out[k]==nil then diagnostic(errors,source,k) end
    end
end
local entryFields={
    Ore='Ore_19_039FDD7E4570C21605420C9888E2309D',
    CostFactorLower='CostFactor_Lower_24_E633C65A4034298485FEC680FD8FD59B',
    CostFactorUpper='CostFactor_Upper_25_270D7A9D49BB96082AB289982E33BA1D',
    OverrideCost='OverrideCost_28_837647E844DCE021DBEB749F4B790569',
    CostPerVoxelOverride='CostPerVoxel_Override_43_E63FF21E450E865CF9C4308D9C52E654',
    OverrideCurrencyType='OverrideCurrencyType_29_708B68C64260B7B29B634D8DCC6080A5',
    CurrencyTypeOverride='CurrencyType_Override_9_FD421E0540C626A4DC2DD8A70A1FB00C',
    SpawnWeight='SpawnWeight_18_5EBE0E544271E118FDDAD286E86A483A',
    SumReputationLow='SumReputation_Low_38_8631948A406D229D9F32A2A79AD21FE6',
    SumReputationHigh='SumReputation_High_39_8F73457F4D201E042597E48B219D941A',
    CampReputationLow='CampReputation_Low_40_B1D27FC1456D1045485534A0E81CED1F',
    CampReputationHigh='CampReputation_High_41_93BA7C7E4AA5F00C63CDCB94E8E382F1'
}
local function array(o,k,fn,errors,source)
    local a,err=C.sequence(C.get(o,k),fn)
    if not a then diagnostic(errors,source,k,err) end
    return a
end
function M.sources()
    local report={schema=2,source='loaded assets only; not live merchant stock',merchants=C.array(),lines=C.array(),ores=C.array(),errors=C.array()}
    local found=collect({PDA_IntEnt_OreMerchant_C=true,PDA_OreSupplyLine_C=true})
    local seenOre={}
    local function readOre(o,ref)
        if seenOre[ref] then return end
        seenOre[ref]=true
        local r={asset=ref}
        required(r,o,{'Name','OreIndex','CostPerVoxel','InitialCondition'},report.errors,ref)
        r.composition=Composition.read(o,ref,report.errors)
        report.ores[#report.ores+1]=r
    end
    local function readEntries(o,source)
        local i=0
        return array(o,'SOreEntry',function(row)
            i=i+1
            local r={index=i-1}
            for k,raw in pairs(entryFields) do
                local v=C.get(row,raw)
                r[k]=C.scalar(v)
                if k=='Ore' then
                    local ref=full(v)
                    if ref then r.Ore=ref; readOre(C.unwrap(v),ref) end
                end
                -- Validate conditional fields after the flags have been read (pairs order is unspecified).
                if r[k]==nil and k~='CurrencyTypeOverride' and k~='CostPerVoxelOverride' then diagnostic(report.errors,source,'SOreEntry['..(i-1)..'].'..k) end
            end
            if r.OverrideCost==true and r.CostPerVoxelOverride==nil then diagnostic(report.errors,source,'SOreEntry['..(i-1)..'].CostPerVoxelOverride') end
            if r.OverrideCurrencyType==true and r.CurrencyTypeOverride==nil then diagnostic(report.errors,source,'SOreEntry['..(i-1)..'].CurrencyTypeOverride') end
            return r
        end,report.errors,source)
    end
    for _,x in ipairs(found.PDA_IntEnt_OreMerchant_C) do
        if x.path:find('/Game/AGCMC/',1,true)==1 and not x.path:find(':',1,true) then
            local r={asset=x.name}
            required(r,x.object,{'MaxGoodsPerDay','InspectFee','RelicChanceAddend','AnomalyVarintChanceAddend','Speculation'},report.errors,x.name)
            r.entries=readEntries(x.object,x.name)
            r.supplyLines=array(x.object,'SupplyLines',function(v)
                local ref=full(v) or C.scalar(v)
                if ref==nil then diagnostic(report.errors,x.name,'SupplyLines entry'); return {unavailable=true} end
                return {asset=ref}
            end,report.errors,x.name)
            report.merchants[#report.merchants+1]=r
        end
    end
    for _,x in ipairs(found.PDA_OreSupplyLine_C) do
        if x.path:find('/Game/AGCMC/',1,true)==1 and not x.path:find(':',1,true) then
            local r={asset=x.name}
            required(r,x.object,{'LineName','OpenLicenseLevel','MaxGoodsPerDay','CallPrice','PhoneNoShowChance','bFixedSupply','Speculation'},report.errors,x.name)
            r.OwnerMerchant=scalar(x.object,'OwnerMerchant')
            r.CallCurrencyType=scalar(x.object,'CallCurrencyType')
            r.entries=readEntries(x.object,x.name)
            report.lines[#report.lines+1]=r
        end
    end
    table.sort(report.ores,function(a,b) return a.asset<b.asset end)
    return report
end
function M.player()
    local r={schema=1,source='workshop runtime snapshot',errors=C.array()}
    local found=collect({BP_MineralHunterMgr_C=true,BP_QuestSubsystem_C=true})
    local managers={}
    for _,x in ipairs(found.BP_MineralHunterMgr_C) do
        if x.path:find('/Map_Game.Map_Game:PersistentLevel.',1,true) then managers[#managers+1]=x end
    end
    if #managers==1 then
        r.manager=managers[1].name
        local v,e=C.try(function() return managers[1].object:ReadLicenseLevel() end)
        if type(v)=='number' and v>=0 and v%1==0 then r.licenseLevel=v
        else diagnostic(r.errors,r.manager,'ReadLicenseLevel',e or 'non-integer result') end
    else diagnostic(r.errors,'player','manager','expected one workshop manager, found '..#managers) end
    -- Quest records are not necessarily active commissions: count only, never infer state.
    local qs={}
    for _,x in ipairs(found.BP_QuestSubsystem_C) do
        if x.path:find('/Engine/Transient.',1,true)==1 and x.path:find('BP_GCMCGameInstance_C_',1,true) then qs[#qs+1]=x end
    end
    if #qs==1 and r.manager then
        r.questSubsystem=qs[1].name
        local q=C.get(qs[1].object,'Quests')
        local n,e=C.try(function() return #q end)
        if type(n)=='number' then r.questRecords=n else diagnostic(r.errors,r.questSubsystem,'Quests',e) end
    else diagnostic(r.errors,'player','Quests','workshop context or unique quest subsystem unavailable') end
    return r
end
return M
