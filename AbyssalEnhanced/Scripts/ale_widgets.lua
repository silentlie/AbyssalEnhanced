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

-- Header and row share fill weights. HorizontalBoxSlot:SetSize is in the UHT dump.
-- If native construction/marshalling is unsupported, callers keep the plain row.
local function columns(s,values,colour,swatch)
    local box=create(s,'HorizontalBox')
    local cells={}
    local weights={0.055,0.365,0.25,0.10,0.115,0.115}
    local function add(widget,i)
        local slot=box:AddChildToHorizontalBox(widget)
        assert(C.valid(slot),'No horizontal slot')
        slot:SetSize({SizeRule=1,Value=weights[i]})
        slot:SetPadding({Left=3,Top=2,Right=3,Bottom=2})
    end
    if swatch then
        local b=create(s,'Border'); b:SetBrushColor(swatch); add(b,1)
    else add(text(s,'',colour,16),1) end
    for i,value in ipairs(values) do
        local c=text(s,value,colour,16); c:SetAutoWrapText(false)
        pcall(function() c:SetTextOverflowPolicy(1) end)
        add(c,i+1); cells[#cells+1]=c
    end
    return box,cells
end
-- Preserve every line of the report, with an explicit first-line title and section hierarchy.
-- The proxy exposes the same SetText interface as a native text block.
local function report(s,scroll)
    local function populate(value)
        scroll:ClearChildren()
        local body={}
        local function flush()
            if #body>0 then scroll:AddChild(text(s,table.concat(body,'\n'),Theme.text)); body={} end
        end
        local first=true
        for line in (value..'\n'):gmatch('(.-)\n') do
            if first then
                scroll:AddChild(text(s,line,Theme.accent,23)); first=false
            elseif line=='' then
                flush()
            elseif line:match('^[A-Z][A-Z _]+$') then
                flush(); scroll:AddChild(text(s,line,Theme.accent,20))
            else body[#body+1]=line end
        end
        flush()
    end
    return {SetText=function(_,value)
        local ok=pcall(populate,value)
        if not ok then scroll:ClearChildren(); scroll:AddChild(text(s,value,Theme.text)) end
        pcall(function() scroll:ScrollToStart() end)
    end}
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
return {find=find,create=create,text=text,place=place,button=button,set=set,scan=scan,inputStyle=inputStyle,comboStyle=comboStyle,selected=selected,panel=panel,columns=columns,report=report}
