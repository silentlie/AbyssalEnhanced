-- Reusable native widgets for ALE views. No game access at require time.
local C=require('ale_core')
local Theme=require('ale_theme')
local function find(name)
    local o=StaticFindObject('/Script/UMG.'..name)
    assert(C.valid(o),'Missing UMG '..name); return o
end
local function create(s,name)
    local o=StaticConstructObject(find(name),s.tree)
    assert(C.valid(o),'Cannot construct '..name); return o
end
local function text(s,value,colour,size)
    local w=create(s,'TextBlock')
    w:SetText(FText(value))
    w:SetColorAndOpacity(Theme.slate(colour or (s.mount and Theme.ink or Theme.text)))
    pcall(function() local f=w.Font; f.Size=size or 18; w:SetFont(f) end)
    pcall(function() w:SetAutoWrapText(true) end)
    return w
end
local function place(s,w,x,y,r,b)
    local slot=s.canvas:AddChildToCanvas(w)
    assert(C.valid(slot),'No canvas slot')
    slot:SetAnchors({Minimum={X=x,Y=y},Maximum={X=r,Y=b}})
    slot:SetOffsets({Left=4,Top=4,Right=4,Bottom=4})
    if s.mount then s.pages[s.mount][#s.pages[s.mount]+1]=w end
    return w
end
local function button(s,label,action,group)
    local w=create(s,'Button')
    local t=text(s,label,group and Theme.ink or Theme.text); w:SetContent(t)
    pcall(function() t:SetAutoWrapText(false) end)
    pcall(function() w:SetClipping(3) end)
    if group then pcall(function() t.Slot:SetHorizontalAlignment(0); t:SetJustification(0) end) end
    pcall(function() w:SetBackgroundColor(group and Theme.paperRow or Theme.button) end)
    local item={widget=w,label=t,action=action,pressed=false,page=s.mount}
    local list=group or s.controls; list[#list+1]=item
    return w,t
end
local function set(w,v) w:SetText(FText(v)) end
local function selected(w,t,active,isRow)
    pcall(function() w:SetBackgroundColor(active and Theme.selected or (isRow and Theme.paperRow or Theme.button)) end)
    pcall(function() t:SetColorAndOpacity(Theme.slate((isRow and not active) and Theme.ink or (active and Theme.accent or Theme.text))) end)
end
-- Layer native Borders behind content; no custom textures or material assumptions.
local function panel(s,x,y,r,b,colour)
    local w=create(s,'Border'); w:SetBrushColor(colour)
    place(s,w,x,y,r,b)
    -- SelfHitTestInvisible, children none. Shell may restore Visible on page activation;
    -- it remains behind all interactive content in canvas order.
    return w
end

local function scan(items,page)
    for _,item in ipairs(items) do
        if not item.page or item.page==page then
        assert(C.valid(item.widget),'Invalid button')
        local pressed=item.widget:IsPressed()
        local released=item.pressed and not pressed
        item.pressed=pressed
        if released and item.widget:IsHovered() then item.action(); return true end
        else item.pressed=false end
    end
    return false
end
-- Apply style to the mod-owned widget before the underlying Slate widget is built.
-- Optional APIs are not allowed to break the established UI.
local function inputStyle(w)
    local ok=pcall(function()
        local style=w.WidgetStyle
        style.ForegroundColor=Theme.slate(Theme.ink)
        style.FocusedForegroundColor=Theme.slate(Theme.ink)
        style.ReadOnlyForegroundColor=Theme.slate(Theme.ink)
        w:SetWidgetStyle(style)
    end)
    -- Older UE4SS/UMG builds may only expose the foreground property.
    if not ok then ok=pcall(function() w:SetForegroundColor(Theme.ink) end) end
    return ok
end
local function comboStyle(w)
    return pcall(function()
        local style=w.ItemStyle
        style.TextColor=Theme.slate(Theme.menuText)
        style.SelectedTextColor=Theme.slate(Theme.menuText)
        w:SetItemStyle(style)
    end)
end
return {find=find,create=create,text=text,place=place,button=button,set=set,scan=scan,inputStyle=inputStyle,comboStyle=comboStyle,selected=selected,panel=panel}
