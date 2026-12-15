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
