-- Explicit read-only snapshots of discovered UE5.7 game properties.
-- Do not retain UObject/struct handles between commands or frames.
local C=require('ale_core')
local R=require('ale_runtime')
local M={}
local function scalar(o,k) return C.scalar(C.get(o,k)) end
local function errorAt(d,k,e) d.errors[#d.errors+1]={field=k,error=tostring(e or 'unavailable')} end
local function report(kind) return {schema=1,kind=kind,rows=C.array(),errors=C.array()} end
local function full(o)
    o=C.unwrap(o)
    return C.valid(o) and C.try(function() return o:GetFullName() end) or nil
end
local function findMany(kind,context)
    local out={}
    ForEachUObject(function(o)
        local n=full(o)
        if type(n)=='string' and n:sub(1,#kind+1)==kind..' ' and
            not n:find('Default__',1,true) and not n:find('REINST_',1,true) and context(n) then
            out[#out+1]=o
        end
    end)
    return out
end
local function gameInstance(n)
    return n:find(' /Engine/Transient.',1,true) and n:find('BP_GCMCGameInstance_C_',1,true)
end
local function workshop(n) return n:find('/Map_Game.Map_Game:PersistentLevel.',1,true) end
local function asset(n) return n:find(' /Game/AGCMC/',1,true) and not n:find(':',1,true) end
local function one(d,kind,context)
    local a=findMany(kind,context)
    if #a~=1 then errorAt(d,kind,'expected one instance; found '..#a); return end
    return a[1]
end
local function seq(o,k,fn,d)
    local a,e=C.sequence(C.unwrap(C.get(o,k)),fn)
    if not a then errorAt(d,k,e) end
    return a
end
local function map(o,fn)
    assert(o~=nil,'missing map')
    if type(o)=='table' then for k,v in pairs(o) do fn(k,v) end
    else o:ForEach(function(k,v) fn(C.unwrap(k),C.unwrap(v)) end) end
end
local function scalars(o,k,d)
    return seq(o,k,function(v)
        local x=C.scalar(v)
        if x==nil then errorAt(d,k,'unsupported element'); return {unreadable=true} end
        return x
    end,d)
end
local function condition(v,d)
    local r=C.fields(v,{'ConditionType','FloatValue','IntValue','JewelryTypeValue','BoolValue','QualityValue','NameValue','DataAssetValue','bHideMineralNames','ColorFamily','FacetShape','MineralType'})
    for _,k in ipairs({'FloatRangeValue','IntRangeValue'}) do
        local a=C.get(v,k); if a~=nil then r[k]=C.fields(a,{'X','Y','Min','Max'}) end
    end
    r.AcceptedMinerals=scalars(v,'AcceptedMinerals',d)
    r.AcceptedColorFamilies=scalars(v,'AcceptedColorFamilies',d)
    if r.ConditionType==nil then errorAt(d,'ConditionType') end
    return r
end
function M.requests()
    local d=report('quest records; not necessarily active commissions')
    local o=one(d,'BP_QuestSubsystem_C',gameInstance); if not o then return d end
    local i=0
    local a=seq(o,'Quests',function(v)
        i=i+1
        local r=C.fields(v,{'Origin','RequestType','TextScenario','DeadlineDay','TimeLeft','RewardCurrencyAmount','RewardItemType','RewardItemAmount','ReputationReward','DepositCurrencyAmount','bCanAbandon'})
        r.index=i; r.conditions=seq(v,'Conditions',function(c) return condition(c,d) end,d)
        if r.RequestType==nil then errorAt(d,'Quests['..i..']','request type unavailable; record schema not verified') end
        return r
    end,d)
    if a then d.rows=a; d.complete=true end
    return d
end
local itemKeys={data='Data_17_B034672D4F65A1A6CEF7DFB95097F2B0',count='Num_18_9A541F8F48D46343BB1898BF747E488D',details='Details_16_08FF735E42DE547762A391ADC75E158A',price='Price_41_F5E48C544D681677211CA3975B2E0158'}
function M.inventory()
    local d=report('character Items map; excludes unverified world storage')
    local o=one(d,'BP_CharacterSubsystem_C',gameInstance); if not o then return d end
    d.player=C.fields(o,{'Energy','Awareness','CurrentLevel','SumReputationLevel'})
    local ok,e=pcall(function()
        map(C.unwrap(C.get(o,'Items')),function(k,v)
            local group=C.scalar(k)
            if group==nil then errorAt(d,'Items key'); group='Unknown' end
            local a=seq(v,'ItemDatas_3_28F8F1D544E3D5116DBFFAA42FE6A953',function(item)
                local ref=C.get(item,itemKeys.data)
                local r={group=group,asset=full(ref) or C.scalar(ref),count=scalar(item,itemKeys.count),price=scalar(item,itemKeys.price),details=C.array()}
                if not r.asset or r.count==nil then errorAt(d,'item identity/count') end
                local ok2,e2=pcall(function()
                    map(C.unwrap(C.get(item,itemKeys.details)),function(dk,dv)
                        local key,val=C.scalar(dk),C.scalar(dv)
                        if key~=nil then r.details[#r.details+1]={key=key,value=val,readable=val~=nil}
                        else errorAt(d,'item detail key') end
                    end)
                end)
                if not ok2 then errorAt(d,'item details',e2) end
                return r
            end,d)
            for _,r in ipairs(a or {}) do d.rows[#d.rows+1]=r end
        end)
    end)
    if not ok then errorAt(d,'Items',e) else d.complete=true end
    table.sort(d.rows,function(a,b) return tostring(a.asset or '')<tostring(b.asset or '') end)
    return d
end
function M.facets()
    local d=report('loaded facet definitions and workshop score records')
    for _,o in ipairs(findMany('BPPDA_Item_FacetMethod_C',asset)) do
        local r=C.fields(o,{'AngleTolerance','DistanceTolerance','Obsolete_VolumeRatioInBound'})
        r.asset=full(o); d.rows[#d.rows+1]=r
    end
    table.sort(d.rows,function(a,b) return a.asset<b.asset end)
    local o=one(d,'FacetResultSaveActor',workshop)
    if o then d.scores=seq(o,'FacetResultScores',function(v)
        return C.fields(v,{'FacetTechnique','MineralIndex','FinalScore'})
    end,d) end
    return d
end
function M.tools()
    local d=report('loaded tool definitions; no tool power formula assumed')
    for _,o in ipairs(findMany('BPPDA_Item_Tool_C',asset)) do
        local r=C.fields(o,{'MaxRepairTime','RepairCurrencyType','RepairCurrencyCost','CanUpgrade','CanRepair'})
        r.asset=full(o); d.rows[#d.rows+1]=r
    end
    table.sort(d.rows,function(a,b) return a.asset<b.asset end)
    return d
end
-- Deliberate, separate experiment on actual reflected structs. Not a full request matcher.
-- User chooses a request/condition index; we never infer that it is a colour condition.
function M.nativeColour(qi,ci)
    assert(type(qi)=='number' and qi>=1 and qi%1==0 and type(ci)=='number' and ci>=1 and ci%1==0,'Use positive record and condition indices')
    local d=report('native MatchesRequestColor for selected raw condition only')
    local o=one(d,'BP_QuestSubsystem_C',gameInstance); if not o then return d end
    local lib=StaticFindObject('/Script/GCMC.Default__RequestConditionLibrary')
    if not C.valid(lib) then errorAt(d,'RequestConditionLibrary'); return d end
    local index,found=0,false
    seq(o,'Quests',function(q)
        index=index+1
        if index==qi then
            local j=0
            seq(q,'Conditions',function(c)
                j=j+1
                if j==ci then
                    found=true
                    d.condition=condition(c,d)
                    local dt=R.table('DT_MineralMaterial')
                    dt:ForEachRow(function(id,row)
                        local rawColor=C.get(row,'Color')
                        if scalar(row,'bHideInCodex')==false and (scalar(row,'GemRank') or 0)>0 then
                            local ok,result=pcall(function() return lib:MatchesRequestColor(c,rawColor) end)
                            if ok and type(result)=='boolean' then
                                d.rows[#d.rows+1]={id=id,match=result}
                            else errorAt(d,id,ok and 'non-boolean result' or result) end
                        end
                    end)
                end
                return true
            end,d)
        end
        return true
    end,d)
    if not found then errorAt(d,'indices','record/condition not found') end
    return d
end
return M
