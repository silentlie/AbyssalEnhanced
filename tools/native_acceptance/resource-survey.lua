-- Staged CI module: render a paginated gallery of actual loaded game assets.
-- No raw texture/font exports, actor spawning, save writes or asset mutations.
local C=require('ale_core')
local V=require('ale_widgets')
local Theme=require('ale_theme')
local M={}
local root
local inventory
local PAGE_SIZE=24
local function close()
    if C.valid(root) then root:RemoveFromParent() end
    root=nil
end
M.close=close
local function full(o) return C.scalar(C.unwrap(o)) end
local function leaf(p) return p:match('([^/]+)%.[^%.]+$') or p end
local function score(p)
    local l=p:lower()
    local n=0
    if l:find('/ui/',1,true) or l:find('/umg/',1,true) or l:find('/widget',1,true) or l:find('/hud',1,true) then n=n+8 end
    for _,k in ipairs({'icon','frame','border','panel','background','button','parchment','paper','gem','crystal','font','facet','tool','inventory','codex','ornament'}) do if l:find(k,1,true) then n=n+2 end end
    return n
end
local function resolve(entry)
    local o=C.try(StaticFindObject,entry.path)
    if C.valid(o) and full(o)==entry.kind..' '..entry.path then return o end
end
function M.scan()
    close()
    local result={scope='loaded game package objects; metadata only',textures=C.array(),fonts=C.array(),gemCandidates=C.array(),gemMeshCandidates=C.array(),gemMaterials=C.array(),renderTargets=C.array(),previewWidgets=C.array(),counts={},fontUse=C.array(),pageSize=PAGE_SIZE}
    local used={}
    ForEachUObject(function(o)
        local name=full(o)
        if type(name)~='string' then return end
        local kind,path=name:match('^(%S+) (.+)$')
        if kind=='TextBlock' or kind=='RichTextBlock' then
            local f=full(C.get(C.get(o,'Font'),'FontObject'))
            if type(f)=='string' and f:find('Font /Game/',1,true)==1 then used[f]=(used[f] or 0)+1 end
        end
        if not path or path:sub(1,6)~='/Game/' or path:find(':',1,true) then return end
        if kind~='Texture2D' and kind~='Font' and kind~='FontFace' and kind~='StaticMesh' and kind~='SkeletalMesh' and kind~='Material' and kind~='MaterialInstanceConstant' and kind~='TextureRenderTarget2D' and kind~='WidgetBlueprintGeneratedClass' then return end
        result.counts[kind]=(result.counts[kind] or 0)+1
        local item={kind=kind,path=path,name=leaf(path)}
        local lower=path:lower()
        if kind=='TextureRenderTarget2D' then
            local w=C.try(function() return o:Blueprint_GetSizeX() end);local h=C.try(function() return o:Blueprint_GetSizeY() end)
            if type(w)=='number' and type(h)=='number' then item.width=w;item.height=h end
            result.renderTargets[#result.renderTargets+1]=item
        elseif kind=='StaticMesh' and (lower:find('cut',1,true) or lower:find('gem',1,true) or lower:find('crystal',1,true)) then
            result.gemMeshCandidates[#result.gemMeshCandidates+1]=item
        elseif (kind=='Material' or kind=='MaterialInstanceConstant') and (lower:find('gem',1,true) or lower:find('crystal',1,true) or lower:find('facet',1,true)) then
            result.gemMaterials[#result.gemMaterials+1]=item
        elseif kind=='WidgetBlueprintGeneratedClass' and (lower:find('compmaterial',1,true) or lower:find('jewelrydesign',1,true)) then
            result.previewWidgets[#result.previewWidgets+1]=item
        end
        if kind=='Texture2D' and score(path)>=4 then
            item.score=score(path)
            local w=C.try(function() return o:Blueprint_GetSizeX() end);local h=C.try(function() return o:Blueprint_GetSizeY() end)
            if type(w)=='number' and type(h)=='number' then item.width=w;item.height=h end
            result.textures[#result.textures+1]=item
        elseif kind=='Font' then result.fonts[#result.fonts+1]=item end
        if (kind=='StaticMesh' or kind=='SkeletalMesh' or kind=='Material' or kind=='MaterialInstanceConstant' or kind=='TextureRenderTarget2D' or kind=='WidgetBlueprintGeneratedClass' or kind=='Texture2D') and
            (lower:find('gem',1,true) or lower:find('mineral',1,true) or lower:find('facet',1,true) or lower:find('crystal',1,true)) and
            (lower:find('icon',1,true) or lower:find('preview',1,true) or lower:find('render',1,true) or lower:find('cut',1,true) or lower:find('gemstone',1,true) or kind=='TextureRenderTarget2D') then
            result.gemCandidates[#result.gemCandidates+1]=item
        end
    end)
    table.sort(result.textures,function(a,b) if a.score~=b.score then return a.score>b.score end; return a.path<b.path end)
    table.sort(result.fonts,function(a,b)return a.path<b.path end)
    table.sort(result.gemCandidates,function(a,b) if a.kind~=b.kind then return a.kind<b.kind end;return a.path<b.path end)
    table.sort(result.gemMeshCandidates,function(a,b)return a.path<b.path end)
    table.sort(result.gemMaterials,function(a,b)return a.path<b.path end)
    table.sort(result.renderTargets,function(a,b)return a.path<b.path end)
    table.sort(result.previewWidgets,function(a,b)return a.path<b.path end)
    result.gemMeshCandidateCount=#result.gemMeshCandidates
    result.gemMaterialCount=#result.gemMaterials
    result.renderTargetCount=#result.renderTargets
    result.previewWidgetCount=#result.previewWidgets
    for name,count in pairs(used) do result.fontUse[#result.fontUse+1]={font=name,count=count} end
    table.sort(result.fontUse,function(a,b)return a.count>b.count end)
    result.gemCandidateCount=#result.gemCandidates
    while #result.gemCandidates>300 do table.remove(result.gemCandidates) end
    result.textureCount=#result.textures;result.fontCount=#result.fonts
    result.pages=math.ceil(result.textureCount/PAGE_SIZE)
    -- Bound the survey to prevent a changed game version overwhelming the CI runner.
    assert(result.pages<=40,'Resource survey exceeds 960 candidates; review limit')
    for i,t in ipairs(result.textures) do t.id=i;t.page=math.floor((i-1)/PAGE_SIZE)+1 end
    inventory=result
    return result
end
local function canvas(pc,title,subtitle)
    close()
    local lib=V.find('Default__WidgetBlueprintLibrary')
    root=lib:Create(pc,V.find('UserWidget'),pc)
    assert(C.valid(root),'Gallery root unavailable')
    local s={root=root,tree=StaticConstructObject(V.find('WidgetTree'),root)}
    assert(C.valid(s.tree),'Gallery widget tree unavailable')
    root.WidgetTree=s.tree
    s.canvas=V.create(s,'CanvasPanel');s.tree.RootWidget=s.canvas
    V.panel(s,0.015,0.018,0.985,0.982,Theme.brass)
    V.panel(s,0.02,0.023,0.98,0.977,Theme.panel)
    V.place(s,V.text(s,title,Theme.accent,24),0.035,0.03,0.965,0.087)
    V.place(s,V.text(s,subtitle,Theme.text,15),0.035,0.087,0.965,0.13)
    return s
end
local function attach()
    root:SetVisibility(0);root:AddToViewport(1200)
    assert(root:IsInViewport(),'Gallery not in viewport')
end
function M.page(pc,page)
    assert(inventory and page>=1 and page<=inventory.pages,'Invalid gallery page')
    local s=canvas(pc,'Native UI texture gallery | '..page..' / '..inventory.pages,'Original loaded textures; IDs map to ui-resource-survey.json. No image files extracted.')
    local report={page=page,entries=C.array()}
    for i=(page-1)*PAGE_SIZE+1,math.min(page*PAGE_SIZE,#inventory.textures) do
        local e=inventory.textures[i];local j=(i-1)%PAGE_SIZE
        local col,row=j%6,math.floor(j/6)
        local x,y=0.033+col*0.157,0.137+row*0.206
        V.panel(s,x,y,x+0.151,y+0.198,Theme.detail)
        local o=resolve(e)
        local entry={id=i,path=e.path,ok=false}
        if o then
            local ok,err=pcall(function()
                local img=V.create(s,'Image');img:SetBrushFromTexture(o,false)
                assert(full(C.get(C.get(img,'Brush'),'ResourceObject'))==e.kind..' '..e.path,'Brush mismatch')
                local pw,ph=0.137,0.136
                local ratio=(e.width or 1)/math.max(1,e.height or 1)
                local target=pw*1280/(ph*800)
                if ratio>target then ph=ph*target/ratio else pw=pw*ratio/target end
                local cx,cy=x+0.0755,y+0.072
                V.place(s,img,cx-pw/2,cy-ph/2,cx+pw/2,cy+ph/2)
            end)
            entry.ok=ok;if not ok then entry.error=tostring(err) end
        else entry.error='Reference no longer loaded' end
        V.place(s,V.text(s,string.format('%03d | %sx%s',i,e.width or '?',e.height or '?'),Theme.accent,15),x+0.002,y+0.141,x+0.149,y+0.166)
        V.place(s,V.text(s,e.name:sub(1,42),Theme.text,12),x+0.002,y+0.165,x+0.149,y+0.198)
        report.entries[#report.entries+1]=entry
    end
    attach();return report
end
function M.fonts(pc)
    assert(inventory,'Scan first')
    local s=canvas(pc,'Native font specimens','Readability test: letters, digits, punctuation. Font names at left use existing readable engine font.')
    local report={entries=C.array()}
    local count=#inventory.fonts
    assert(count<=12,'More fonts than specimen grid supports; paginate')
    for i,e in ipairs(inventory.fonts) do
        local y=0.14+(i-1)*(0.82/math.max(1,count)); local h=0.82/math.max(1,count)
        V.panel(s,0.034,y,0.966,y+h-0.004,Theme.detail)
        V.place(s,V.text(s,e.name,Theme.text,14),0.04,y+0.005,0.31,y+h-0.006)
        local label=V.text(s,'Amethyst | Catalogue 0123456789 Aa Zz + / %',Theme.accent,22)
        local o=resolve(e)
        local ok,err=pcall(function()
            assert(o,'Font unavailable')
            local f=label.Font;f.FontObject=o;label:SetFont(f)
            assert(full(C.get(label.Font,'FontObject'))==e.kind..' '..e.path,'Font mismatch')
        end)
        V.place(s,label,0.32,y+0.005,0.96,y+h-0.006)
        report.entries[#report.entries+1]={path=e.path,ok=ok,error=not ok and tostring(err) or nil}
    end
    attach();return report
end
return M
