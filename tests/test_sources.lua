-- Run from repository root: lua tests/test_sources.lua
package.path='AbyssalEnhanced/Scripts/?.lua;'..package.path
local C=require('ale_core')
local function obj(name,fields)
    fields=fields or {}
    fields.IsValid=function() return true end
    fields.GetFullName=function() return name end
    return fields
end
local ore=obj('BPPDA_Ore_C /Game/AGCMC/Test.Ore',{Name='Test ore',OreIndex=1,CostPerVoxel=2,InitialCondition=0})
local entry={Ore_19_039FDD7E4570C21605420C9888E2309D=ore,SpawnWeight_18_5EBE0E544271E118FDDAD286E86A483A=3}
local line=obj('PDA_OreSupplyLine_C /Game/AGCMC/Test.Line',{LineName='Test line',OpenLicenseLevel=2,SOreEntry={entry}})
local merchant=obj('PDA_IntEnt_OreMerchant_C /Game/AGCMC/Test.Merchant',{SOreEntry={entry},SupplyLines={line}})
local manager=obj('BP_MineralHunterMgr_C /Game/AGCMC/Maps/Map_Game.Map_Game:PersistentLevel.Manager',{ReadLicenseLevel=function() return 2 end})
local quest=obj('BP_QuestSubsystem_C /Engine/Transient.GameEngine_1:BP_GCMCGameInstance_C_1.Quest',{Quests={{},{}}})
local objects={merchant,line,manager,quest}
function ForEachUObject(cb) for _,o in ipairs(objects) do cb(o) end end
local T=require('ale_sources')
local d=T.sources()
assert(#d.merchants==1 and #d.lines==1 and #d.ores==1)
assert(d.lines[1].OpenLicenseLevel==2 and d.lines[1].entries[1].SpawnWeight==3)
assert(d.merchants[1].supplyLines[1].asset==line:GetFullName())
assert(#d.errors>0)
local p=T.player()
assert(p.licenseLevel==2 and p.questRecords==2 and #p.errors==0)
objects={}
p=T.player()
assert(p.licenseLevel==nil and #p.errors>0)
print('Targeted source reader mock tests passed')
