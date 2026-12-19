-- CI-only item-preview discovery. No construction of game-owned widgets or actors,
-- no edits to shared materials/render targets; UI-only experiment on a new root.
local C=require('ale_core')
local M={}
local root
local base='/Game/AGCMC/UIMisc/Material/'
local candidates={target='TextureRenderTarget2D '..base..'RT_ShowItem.RT_ShowItem',
    material='Material '..base..'M_ItemShow.M_ItemShow',
    plain='MaterialInstanceConstant '..base..'MI_ItemShow_Plain.MI_ItemShow_Plain',
    codex='MaterialInstanceConstant '..base..'MI_ItemShow_CodexMineral.MI_ItemShow_CodexMineral',
    sketch='MaterialInstanceConstant '..base..'MI_ItemShow_Sketch.MI_ItemShow_Sketch'}
local function full(o)
    o=C.unwrap(o)
    if C.valid(o) then return C.try(function() return o:GetFullName() end) end
end
local function getName(o,k) return full(C.get(o,k)) end
local function owner(o) return full(C.try(function() return o:GetOuter() end)) end
local function itemHint(s)
    s=s:lower()
    return s:find('itemshow',1,true) or s:find('showitem',1,true) or s:find('itempreview',1,true)
end
local function materialInfo(o,name)
    local entry={name=name,parent=getName(o,'Parent')}
    local params=C.get(o,'TextureParameterValues')
    if params~=nil then
        local values,err=C.sequence(params,function(v)
            return {parameter=C.scalar(C.get(C.get(v,'ParameterInfo'),'Name')),
                resource=getName(v,'ParameterValue')}
        end)
        entry.textureParameters=values
        entry.textureParameterError=err
    end
    return entry
end
function M.scan(enumerate)
    local report={schema=1,metadataOnly=true,visited=0,assets={},producers=C.array(),
        consumers=C.array(),related=C.array(),otherCaptures=C.array()}
    local refs={}
    (enumerate or ForEachUObject)(function(o)
        report.visited=report.visited+1
        local name=full(o)
        if not name then return end
        for key,expected in pairs(candidates) do
            if name==expected then
                refs[key]=o
                report.assets[key]=materialInfo(o,name)
                if key=='target' then
                    report.assets[key].width=C.scalar(C.get(o,'SizeX'))
                    report.assets[key].height=C.scalar(C.get(o,'SizeY'))
                end
            end
        end
        local kind=name:match('^(%S+) ')
        if kind=='Image' and (name:match('[%.:]Image_ItemShow$') or
            name:match('[%.:]Image_CodexItem_ItemShow$') or name:match('[%.:]Image_CodexItem_Texture$')) then
            local brush=C.get(o,'Brush')
            local resource=C.unwrap(C.get(brush,'ResourceObject'))
            local path=full(resource)
            if path and path:match('^MaterialInstanceDynamic ') and name:find('/Engine/Transient',1,true)
                and C.try(function() return o:IsVisible() end)==true
                and (name:find('WBP_CharacterPage_Inventory_',1,true) or name:find('WBP_CharacterPage_Codex_',1,true)) then
                refs.dynamic=resource
                report.assets.dynamic=materialInfo(resource,path)
            end
            report.consumers[#report.consumers+1]={name=name,owner=owner(o),
                brushResource=getName(brush,'ResourceObject'),
                visibility=C.scalar(C.try(function() return o:GetVisibility() end)),
                visible=C.scalar(C.try(function() return o:IsVisible() end))}
        end
        if kind=='SceneCaptureComponent2D' or itemHint(name) then
            local target=getName(o,'TextureTarget')
            if target==candidates.target then
                report.producers[#report.producers+1]={name=name,owner=owner(o),target=target,
                    captureEveryFrame=C.scalar(C.get(o,'bCaptureEveryFrame')),
                    captureOnMovement=C.scalar(C.get(o,'bCaptureOnMovement'))}
            elseif kind=='SceneCaptureComponent2D' and #report.otherCaptures<100 then
                report.otherCaptures[#report.otherCaptures+1]={name=name,owner=owner(o),target=target}
            end
            if itemHint(name) and #report.related<300 then
                report.related[#report.related+1]={name=name,owner=owner(o),
                    capture=getName(o,'CaptureComponent2D') or getName(o,'SceneCaptureComponent2D'),
                    mesh=getName(o,'StaticMeshComponent'),target=target}
            end
        end
    end)
    return report,refs
end
function M.close()
    if C.valid(root) then
        root:RemoveFromParent()
        assert(not root:IsInViewport(),'Preview root remained attached')
    end
    root=nil
    return true
end
function M.open(pc)
    M.close()
    local report,refs=M.scan()
    report.metadataOnly=false
    report.scope='Read-only game object discovery; brush binding only on mod-owned temporary UMG images'
    report.samples=C.array()
    local V=require('ale_widgets')
    local Theme=require('ale_theme')
    local ok,err=pcall(function()
        local lib=V.find('Default__WidgetBlueprintLibrary')
        root=lib:Create(pc,V.find('UserWidget'),pc)
        assert(C.valid(root),'Temporary preview root unavailable')
        local s={root=root,tree=StaticConstructObject(V.find('WidgetTree'),root)}
        assert(C.valid(s.tree),'Preview tree unavailable')
        root.WidgetTree=s.tree
        s.canvas=V.create(s,'CanvasPanel');s.tree.RootWidget=s.canvas
        V.panel(s,0.05,0.05,0.95,0.95,Theme.panel)
        V.place(s,V.text(s,'Item preview feasibility | CI experiment',Theme.accent,24),0.07,0.07,0.93,0.13)
        V.place(s,V.text(s,'Reference only; game-owned producer and materials unchanged.',Theme.text,16),0.07,0.13,0.93,0.19)
        -- Each tile has an identical dark background; the unbound tile is a visual control.
        for i,key in ipairs({'plain','codex','target','dynamic','control'}) do
            local x=0.06+(i-1)*0.177
            V.panel(s,x,0.25,x+0.17,0.58,Theme.detail)
            local sample={key=key,available=refs[key]~=nil,expected=candidates[key] or full(refs[key])}
            if refs[key] then
                local img
                local success,failure=pcall(function()
                    img=V.create(s,'Image')
                    if key=='target' then
                        -- UImage.SetBrushFromTexture accepts UTexture2D, not render targets.
                        -- Reuse the new image's own Slate brush and set its resource explicitly.
                        local brush=img.Brush
                        brush.ResourceObject=refs[key]
                        brush.DrawAs=3 -- ESlateBrushDrawType.Image
                        img:SetBrush(brush)
                    else
                        img:SetBrushFromMaterial(refs[key])
                    end
                    sample.resource=getName(C.get(img,'Brush'),'ResourceObject')
                    assert(sample.resource==sample.expected,'Brush reference mismatch')
                    V.place(s,img,x+0.008,0.29,x+0.162,0.54)
                end)
                sample.bound=success
                if not success then
                    sample.error=tostring(failure)
                    if C.valid(img) then pcall(function() img:RemoveFromParent() end) end
                end
            else sample.bound=false end
            report.samples[#report.samples+1]=sample
            V.place(s,V.text(s,key,Theme.text,16),x,0.59,x+0.17,0.66)
        end
        V.place(s,V.text(s,'Binding does not establish that the render target contains a current item.',Theme.text,16),0.07,0.75,0.93,0.86)
        root:SetVisibility(3)
        root:AddToViewport(1200)
        assert(root:IsInViewport(),'Preview not in viewport')
    end)
    report.previewAttached=ok
    if not ok then report.error=tostring(err);pcall(M.close) end
    return report
end
return M
