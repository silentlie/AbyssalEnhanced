-- Pure catalogue state. Filters are exact; availability means licence-only pool evidence.
local C=require('ale_core')
local W=require('ale_where')
local M={}
function M.new(rows,mods,licence,getSources)
    local s={rows=rows,mods=mods,licence=licence,getSources=getSources,query='',family='',rank=0,available=false,selected=nil}
    s.families={''}; s.ranks={0}
    local seenF,seenR={},{}
    for _,r in ipairs(C.search(rows,'',{gems=true})) do
        local f=C.family(r)
        if f~='' and not seenF[f] then seenF[f]=true; s.families[#s.families+1]=f end
        if not seenR[r.GemRank] then seenR[r.GemRank]=true; s.ranks[#s.ranks+1]=r.GemRank end
    end
    table.sort(s.families); table.sort(s.ranks)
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
        if (s.rank==0 or r.GemRank==s.rank) and (not s.available or s.availableIds[r.id]) then out[#out+1]=r end
    end
    local found=false
    for _,r in ipairs(out) do if r.id==s.selected then found=true; break end end
    if not found then s.selected=out[1] and out[1].id or nil end
    return out
end
function M.cycle(values,value)
    for i,v in ipairs(values) do if v==value then return values[i%#values+1] end end
    return values[1]
end
function M.detail(s,r)
    if not r then return 'No matching gemstones.' end
    return C.detail(r,s.mods)
end
return M
