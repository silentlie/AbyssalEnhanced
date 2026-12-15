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
