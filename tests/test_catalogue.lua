local M=require('ale_catalogue')
local function row(id,family,rank,hidden)
    return {id=id,MineralName=id,OreAsMaterial='Material_'..family,GemRank=rank,bHideInCodex=hidden}
end
local rows={row('Amethyst','Crystal',1,false),row('Ruby','NobleCrystal',3,false),row('Hidden','Crystal',1,true)}
local report={ores={{asset='ore',composition={pools={GemPool={{MineralName='Amethyst',Weight=1}}}}}},lines={{asset='line',OpenLicenseLevel=1,entries={{Ore='ore',SpawnWeight=1}}}}}
local loads=0
local s=M.new(rows,{},1,function() loads=loads+1; return report end)
assert(#M.filter(s)==2 and s.selected=='Amethyst' and loads==0)
s.family='NobleCrystal'; assert(#M.filter(s)==1 and s.selected=='Ruby')
s.rank=1; assert(#M.filter(s)==0 and s.selected==nil)
s.rank=0; s.family=''; s.query='ameth'; assert(#M.filter(s)==1)
s.query=''; s.available=true; assert(#M.filter(s)==1 and loads==1)
assert(#M.sources(s,rows[1],false)==1 and loads==1)
assert(M.cycle({0,1,3},3)==0)
print('Catalogue filters, selection and source cache passed')

local P=require('ale_presentation')
rows[1].Color={R=0.18,G=0,B=1}; rows[2].Color={R=1,G=0,B=0}
s=M.new(rows,{},1,function() return report end)
s.colour='Purple'; assert(#M.filter(s)==1 and s.selected=='Amethyst')
s.colour=''; rows[1].Price=0.045000001788139; rows[2].Price=0.01
s.sort='Price'; assert(M.filter(s)[1].id=='Ruby')
M.reset(s); assert(s.sort=='Name' and not s.available and s.colour=='')
assert(P.number(0.045000001788139)=='0.045' and P.number(1.0199999809265)=='1.02')
assert(P.number(nil)=='?' and P.number(0)=='0')
local cat,hex=P.colour({Color={R=1,G=0,B=0}}); assert(cat=='Red' and hex=='#FF0000')
assert(P.colour({})=='Unknown')
rows[1].HeatStages={{TemperatureF=850,Effects={{Type=4,Value=0,TargetMineral='Citrine'}}},{TemperatureF=1000,Effects={{Type=0,Value=0.8000000119,TargetMineral='None'}}}}
local d=P.detail(rows[1],{Amethyst={Modifiers={{Key='MaterialGain',Value={Operation=1,Value=1.0199999809265}}}}})
assert(d:find('850 F: Convert -> Citrine',1,true))
assert(d:find('1000 F: Disintegrate 0.8',1,true) and not d:find('None',1,true))
assert(d:find('Material Gain: 1.02x',1,true))
print('Display colour, sorting, reset and formatted details passed')
