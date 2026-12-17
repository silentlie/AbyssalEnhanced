-- CI-only discovery and display of existing game resources. Never exported as raw assets.
local C=require('ale_core')
local V=require('ale_widgets')
local R=require('ale_runtime')
local Theme=require('ale_theme')
local M={}
local root
local function full(o)
    return C.scalar(C.unwrap(o))
end
local function gamePath(p)
    return type(p)=='string' and p:sub(1,6)=='/Game/' and not p:find(':',1,true)
end
local function uiScore(p)
    local l=p:lower()
    local score=0
    if l:find('/ui/',1,true) or l:find('/umg/',1,true) or l:find('/widget',1,true) or l:find('/hud',1,true) then score=score+8 end
    for _,k in ipairs({'icon','frame','border','panel','background','button','parchment','paper','gem','crystal','font','facet','tool','inventory','codex','ornament'}) do
        if l:find(k,1,true) then score=score+2 end
    end
    return score
end
local function dimensions(o)
    local w=C.try(function() return o:Blueprint_GetSizeX() end)
    local h=C.try(function() return o:Blueprint_GetSizeY() end)
    if type(w)=='number' and type(h)=='number' then return w,h end
end
local kinds={Texture2D=true,Texture2DArray=true,Font=true,FontFace=true,SlateBrushAsset=true,
    Material=true,MaterialInstanceConstant=true,WidgetBlueprintGeneratedClass=true,
    CommonButtonStyle=true,CommonTextStyle=true,CommonBorderStyle=true}
function M.close()
    if C.valid(root) then root:RemoveFromParent() end
    root=nil
end
function M.run(pc)
    M.close()
    local report={schema=1,scope='loaded game-package assets only; no raw extraction',counts={},assets=C.array(),
        mineralTextures=C.array(),samples=C.array(),errors=C.array()}
    local textures,fonts={},{}
    local function collect()
        ForEachUObject(function(o)
            local name=full(o)
            if type(name)~='string' then return end
            local kind,path=name:match('^(%S+) (.+)$')
            if not kinds[kind] or not gamePath(path) then return end
            report.counts[kind]=(report.counts[kind] or 0)+1
            local entry={kind=kind,path=path,uiScore=uiScore(path)}
            if kind=='Texture2D' then
                if entry.uiScore>=4 then
                    entry.width,entry.height=dimensions(o)
                    textures[#textures+1]={entry=entry,object=o}
                end
            elseif kind=='Font' then fonts[#fonts+1]={entry=entry,object=o} end
            report.assets[#report.assets+1]=entry
        end)
    end
    local ok,e=pcall(collect)
    if not ok then report.errors[#report.errors+1]='Loaded object scan: '..tostring(e) end
    table.sort(report.assets,function(a,b) if a.uiScore~=b.uiScore then return a.uiScore>b.uiScore end;return a.path<b.path end)
    table.sort(textures,function(a,b) if a.entry.uiScore~=b.entry.uiScore then return a.entry.uiScore>b.entry.uiScore end;return a.entry.path<b.entry.path end)
    table.sort(fonts,function(a,b) return a.entry.path<b.entry.path end)
    local mineralCandidates={}
    local readOk,readErr=pcall(function()
        local dt=R.table('DT_MineralMaterial')
        dt:ForEachRow(function(id,row)
            local raw=C.get(row,'Texture')
            local ref=full(raw)
            local obj=C.unwrap(raw)
            if type(ref)=='string' and ref~='' then
                local kind,path=ref:match('^(%S+) (.+)$')
                local entry={id=tostring(id),name=C.scalar(C.get(row,'MineralName')),reference=ref,
                    loaded=C.valid(obj),kind=kind}
                report.mineralTextures[#report.mineralTextures+1]=entry
                if kind=='Texture2D' and gamePath(path) and C.valid(obj) then
                    local rank=C.scalar(C.get(row,'GemRank'))
                    if type(rank)=='number' and rank>0 and C.scalar(C.get(row,'bHideInCodex'))==false then
                        local info={kind=kind,path=path,label=entry.name or tostring(id)}
                        info.width,info.height=dimensions(obj)
                        mineralCandidates[#mineralCandidates+1]={entry=info,object=obj}
                    end
                end
            end
        end)
    end)
    if not readOk then report.errors[#report.errors+1]='Mineral texture scan: '..tostring(readErr) end
    table.sort(report.mineralTextures,function(a,b)return a.id<b.id end)
    table.sort(mineralCandidates,function(a,b)
        local function rank(x) local n=x.entry.label:lower();return (n=='amethyst' and 0) or (n=='citrine' and 1) or (n=='ruby' and 2) or 3 end
        local ar,br=rank(a),rank(b); if ar~=br then return ar<br end; return a.entry.label<b.entry.label
    end)
    report.mineralTextureCount=#report.mineralTextures
    report.loadedGemTextureCount=#mineralCandidates
    report.loadedUICandidateCount=#textures
    -- Bound output size; prioritize UI candidates and preserve per-class totals.
    while #report.assets>300 do table.remove(report.assets) end
    local previewOk,previewErr=pcall(function()
        local lib=V.find('Default__WidgetBlueprintLibrary')
        root=lib:Create(pc,V.find('UserWidget'),pc)
        assert(C.valid(root),'Preview root unavailable')
        local s={root=root,tree=StaticConstructObject(V.find('WidgetTree'),root)}
        assert(C.valid(s.tree),'Preview tree unavailable')
        root.WidgetTree=s.tree
        s.canvas=V.create(s,'CanvasPanel');s.tree.RootWidget=s.canvas
        V.panel(s,0.035,0.035,0.965,0.965,Theme.brass)
        V.panel(s,0.04,0.04,0.96,0.96,Theme.panel)
        V.place(s,V.text(s,'ABYSSAL ENHANCED | Native resource probe',Theme.accent,24),0.06,0.055,0.94,0.12)
        V.place(s,V.text(s,'Existing loaded game textures referenced in new UMG Image widgets. Not extracted.',Theme.text,16),0.06,0.12,0.94,0.17)
        local picks,seen={},{}
        local function pick(list,limit)
            local count=0
            for _,x in ipairs(list) do
                if not seen[x.entry.path] and C.valid(x.object) then
                    seen[x.entry.path]=true;picks[#picks+1]=x;count=count+1
                    if count>=limit then break end
                end
            end
        end
        pick(mineralCandidates,3);pick(textures,6-#picks)
        for i,x in ipairs(picks) do
            local col=(i-1)%3;local row=math.floor((i-1)/3)
            local ax,ay=0.06+col*0.295,0.19+row*0.30
            V.panel(s,ax,ay,ax+0.275,ay+0.28,Theme.detail)
            local sample={kind=x.entry.kind,path=x.entry.path,label=x.entry.label or x.entry.path:match('([^/]+)$'),
                width=x.entry.width,height=x.entry.height}
            local imageOk,imageErr=pcall(function()
                local img=V.create(s,'Image')
                img:SetBrushFromTexture(x.object,false)
                local brush=C.get(img,'Brush')
                local resource=full(C.get(brush,'ResourceObject'))
                sample.brushResource=resource
                sample.referenceMatches=type(resource)=='string' and resource:find(x.entry.path,1,true)~=nil
                -- Letterbox known aspect ratio inside the preview tile.
                local iw,ih=x.entry.width or 1,x.entry.height or 1
                local pw,ph=0.23,0.195
                if iw>0 and ih>0 then
                    local ratio=iw/ih;local boxRatio=(pw*1280)/(ph*800)
                    if ratio>boxRatio then ph=ph*boxRatio/ratio else pw=pw*ratio/boxRatio end
                end
                local cx,cy=ax+0.1375,ay+0.105
                V.place(s,img,cx-pw/2,cy-ph/2,cx+pw/2,cy+ph/2)
            end)
            sample.setterOk=imageOk
            if not imageOk then sample.error=tostring(imageErr) end
            report.samples[#report.samples+1]=sample
            V.place(s,V.text(s,sample.label,Theme.text,15),ax+0.005,ay+0.21,ax+0.27,ay+0.28)
        end
        if #picks==0 then V.place(s,V.text(s,'No matching loaded textures found; investigate asset registry next.',Theme.text,18),0.08,0.25,0.92,0.35) end
        if fonts[1] then
            local f=fonts[1];local sample={kind='Font',path=f.entry.path}
            local okFont,errFont=pcall(function()
                local label=V.text(s,'Native font sample | Abyssal Enhanced 0123456789',Theme.accent,22)
                local font=label.Font;font.FontObject=f.object;label:SetFont(font)
                sample.fontResource=full(C.get(label.Font,'FontObject'))
                sample.referenceMatches=type(sample.fontResource)=='string' and sample.fontResource:find(f.entry.path,1,true)~=nil
                V.place(s,label,0.06,0.80,0.94,0.88)
            end)
            sample.setterOk=okFont;if not okFont then sample.error=tostring(errFont) end
            report.samples[#report.samples+1]=sample
        else V.place(s,V.text(s,'No loaded game Font assets found (FontFace alone is not a UFont).',Theme.text,16),0.06,0.81,0.94,0.87) end
        V.place(s,V.text(s,'CI-only preview | No existing game widgets, materials or saves modified',Theme.text,16),0.06,0.89,0.94,0.94)
        root:SetVisibility(0);root:AddToViewport(1200)
        assert(root:IsInViewport(),'Preview not in viewport')
    end)
    report.previewAttached=previewOk
    if not previewOk then report.errors[#report.errors+1]='Preview: '..tostring(previewErr);pcall(M.close) end
    return report
end
return M
