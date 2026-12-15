package.path='AbyssalEnhanced/Scripts/?.lua;'..package.path
local W=require('ale_where')
local ore={asset='Ore1',Name='Ore',composition={pools={MotherRock1Pool={{MineralName='Amethyst',Weight=1},{MineralName='None',Weight=1},{MineralName='Citrine',Weight=0}}},SDFGemConfigs={{localConfig={SpawnChance=0,MineralPool={{MineralName='Citrine',Weight=1}}},externalConfig={SpawnChance=1,MineralPool={{MineralName='Amethyst',Weight=1}}}}}}}
local e={Ore='Ore1',SpawnWeight=1,index=0}
local d={ores={ore},lines={{asset='L1',OwnerMerchant='Merchant1',OpenLicenseLevel=1,entries={e}},{asset='L5',OwnerMerchant='Merchant1',OpenLicenseLevel=5,entries={e}},{asset='L2',OwnerMerchant='Merchant1',OpenLicenseLevel=2,entries={{Ore='Ore1',SpawnWeight=0,index=0}}}},merchants={{asset='Merchant1',entries={e}}}}
local minerals={{id='Amethyst',MineralName='Amethyst'},{id='Citrine',MineralName='Citrine'}}
local r=W.find(d,minerals,3,false)
assert(#r==1 and r[1].id=='Amethyst' and r[1].level==1)
assert(r[1].pool=='MotherRock1Pool, SDF external')
assert(#W.find(d,minerals,3,true)==3)
assert(#W.find(d,minerals,nil,false)==0)
assert(W.line(r[1]):find('within licence',1,true))
print('Source finder tests passed')

local translated={mineral='Amethyst',ore='Gem name placeholder',oreAsset='BPPDA_Ore_C /Game/Example/Ore_R1_晶洞.Ore_R1_晶洞',owner='PDA_IntEnt_OreMerchant_C /Game/Example/OreMerchant_水晶商人.OreMerchant_水晶商人',line='Supply I',level=1,eligible=true,kind='line'}
assert(W.oreLabel(translated)=='R1 Geode')
assert(W.compact(translated):find('Crystal Merchant',1,true))
assert(W.oreLabel({ore='English Ore',oreAsset='Ore_R2_unknown'})=='English Ore (R2)')
print('Source label tests passed')

local locked=W.find(d,minerals,3,true)[2]
assert(W.compact(locked):find('Requires licence 5',1,true))
