local UI=require('ale_interactive')
local pc={bShowMouseCursor=false,IsValid=function() return true end}
local live,mode,timer,buttons,fields,view=false,'game',nil,{},{},nil
local images,texts={},{}
local failMode=false
local combos={}; local failCombo=false
local function slot()
    local s={}
    function s:SetHorizontalAlignment(v) self.horizontalAlignment=v end
    function s:SetVerticalAlignment(v) self.verticalAlignment=v end
    function s:SetSize(v) self.size=v end
    function s:SetPadding(v) self.padding=v end
    function s:SetAnchors(v) self.anchors=v end
    function s:SetOffsets(v) self.offsets=v end
    return s
end
local function obj(name)
    local w={name=name,children={},Font={Size=24},WidgetStyle={Normal={},Hovered={},Pressed={},ComboButtonStyle={ButtonStyle={Normal={},Hovered={},Pressed={}}}},ItemStyle={},Brush={},IsValid=function() return true end}
    function w:SetText(v) self.value=v end
    function w:GetText() return self.value end
    function w:SetContent(c) self.content=c; c.Slot=slot() end
    function w:GetContent() return self.content end
    function w:SetHintText(v) self.hint=v end
    function w:SetForegroundColor() self.foregroundApplied=true end
    function w:SetWidgetStyle(style) self.WidgetStyle=style end
    function w:SetItemStyle(style) self.ItemStyle=style end
    function w:AddOption(v) if failCombo then error('unsupported combo') end; self.children[#self.children+1]=v end
    function w:SetSelectedIndex(i) self.index=i end
    function w:GetSelectedIndex() return self.index end
    function w:ScrollToStart() end
    function w:SetColorAndOpacity(v) self.colour=v.SpecifiedColor or v end
    function w:SetBrushFromTexture(o) self.Brush={ResourceObject=o,DrawAs=0} end
    function w:SetBrush(v) self.Brush=v end
    function w:SetRenderOpacity(v) self.opacity=v end
    function w:SetFont(v) self.Font=v end
    function w:SetAutoWrapText() end
    function w:SetTextOverflowPolicy() end
    function w:SetClipping() end
    function w:SetJustification() end
    function w:SetWidthOverride() end
    function w:SetHeightOverride() end
    function w:SetRenderTransformAngle() end
    function w:SetBrushColor() end
    function w:SetBackgroundColor() end
    function w:SetVisibility(v) self.visibility=v end
    function w:AddChildToCanvas(c)
        self.children[#self.children+1]=c
        local s=slot(); c.Slot=s
        function s:IsValid() return true end
        return s
    end
    function w:AddChildToHorizontalBox(c)
        self.children[#self.children+1]=c
        local s=slot(); c.Slot=s
        function s:IsValid() return true end
        return s
    end
    function w:AddChild(c) self.children[#self.children+1]=c; local s=slot(); function s:IsValid() return true end; c.Slot=s; return s end
    function w:ClearChildren() self.children={} end
    function w:IsPressed() return self.down==true end
    function w:IsHovered() return self.hover==true end
    function w:AddToViewport() live=true end
    function w:IsInViewport() return live end
    function w:RemoveFromParent() live=false end
    return w
end
local lib=obj('lib')
function lib:Create() view=obj('root'); return view end
function lib:SetInputMode_UIOnlyEx() mode='ui'; if failMode then error('mock input error') end end
function lib:SetInputMode_GameOnly() mode='game' end
function StaticFindObject(path)
    if path:find('Default__WidgetBlueprintLibrary',1,true) then return lib end
    if path:sub(1,6)=='/Game/' then
        local kind=(path:find('AveriaSerif',1,true) or path:find('SourceHanSerif',1,true)) and 'Font' or 'Texture2D'
        return {ObjectPath=kind..' '..path,IsValid=function() return true end}
    end
    local name=path
    for part in path:gmatch('[^.]+') do name=part end
    return obj(name)
end
function StaticConstructObject(class)
    local w=obj(class.name)
    if class.name=='Button' then buttons[#buttons+1]=w end
    if class.name=='Image' then images[#images+1]=w end
    if class.name=='TextBlock' then texts[#texts+1]=w end
    if class.name=='ComboBoxString' then combos[#combos+1]=w end
    if class.name=='EditableTextBox' then fields[#fields+1]=w end
    return w
end
function FText(v) return v end
-- Verify report proxies receive raw strings even when FText is a non-string wrapper.
local W=require('ale_widgets')
local originalFText=FText
FText=function(v) assert(type(v)=='string'); return {wrapped=v} end
local captured
W.set({aleReport=true,SetText=function(_,v) captured=v end},'report body')
assert(captured=='report body')
W.set({SetText=function(_,v) captured=v end},'native text')
assert(captured.wrapped=='native text')
FText=originalFText
-- Reports retain content with inset slots, distinct section spacing and wrapped property values.
local scroll=obj('ScrollBox')
local reportProxy=W.report({tree=obj('WidgetTree')},scroll)
reportProxy:SetText('Example\n\nPROPERTIES\nHardness: 4\n\nDESCRIPTION\nA mineral description.')
assert(#scroll.children==5,'Report must preserve title, section labels, property and description')
assert(scroll.children[1].Slot.padding.Left==10 and scroll.children[1].Slot.padding.Top==8)
assert(scroll.children[2].Slot.padding.Top>=6)
assert(scroll.children[3].children[2].value=='4')
assert(scroll.children[3].children[1].Font.Size==19)
assert(scroll.children[3].children[1].colour.R==require('ale_theme').reportLabel.R)
assert(scroll.children[5].value=='A mineral description.')
package.preload.UEHelpers=function() return {GetPlayerController=function() return pc end} end
function LoopInGameThreadWithDelay(_,fn) timer=fn; return 1 end
function CancelDelayedAction() timer=nil; return true end
local rows={{id='Amethyst',MineralName='Amethyst',GemRank=1,bHideInCodex=false,OreAsMaterial='Material_Crystal'}}
local function report() return {ores={},lines={},errors={}} end
local function click(label)
    for i=#buttons,1,-1 do
        local b=buttons[i]
        if b.content and b.content.value==label then
            b.hover=true; b.down=true; timer(); b.down=false; timer(); b.hover=false; return
        end
    end
    error('Missing button '..label)
end
assert(UI.open(rows,{},3,report)); assert(UI.active() and live and timer and pc.bShowMouseCursor and mode=='ui')
local hasGemIcon,hasPaper=false,false
for _,img in ipairs(images) do
    local path=img.Brush and img.Brush.ResourceObject and img.Brush.ResourceObject.ObjectPath or ''
    if path:find('T_Icon_NobleCrystal',1,true) then hasGemIcon=true end
    if path:find('T_Codex_Background_Colorize20_2',1,true) then hasPaper=true end
end
assert(hasGemIcon and hasPaper,'Original Codex paper and faceted gemstone textures must bind')
local bodyFont,headingFont=false,false
for _,label in ipairs(texts) do
    local path=label.Font and label.Font.FontObject and label.Font.FontObject.ObjectPath or ''
    if path:find('AveriaSerif',1,true) then bodyFont=true end
    if path:find('SourceHanSerifSC-SemiBold_Font',1,true) then headingFont=true end
end
assert(bodyFont and headingFont,'Both native serif font families must bind')
local selectedFrame=false
for _,b in ipairs(buttons) do
    local path=b.WidgetStyle and b.WidgetStyle.Normal and b.WidgetStyle.Normal.ResourceObject and b.WidgetStyle.Normal.ResourceObject.ObjectPath or ''
    if path:find('T_Codex_ItemSelected_Background',1,true) then selectedFrame=true end
end
assert(selectedFrame,'Native Codex selected-row frame must bind')
-- Native catalogue rows must stretch their HorizontalBox across the parent Button.
local columnRows=0
for _,b in ipairs(buttons) do
    if b.content and b.content.name=='HorizontalBox' then
        columnRows=columnRows+1
        assert(b.content.Slot and b.content.Slot.horizontalAlignment==0,
            'Catalogue row HorizontalBox must use HAlign_Fill')
    end
end
assert(columnRows>0,'Expected at least one structured catalogue row')
-- Missing native assets must not prevent construction. Sidebar stays left of workspace.
local nav,search
for _,b in ipairs(buttons) do if b.content and b.content.value=='> Catalogue' then nav=b end end
assert(nav and nav.Slot.anchors.Maximum.X<0.17)
assert(fields[1].Slot.anchors.Minimum.X>0.17)
fields[1].value='no match'; for i=1,10 do timer() end
click('Reset'); assert(fields[1].value=='')
assert(#combos==6); assert(combos[1].ItemStyle.TextColor.SpecifiedColor.R==require('ale_theme').menuText.R)
assert(fields[1].WidgetStyle.FocusedForegroundColor.SpecifiedColor.R==require('ale_theme').ink.R)
assert(combos[1].WidgetStyle.ComboButtonStyle.ButtonStyle.Normal.TintColor.SpecifiedColor.R==require('ale_theme').field.R)
combos[1]:SetSelectedIndex(1); timer()
click('Search')
click('Ascending'); click('Descending')
click('Pin compare'); click('Compare'); click('Clear pin')
local Live=require('ale_live')
Live.requests=function() return {kind='Mock requests',rows={},errors={}} end
Live.inventory=function() return {kind='Mock inventory',rows={},errors={}} end
Live.tools=function() return {kind='Mock tools',rows={},errors={}} end
Live.facets=function() return {kind='Mock facets',rows={},errors={},scores={}} end
local function field(hint)
    for _,w in ipairs(fields) do if w.hint==hint then return w end end
    error('Missing field '..hint)
end
click('Commissions'); assert(live); click('Read quest records')
field('Name / ID').value='ameth'; click('Find candidates')
click('Inventory'); assert(live); click('Read inventory'); click('Merchant lines'); click('Filter')
click('Extraction'); assert(live)
field('Target mineral').value='Amethyst'; field('Host mineral').value='Amethyst'
click('Compare'); click('Read tool definitions')
click('Faceting'); assert(live); click('Read facet data')
field('Mineral name / ID').value='Amethyst'; click('Mineral modifiers')
click('Batch plans'); assert(live)
field('Comma-separated mineral names').value='Amethyst'; click('Build plan')
click('Settings'); assert(live)
click('Catalogue'); assert(fields[1].value=='')
fields[1].value='no match'; for i=1,10 do timer() end
-- Close with an uncommitted edit, before eight debounce ticks.
fields[1].value='amethyst'
click('Close [F1/F8]')
assert(not UI.active() and not live and not timer and not pc.bShowMouseCursor and mode=='game')
local previousFields=#fields
assert(UI.open(rows,{},3,report)); assert(fields[previousFields+1].value=='amethyst'); local stale=timer; UI.close(); stale(); assert(not timer)
-- Regression: a visible cursor does not imply an open game menu.
pc.bShowMouseCursor=true; assert(UI.open(rows,{},3,report))
assert(UI.active() and live and pc.bShowMouseCursor and mode=='ui')
UI.close(); assert(not live and not timer and pc.bShowMouseCursor and mode=='game')
pc.bShowMouseCursor=nil
local ok,err=UI.open(rows,{},3,report)
assert(not ok and err:find('preflight',1,true) and not live and not timer and mode=='game')
assert(pc.bShowMouseCursor==nil)
pc.bShowMouseCursor=false; failCombo=true
assert(UI.open(rows,{},3,report)); click('Crystal'); click('Family: All'); UI.close(); assert(not live)
failCombo=false; failMode=true; assert(not UI.open(rows,{},3,report)); assert(not live and not timer and not pc.bShowMouseCursor and mode=='game')
pc.bShowMouseCursor=true
assert(not UI.open(rows,{},3,report))
assert(not live and not timer and pc.bShowMouseCursor and mode=='game')
print('Interactive construction, both cursor states, unknown state rejection and failure cleanup passed')
))
end
function StaticConstructObject(class)
    local w=obj(class.name)
    if class.name=='Button' then buttons[#buttons+1]=w end
    if class.name=='ComboBoxString' then combos[#combos+1]=w end
    if class.name=='EditableTextBox' then fields[#fields+1]=w end
    return w
end
function FText(v) return v end
-- Verify report proxies receive raw strings even when FText is a non-string wrapper.
local W=require('ale_widgets')
local originalFText=FText
FText=function(v) assert(type(v)=='string'); return {wrapped=v} end
local captured
W.set({aleReport=true,SetText=function(_,v) captured=v end},'report body')
assert(captured=='report body')
W.set({SetText=function(_,v) captured=v end},'native text')
assert(captured.wrapped=='native text')
FText=originalFText
-- Reports retain content with inset slots, distinct section spacing and wrapped property values.
local scroll=obj('ScrollBox')
local reportProxy=W.report({tree=obj('WidgetTree')},scroll)
reportProxy:SetText('Example\n\nPROPERTIES\nHardness: 4\n\nDESCRIPTION\nA mineral description.')
assert(#scroll.children==5,'Report must preserve title, section labels, property and description')
assert(scroll.children[1].Slot.padding.Left==10 and scroll.children[1].Slot.padding.Top==8)
assert(scroll.children[2].Slot.padding.Top>=6)
assert(scroll.children[3].children[2].value=='4')
assert(scroll.children[3].children[1].Font.Size==19)
assert(scroll.children[3].children[1].colour.R==require('ale_theme').reportLabel.R)
assert(scroll.children[5].value=='A mineral description.')
package.preload.UEHelpers=function() return {GetPlayerController=function() return pc end} end
function LoopInGameThreadWithDelay(_,fn) timer=fn; return 1 end
function CancelDelayedAction() timer=nil; return true end
local rows={{id='Amethyst',MineralName='Amethyst',GemRank=1,bHideInCodex=false,OreAsMaterial='Material_Crystal'}}
local function report() return {ores={},lines={},errors={}} end
local function click(label)
    for i=#buttons,1,-1 do
        local b=buttons[i]
        if b.content and b.content.value==label then
            b.hover=true; b.down=true; timer(); b.down=false; timer(); b.hover=false; return
        end
    end
    error('Missing button '..label)
end
assert(UI.open(rows,{},3,report)); assert(UI.active() and live and timer and pc.bShowMouseCursor and mode=='ui')
-- Native catalogue rows must stretch their HorizontalBox across the parent Button.
local columnRows=0
for _,b in ipairs(buttons) do
    if b.content and b.content.name=='HorizontalBox' then
        columnRows=columnRows+1
        assert(b.content.Slot and b.content.Slot.horizontalAlignment==0,
            'Catalogue row HorizontalBox must use HAlign_Fill')
    end
end
assert(columnRows>0,'Expected at least one structured catalogue row')
-- Missing native assets must not prevent construction. Sidebar stays left of workspace.
local nav,search
for _,b in ipairs(buttons) do if b.content and b.content.value=='> Catalogue' then nav=b end end
assert(nav and nav.Slot.anchors.Maximum.X<0.17)
assert(fields[1].Slot.anchors.Minimum.X>0.17)
fields[1].value='no match'; for i=1,10 do timer() end
click('Reset'); assert(fields[1].value=='')
assert(#combos==6); assert(combos[1].ItemStyle.TextColor.SpecifiedColor.R==require('ale_theme').menuText.R)
assert(fields[1].WidgetStyle.FocusedForegroundColor.SpecifiedColor.R==require('ale_theme').ink.R)
assert(combos[1].WidgetStyle.ComboButtonStyle.ButtonStyle.Normal.TintColor.SpecifiedColor.R==require('ale_theme').field.R)
combos[1]:SetSelectedIndex(1); timer()
click('Search')
click('Ascending'); click('Descending')
click('Pin compare'); click('Compare'); click('Clear pin')
local Live=require('ale_live')
Live.requests=function() return {kind='Mock requests',rows={},errors={}} end
Live.inventory=function() return {kind='Mock inventory',rows={},errors={}} end
Live.tools=function() return {kind='Mock tools',rows={},errors={}} end
Live.facets=function() return {kind='Mock facets',rows={},errors={},scores={}} end
local function field(hint)
    for _,w in ipairs(fields) do if w.hint==hint then return w end end
    error('Missing field '..hint)
end
click('Commissions'); assert(live); click('Read quest records')
field('Name / ID').value='ameth'; click('Find candidates')
click('Inventory'); assert(live); click('Read inventory'); click('Merchant lines'); click('Filter')
click('Extraction'); assert(live)
field('Target mineral').value='Amethyst'; field('Host mineral').value='Amethyst'
click('Compare'); click('Read tool definitions')
click('Faceting'); assert(live); click('Read facet data')
field('Mineral name / ID').value='Amethyst'; click('Mineral modifiers')
click('Batch plans'); assert(live)
field('Comma-separated mineral names').value='Amethyst'; click('Build plan')
click('Settings'); assert(live)
click('Catalogue'); assert(fields[1].value=='')
fields[1].value='no match'; for i=1,10 do timer() end
-- Close with an uncommitted edit, before eight debounce ticks.
fields[1].value='amethyst'
click('Close [F1/F8]')
assert(not UI.active() and not live and not timer and not pc.bShowMouseCursor and mode=='game')
local previousFields=#fields
assert(UI.open(rows,{},3,report)); assert(fields[previousFields+1].value=='amethyst'); local stale=timer; UI.close(); stale(); assert(not timer)
-- Regression: a visible cursor does not imply an open game menu.
pc.bShowMouseCursor=true; assert(UI.open(rows,{},3,report))
assert(UI.active() and live and pc.bShowMouseCursor and mode=='ui')
UI.close(); assert(not live and not timer and pc.bShowMouseCursor and mode=='game')
pc.bShowMouseCursor=nil
local ok,err=UI.open(rows,{},3,report)
assert(not ok and err:find('preflight',1,true) and not live and not timer and mode=='game')
assert(pc.bShowMouseCursor==nil)
pc.bShowMouseCursor=false; failCombo=true
assert(UI.open(rows,{},3,report)); click('Crystal'); click('Family: All'); UI.close(); assert(not live)
failCombo=false; failMode=true; assert(not UI.open(rows,{},3,report)); assert(not live and not timer and not pc.bShowMouseCursor and mode=='game')
pc.bShowMouseCursor=true
assert(not UI.open(rows,{},3,report))
assert(not live and not timer and pc.bShowMouseCursor and mode=='game')
print('Interactive construction, both cursor states, unknown state rejection and failure cleanup passed')
