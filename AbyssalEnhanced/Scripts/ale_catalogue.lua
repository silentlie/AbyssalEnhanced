-- Pure catalogue state. Filters are exact; availability means licence-only pool evidence.
local C=require('ale_core')
local W=require('ale_where')
local P=require('ale_presentation')
local M={}
function M.new(rows,mods,licence,getSources)
    local s={rows=rows,mods=mods,licence=licence,getSources=getSources,query='',family='',rank=0,available=false,selected=nil,colour='',sort='Name',descending=false}
    s.families={''}; s.ranks={0}; s.colours={''}; s.sorts={'Name','Rank','Hardness','Toughness','Price','Acid'}
    local seenF,seenR,seenC={},{},{}
    for _,r in ipairs(C.search(rows,'',{gems=true})) do
        local f=C.family(r)
        if f~='' and not seenF[f] then seenF[f]=true; s.families[#s.families+1]=f end
        local colour=P.colour(r)
        if not seenC[colour] then seenC[colour]=true; s.colours[#s.colours+1]=colour end
        if not seenR[r.GemRank] then seenR[r.GemRank]=true; s.ranks[#s.ranks+1]=r.GemRank end
    end
    table.sort(s.families); table.sort(s.ranks); table.sort(s.colours)
    return s
end
function M.sources(s,r,all)
    if not s.report then s.report=s.getSources() end
    return W.find(s.report,{r},s.licence,all)
end
function M.filter(s)
    if s.available and not s.availableIds then
        if not s.report then s.report=s.getSources() end
        s.availableIds={}
        for _,x in ipairs(W.find(s.report,C.search(s.rows,'',{gems=true}),s.licence,false)) do s.availableIds[x.id]=true end
    end
    local out={}
    for _,r in ipairs(C.search(s.rows,s.query,{gems=true,family=s.family~='' and s.family or nil})) do
        if (s.rank==0 or r.GemRank==s.rank) and (not s.available or s.availableIds[r.id]) and (s.colour=='' or P.colour(r)==s.colour) then out[#out+1]=r end
    end
    local field=({Rank='GemRank',Hardness='Hardness',Toughness='Toughness',Price='Price',Acid='AcidMultiplier'})[s.sort]
    if field then table.sort(out,function(a,b)
        local av,bv=a[field],b[field]
        if type(av)=='number' and type(bv)~='number' then return true end
        if type(av)~='number' and type(bv)=='number' then return false end
        if type(av)=='number' and av~=bv then if s.descending then return av>bv else return av<bv end end
        local an,bn=C.name(a):lower(),C.name(b):lower()
        return an==bn and a.id<b.id or an<bn
    end) end
    if s.sort=='Name' and s.descending then table.sort(out,function(a,b) local an,bn=C.name(a):lower(),C.name(b):lower(); if an==bn then return a.id>b.id end; return an>bn end) end
    local found=false
    for _,r in ipairs(out) do if r.id==s.selected then found=true; break end end
    if not found then s.selected=out[1] and out[1].id or nil end
    return out
end
function M.cycle(values,value)
    for i,v in ipairs(values) do if v==value then return values[i%#values+1] end end
    return values[1]
end
function M.reset(s)
    s.query=''; s.family=''; s.rank=0; s.colour=''; s.sort='Name'; s.available=false; s.descending=false
end
function M.snapshot(s)
    return {query=s.query,family=s.family,rank=s.rank,colour=s.colour,sort=s.sort,available=s.available,selected=s.selected,descending=s.descending}
end
function M.restore(s,saved)
    if not saved then return end
    local function has(values,v) for _,x in ipairs(values) do if x==v then return true end end end
    if type(saved.query)=='string' then s.query=saved.query end
    if has(s.families,saved.family) then s.family=saved.family end
    if has(s.ranks,saved.rank) then s.rank=saved.rank end
    if has(s.colours,saved.colour) then s.colour=saved.colour end
    if has(s.sorts,saved.sort) then s.sort=saved.sort end
    if type(saved.available)=='boolean' then s.available=saved.available end
    if type(saved.descending)=='boolean' then s.descending=saved.descending end
    if type(saved.selected)=='string' then s.selected=saved.selected end
end
function M.detail(s,r)
    if not r then return 'No matching gemstones.' end
    return P.detail(r,s.mods)
end
return M
