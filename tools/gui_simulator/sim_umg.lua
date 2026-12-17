-- Browser simulator only. Never copy this folder into the game.
local C=require('ale_core')
local M={}
local nextId=0
local root,timer,mode=nil,nil,'game'
local pc={bShowMouseCursor=false,IsValid=function() return true end}
local logs=C.array()
local visible={}
function print(...)
    local a={}; for i=1,select('#',...) do a[i]=tostring(select(i,...)) end
    logs[#logs+1]=table.concat(a,' ')
    if #logs>30 then table.remove(logs,1) end
end
local function widget(kind)
    nextId=nextId+1
    local w={id=nextId,kind=kind,children={},options=C.array(),visibility=0,Font={Size=24},Brush={},
        WidgetStyle={Normal={},Hovered={},Pressed={},Disabled={},ComboButtonStyle={ButtonStyle={Normal={},Hovered={},Pressed={}}}},Background={},ItemStyle={},index=0,value='',IsValid=function() return true end}
    function w:SetText(v) self.value=v end
    function w:GetText() return self.value end
    function w:SetHintText(v) self.hint=v end
    function w:SetToolTipText(v) self.tooltip=v end
    function w:SetContent(c) self.children={c}; self.content=c end
    function w:GetContent() return self.content end
    function w:SetFont(f) self.Font=f end
    function w:SetColorAndOpacity(c) self.colour=c.SpecifiedColor or c end
    function w:SetBrushFromTexture(o) self.Brush={ResourceObject=o,DrawAs=0} end
    function w:SetRenderOpacity(v) self.opacity=v end
    function w:SetBrushColor(c) self.background=c end
    function w:SetBrush(b) self.Background=b; self.Brush=b end
    function w:SetStyle(s) self.WidgetStyle=s end
    function w:SetWidthOverride(v) self.widthOverride=v end
    function w:SetHeightOverride(v) self.heightOverride=v end
    function w:SetRenderTransformAngle(v) self.angle=v end
    function w:SetBackgroundColor(c) self.background=c end
    function w:SetForegroundColor(c) self.foreground=c end
    function w:SetWidgetStyle(s) self.WidgetStyle=s end
    function w:SetItemStyle(s) self.ItemStyle=s end
    function w:SetAutoWrapText(v) self.wrap=v end
    function w:SetClipping(v) self.clipping=v end
    function w:SetJustification(v) self.justify=v end
    function w:AddOption(v) self.options[#self.options+1]=v end
    function w:SetSelectedIndex(i) assert(self.options[i+1]~=nil); self.index=i end
    function w:GetSelectedIndex() return self.index end
    function w:SetVisibility(v) self.visibility=v end
    function w:AddChild(c) self.children[#self.children+1]=c; local slot={IsValid=function() return true end}; function slot:SetPadding(v) c.padding=v end; function slot:SetHorizontalAlignment(v) c.align=v end; c.Slot=slot; return slot end
    function w:AddChildToHorizontalBox(c)
        self:AddChild(c)
        local slot={IsValid=function() return true end}
        function slot:SetSize(v) c.fill=v.Value end
        function slot:SetPadding(v) c.padding=v end
        function slot:SetHorizontalAlignment(v) c.align=v end
        function slot:SetVerticalAlignment(v) c.valign=v end
        c.Slot=slot
        return slot
    end
    function w:SetTextOverflowPolicy(v) self.overflow=v end
    function w:ClearChildren() self.children={}; self.scrollReset=(self.scrollReset or 0)+1 end
    function w:ScrollToStart() self.scrollReset=(self.scrollReset or 0)+1 end
    function w:AddChildToCanvas(c)
        self:AddChild(c)
        local slot={IsValid=function() return true end}
        function slot:SetAnchors(a) c.anchors=a end
        function slot:SetOffsets(a) c.offsets=a end
        function slot:SetHorizontalAlignment(a) c.align=a end
        c.Slot=slot
        return slot
    end
    function w:IsPressed() return self.down==true end
    function w:IsHovered() return self.hover==true end
    function w:AddToViewport() root=self; self.inViewport=true end
    function w:IsInViewport() return self.inViewport==true end
    function w:RemoveFromParent() self.inViewport=false; self.visibility=2; if root==self then root=nil end end
    w.Slot={SetHorizontalAlignment=function(_,v) w.align=v end}
    return w
end
local lib={}
function lib:IsValid() return true end
function lib:Create() return widget('UserWidget') end
function lib:SetInputMode_UIOnlyEx() mode='ui' end
function lib:SetInputMode_GameOnly() mode='game' end
function StaticFindObject(path)
    if path=='/Script/UMG.Default__WidgetBlueprintLibrary' then return lib end
    if path:sub(1,6)=='/Game/' then
        local kind=(path:find('AveriaSerif',1,true) or path:find('SourceHanSerif',1,true)) and 'Font' or 'Texture2D'
        return {kind=kind,ObjectPath=kind..' '..path,IsValid=function() return true end}
    end
    local name
    for part in path:gmatch('[^.]+') do name=part end
    return {kind=assert(name),IsValid=function() return true end}
end
function StaticConstructObject(class) return widget(class.kind) end
function FText(v) assert(type(v)=='string','expected FText string'); return v end
package.preload.UEHelpers=function() return {GetPlayerController=function() return pc end} end
function LoopInGameThreadWithDelay(_,fn) timer=fn; return 1 end
function CancelDelayedAction() timer=nil; return true end
local function tick(n) for _=1,n do if timer then timer() end end end
local function serial(w)
    if not w or w.visibility==1 or w.visibility==2 then return nil end
    visible[w.id]=w
    local children=C.array()
    for _,c in ipairs(w.children) do
        local child=serial(c); if child then children[#children+1]=child end
    end
    local sourceBrush=w.kind=='Button' and w.WidgetStyle.Normal or (w.kind=='Border' and w.Background or (w.kind=='ComboBoxString' and w.WidgetStyle.ComboButtonStyle.ButtonStyle.Normal or nil))
    local brush
    if type(sourceBrush)=='table' then
        local resource=sourceBrush.ResourceObject
        brush={DrawAs=sourceBrush.DrawAs,ResourcePath=type(resource)=='table' and resource.ObjectPath or nil,
            TintColor=sourceBrush.TintColor,OutlineSettings=sourceBrush.OutlineSettings}
    end
    local texture=w.Brush and w.Brush.ResourceObject
    local fontObject=w.Font and w.Font.FontObject
    return {id=w.id,kind=w.kind,text=w.value,hint=w.hint,anchors=w.anchors,offsets=w.offsets,
        tooltip=w.tooltip,font=w.Font.Size,fontPath=type(fontObject)=='table' and fontObject.ObjectPath or nil,letterSpacing=w.Font.LetterSpacing,colour=w.colour,background=w.background,wrap=w.wrap,align=w.align,justify=w.justify,fill=w.fill,padding=w.padding,overflow=w.overflow,opacity=w.opacity,
        visibility=w.visibility,widthOverride=w.widthOverride,heightOverride=w.heightOverride,angle=w.angle,texturePath=type(texture)=='table' and texture.ObjectPath or nil,
        brush=brush,options=w.options,index=w.index,children=children,scrollReset=w.scrollReset}
end
function M.snapshot()
    visible={}
    local tree=root and root.WidgetTree and serial(root.WidgetTree.RootWidget) or nil
    return {tree=tree,active=root~=nil,inputMode=mode,cursor=pc.bShowMouseCursor,timerActive=timer~=nil,logs=logs}
end
function M.event(action,id,value)
    M.snapshot()
    local w=assert(visible[id],'stale or hidden widget')
    if action=='click' then
        assert(w.kind=='Button','not a button')
        w.hover=true; w.down=true; tick(1); w.down=false; tick(1); w.hover=false
    elseif action=='text' then
        assert(w.kind=='EditableTextBox','not a text input')
        w:SetText(value); tick(10)
    elseif action=='select' then
        assert(w.kind=='ComboBoxString','not a dropdown')
        w:SetSelectedIndex(assert(tonumber(value))); tick(1)
    else error('unknown event') end
end
return M
)),IsValid=function() return true end}
end
function StaticConstructObject(class) return widget(class.kind) end
function FText(v) assert(type(v)=='string','expected FText string'); return v end
package.preload.UEHelpers=function() return {GetPlayerController=function() return pc end} end
function LoopInGameThreadWithDelay(_,fn) timer=fn; return 1 end
function CancelDelayedAction() timer=nil; return true end
local function tick(n) for _=1,n do if timer then timer() end end end
local function serial(w)
    if not w or w.visibility==1 or w.visibility==2 then return nil end
    visible[w.id]=w
    local children=C.array()
    for _,c in ipairs(w.children) do
        local child=serial(c); if child then children[#children+1]=child end
    end
    return {id=w.id,kind=w.kind,text=w.value,hint=w.hint,anchors=w.anchors,offsets=w.offsets,
        tooltip=w.tooltip,font=w.Font.Size,letterSpacing=w.Font.LetterSpacing,colour=w.colour,background=w.background,wrap=w.wrap,align=w.align,justify=w.justify,fill=w.fill,padding=w.padding,overflow=w.overflow,
        visibility=w.visibility,widthOverride=w.widthOverride,heightOverride=w.heightOverride,angle=w.angle,
        brush=w.kind=='Button' and w.WidgetStyle.Normal or (w.kind=='Border' and w.Background or (w.kind=='ComboBoxString' and w.WidgetStyle.ComboButtonStyle.ButtonStyle.Normal or nil)),
        options=w.options,index=w.index,children=children,scrollReset=w.scrollReset}
end
function M.snapshot()
    visible={}
    local tree=root and root.WidgetTree and serial(root.WidgetTree.RootWidget) or nil
    return {tree=tree,active=root~=nil,inputMode=mode,cursor=pc.bShowMouseCursor,timerActive=timer~=nil,logs=logs}
end
function M.event(action,id,value)
    M.snapshot()
    local w=assert(visible[id],'stale or hidden widget')
    if action=='click' then
        assert(w.kind=='Button','not a button')
        w.hover=true; w.down=true; tick(1); w.down=false; tick(1); w.hover=false
    elseif action=='text' then
        assert(w.kind=='EditableTextBox','not a text input')
        w:SetText(value); tick(10)
    elseif action=='select' then
        assert(w.kind=='ComboBoxString','not a dropdown')
        w:SetSelectedIndex(assert(tonumber(value))); tick(1)
    else error('unknown event') end
end
return M
