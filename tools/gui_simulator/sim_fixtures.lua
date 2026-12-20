-- Small synthetic fixtures, not copied game assets or player records.
local C=require('ale_core')
local M={}
local function mineral(id,family,rank,h,t,p,colour,acid)
    return {id=id,MineralName=id,OreAsMaterial='Material_'..family,GemRank=rank,bHideInCodex=false,
        Hardness=h,Toughness=t,Price=p,PhysicalMultiplier=1,AcidMultiplier=acid or 1,
        AwarenessGrowth=0,Color={R=colour[1],G=colour[2],B=colour[3],A=1}}
end
M.rows={
    mineral('Agate','JadeLike',2,6,2,0.1,{0.6,0.2,0.05}),
    mineral('Amethyst','Crystal',1,4,1,0.045,{0.18,0,1},0.5),
    mineral('Aquamarine','NobleCrystal',3,6,2,0.6,{0.1,0.7,0.8}),
    mineral('Citrine','Crystal',1,4,1,0.053,{1,0.7,0.2},0.5),
    mineral('Diamond','Diamond',5,10,3,3,{0.95,0.95,0.95}),
    mineral('Emerald','NobleCrystal',3,7,2,1.5,{0,0.5,0.1}),
    mineral('Garnet','NobleCrystal',2,5,2,0.2,{0.6,0.02,0.01}),
    mineral('Lapis Lazuli','JadeLike',2,5,2,0.3,{0.01,0.1,0.65}),
    mineral('Ruby','Corundum',4,9,3,2,{0.9,0.02,0.05}),
    mineral('Sapphire','Corundum',4,9,3,2.1,{0.01,0.05,0.7}),
    mineral('Spinel','NobleCrystal',3,7,2,0.8,{0.9,0.35,0.45}),
    mineral('Turquoise','JadeLike',2,5,2,0.25,{0.02,0.5,0.5}),
    mineral('Calcite','Rock',0,2,1,0.01,{0.8,0.8,0.8},2)
}
if os.getenv('ALE_SIM_STRESS')=='1' then
    for i=1,94 do
        M.rows[#M.rows+1]=mineral(string.format('Workshop specimen %03d with long mineral name',i),'NobleCrystal',i%9+1,i%8+1,i%4+1,0.1*i,{0.2,0.6,0.3})
    end
end
M.rows[2].HeatStages={{TemperatureF=850,Effects={{Type=4,TargetMineral='Citrine'}}}}
M.mods={Amethyst={Modifiers={{Key='MaterialGain',Value={Operation=1,Value=1.02}}}}}
local sources={ores={},lines={},errors={}}
for i,r in ipairs(M.rows) do
    if r.GemRank>0 then
        local ore='SimulatedOre'..i
        sources.ores[#sources.ores+1]={asset=ore,Name='Example ore '..i,composition={pools={GemPool={{MineralName=r.id,Weight=1}}}}}
        sources.lines[#sources.lines+1]={asset='ExampleLine'..i,LineName='Supply '..i,OwnerMerchant='Example merchant',OpenLicenseLevel=r.GemRank,entries={{Ore=ore,SpawnWeight=1,index=1}}}
    end
end
function M.sources() return sources end
function M.install()
    local Live=require('ale_live')
    Live.requests=function() return {kind='Synthetic quest snapshot',rows={{index=1,kind='request',typeLabel='Gem',DeadlineDay=7,RewardCurrencyAmount=50,conditions={{typeLabel='Mineral_Color',colourLabel='Purple'},{typeLabel='Gem_MinWeight',FloatValue=3}}}},offers={{kind='request',typeLabel='Ore',bAccepted=false,bCompleted=false,conditions={}}},errors={}} end
    Live.inventory=function() return {kind='Synthetic inventory',rows={{asset='/Game/Example.FacetedGem',count=1,price=40,group='Gem',details={{key='MineralRowName',value='Amethyst'},{key='Weight',value=4}}},{asset='/Game/Example.FacetMethod_French',count=1,group='Facet',details={{key='FaceNum',value=14},{key='SellPriceAddendFactor',value=0.5}}}},errors={}} end
    Live.facets=function() return {kind='Synthetic facets',rows={{asset='/Game/Example.FacetMethod_French',AngleTolerance=2,DistanceTolerance=0.1}},scores={{FacetTechnique='French',MineralIndex=2,FinalScore=92}},errors={}} end
    Live.tools=function() return {kind='Synthetic tools',rows={{asset='/Game/Example.Tool_Hammer',RepairCurrencyCost=10,MaxRepairTime=2,CanRepair=true,CanUpgrade=false}},errors={}} end
    local Config=require('ale_config')
    local prefs=Config.defaults()
    Config.get=function() return prefs end
    Config.save=function() return 'simulation only (no file written)' end
    require('ale_runtime').write=function(prefix) return 'simulation only: '..prefix..'.json' end
end
return M
