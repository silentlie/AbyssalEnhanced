local C=require('ale_core')
local P=require('ale_planning')
local L=require('ale_live')
local function obj(name,fields)
    fields=fields or {}; fields.IsValid=function() return true end; fields.GetFullName=function() return name end
    return fields
end
local prefix=' /Engine/Transient.GameEngine_1:BP_GCMCGameInstance_C_1.'
local quest=obj('BP_QuestSubsystem_C'..prefix..'Quest',{Quests={{CustomerRequest={RequestType=1,RewardCurrencyAmount=20,Conditions={{ConditionType=23,AcceptedMinerals={'Amethyst'},AcceptedColorFamilies={1}}}}},{DA_Quest=obj('Quest asset',{QuestName='Story'})}},RequestOfferGroups={Daily={GeneratedDay=1,Entries={{Request={RequestType=0,Conditions={}},bAccepted=false,bCompleted=false}}}}})
local item={Data_17_B034672D4F65A1A6CEF7DFB95097F2B0='/Game/Test',Num_18_9A541F8F48D46343BB1898BF747E488D=2,Details_16_08FF735E42DE547762A391ADC75E158A={Weight=5}}
local inv=obj('BP_CharacterSubsystem_C'..prefix..'Character',{Items={Gems={ItemDatas_3_28F8F1D544E3D5116DBFFAA42FE6A953={item}}}})
local method=obj('BPPDA_Item_FacetMethod_C /Game/AGCMC/Facet.Method',{AngleTolerance=2})
local score=obj('FacetResultSaveActor /Game/AGCMC/Maps/Map_Game.Map_Game:PersistentLevel.Score',{FacetResultScores={{MineralIndex=2,FinalScore=90}}})
local tool=obj('BPPDA_Item_Tool_C /Game/AGCMC/Tools.Tool',{RepairCurrencyCost=3})
local objects={quest,inv,method,score,tool}
function ForEachUObject(cb) for _,o in ipairs(objects) do cb(o) end end
local q=L.requests(); assert(#q.rows==2 and q.rows[1].conditions[1].AcceptedMinerals[1]=='Amethyst')
assert(q.rows[1].conditions[1].typeLabel=='Mineral_Color' and q.rows[1].conditions[1].acceptedColourLabels[1]=='Orange')
assert(q.rows[2].kind=='authored quest' and q.rows[2].QuestName=='Story')
assert(#q.offers==1 and q.offers[1].bAccepted==false and q.complete)
local d=L.inventory(); assert(#d.rows==1 and d.rows[1].count==2 and d.rows[1].details[1].value==5)
local f=L.facets(); assert(#f.rows==1 and #f.scores==1 and f.scores[1].FinalScore==90)
assert(#L.tools().rows==1)
local rows={{id='Amethyst',MineralName='Amethyst',GemRank=1,bHideInCodex=false,OreAsMaterial='Material_Crystal',AcidMultiplier=0.5},{id='Citrine',MineralName='Citrine',GemRank=2,bHideInCodex=false,OreAsMaterial='Material_Crystal',AcidMultiplier=1}}
assert(P.compare(rows[1],rows[2]):find('ratio: 2',1,true))
assert(#P.commission(rows,'','Crystal',2,2,'')==1)
assert(P.find(rows,'ameth').id=='Amethyst' and not P.find(rows,''))
local duplicate={{id='one',MineralName='Same'},{id='two',MineralName='Same'}}
assert(not P.find(duplicate,'Same') and P.find(duplicate,'two').id=='two')
assert(P.reference(rows,rows[1])=='Amethyst')
assert(P.reference(duplicate,duplicate[2])=='two')
local collision={{id='first',MineralName='second'},{id='second',MineralName='Other'}}
assert(P.reference(collision,collision[1])=='first')
assert(P.find(collision,P.reference(collision,collision[1])).id=='first')
local b=P.batch({ores={},lines={}},rows,{'Amethyst','Amethyst','Missing'},3)
assert(#b.items==2 and #b.items[1].candidates==0 and b.items[2].error)
local Model=require('ale_catalogue')
local m=Model.new(rows,{},3,function() return {ores={},lines={}} end)
m.sort='Rank'; m.descending=true; assert(Model.filter(m)[1].id=='Citrine')
-- Synthetic native colour call only: verify true/false preserved; never infer full eligibility.
local dt={ForEachRow=function(_,cb) cb('Amethyst',{bHideInCodex=false,GemRank=1,Color={R=1}}); cb('Citrine',{bHideInCodex=false,GemRank=1,Color={R=0}}) end,IsValid=function() return true end}
function StaticFindObject(path)
    if path:find('RequestConditionLibrary',1,true) then return obj('Library',{MatchesRequestColor=function(_,cond,color) return color.R==1 end}) end
    if path:find('DT_MineralMaterial',1,true) then return dt end
end
local native=L.nativeColour(1,1); assert(#native.rows==2 and native.rows[1].match==true and native.rows[2].match==false)
quest.Quests[1].CustomerRequest.Conditions[1].ConditionType=2
assert(#L.nativeColour(1,1).rows==0)
local Display=require('ale_display')
assert(Display.itemName({details={{key='MineralRowName',value='Amethyst'}}},rows)=='Amethyst (faceted gem)')
assert(Display.name('/Game/A.FacetMethod_OldSingleCut')=='Old Single Cut')
objects={}
assert(#L.requests().errors>0 and #L.inventory().errors>0)
print('Live readers, native colour mock, extraction comparison, manual filters and batch planning passed')
