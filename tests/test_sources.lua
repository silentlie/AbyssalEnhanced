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
ore.GemPool={{MineralName='Amethyst',Weight=2}}
ore.SDFGemConfigs={{LocalDesignRole=0,LocalConfig={SpawnChance=0.5,MineralPool={{MineralName='Citrine',Weight=1}}}}}
local entry={Ore_19_039FDD7E4570C21605420C9888E2309D=ore,SpawnWeight_18_5EBE0E544271E118FDDAD286E86A483A=3,OverrideCost_28_837647E844DCE021DBEB749F4B790569=false,OverrideCurrencyType_29_708B68C64260B7B29B634D8DCC6080A5=false}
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
assert(d.ores[1].composition.pools.GemPool[1].MineralName=='Amethyst')
assert(d.ores[1].composition.SDFGemConfigs[1].localConfig.MineralPool[1].MineralName=='Citrine')
for _,err in ipairs(d.errors) do assert(not err.field:find('CostPerVoxelOverride',1,true)) end
entry.OverrideCost_28_837647E844DCE021DBEB749F4B790569=true
local missing=T.sources()
local found=false
for _,err in ipairs(missing.errors) do if err.field:find('CostPerVoxelOverride',1,true) then found=true end end
assert(found)
entry.CostPerVoxel_Override_43_E63FF21E450E865CF9C4308D9C52E654=0
local fixed=T.sources()
assert(fixed.lines[1].entries[1].CostPerVoxelOverride==0)
for _,err in ipairs(fixed.errors) do assert(not err.field:find('CostPerVoxelOverride',1,true)) end
local p=T.player()
assert(p.licenseLevel==2 and p.questRecords==2 and #p.errors==0)
objects={}
p=T.player()
assert(p.licenseLevel==nil and #p.errors>0)
print('Targeted source reader mock tests passed')
