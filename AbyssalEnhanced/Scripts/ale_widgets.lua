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
    pcall(function()
        local f=w.Font; f.Size=size or 18
        if size and size>=20 then pcall(function() f.LetterSpacing=25 end) end
        w:SetFont(f)
    end)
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
-- FSlateBrush/FSlateBrushOutlineSettings and FButtonStyle verified in UHT headers.
-- Optional styling only: no external resource loads; unsupported setters retain flat colours.
local function rounded(brush,radius,outline,tint)
    brush.DrawAs=4 -- RoundedBox
    brush.TintColor=Theme.slate(tint or Theme.white)
    brush.OutlineSettings={CornerRadii={X=radius,Y=radius,Z=radius,W=radius},
        Color=Theme.slate(outline),Width=1,RoundingType=0,bUseBrushTransparency=false}
    return brush
end
local function dressButton(w)
    return pcall(function()
        local style=w.WidgetStyle
        style.Normal=rounded(style.Normal,4,Theme.outline)
        style.Hovered=rounded(style.Hovered,4,Theme.highlight)
        style.Pressed=rounded(style.Pressed,4,Theme.highlight,Theme.pressedTint)
        style.NormalPadding={Left=5,Top=2,Right=5,Bottom=2}
        style.PressedPadding={Left=5,Top=2,Right=5,Bottom=2}
        w:SetStyle(style)
    end)
end
local function button(s,label,action,group)
    local w=create(s,'Button')
    local t=text(s,label,group and Theme.ink or Theme.text); w:SetContent(t)
    pcall(function() t:SetAutoWrapText(false) end)
    pcall(function() w:SetClipping(3) end)
    if group then pcall(function() t.Slot:SetHorizontalAlignment(0); t:SetJustification(0) end) end
    dressButton(w)
    pcall(function() w:SetBackgroundColor(group and Theme.paperRow or Theme.button) end)
    pcall(function() w:SetToolTipText(FText(label)) end)
    local item={widget=w,label=t,action=action,pressed=false,page=s.mount}
    local list=group or s.controls; list[#list+1]=item
    return w,t
end
local function set(w,v)
    if type(w)=='table' and w.aleReport then w:SetText(v) else w:SetText(FText(v)) end
end
local function tooltip(w,v)
    pcall(function() w:SetToolTipText(FText(v)) end)
end
local function selected(w,t,active,isRow)
    pcall(function() w:SetBackgroundColor(active and Theme.selected or (isRow and Theme.paperRow or Theme.button)) end)
    pcall(function() t:SetColorAndOpacity(Theme.slate((isRow and not active) and Theme.ink or (active and Theme.accent or Theme.text))) end)
end
-- Layer native Borders behind content; no custom textures or material assumptions.
local function panel(s,x,y,r,b,colour)
    local w=create(s,'Border')
    if r-x>0.2 and b-y>0.10 then
        pcall(function() w:SetBrush(rounded(w.Background,5,colour)) end)
    end
    w:SetBrushColor(colour)
    place(s,w,x,y,r,b)
    -- Pure decoration must never steal mouse events.
    s.decor=s.decor or {}; s.decor[w]=true
    pcall(function() w:SetVisibility(3) end)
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
        slot:SetPadding({Left=3,Top=1,Right=3,Bottom=1})
    end
    if swatch then
        local b=create(s,'Border'); b:SetBrushColor(swatch)
        local ok,gem=pcall(function()
            local size=create(s,'SizeBox')
            size:SetWidthOverride(14); size:SetHeightOverride(14)
            b:SetRenderTransformAngle(45); size:SetContent(b)
            return size
        end)
        if ok then
            add(gem,1)
            -- Center a fixed-size diamond within the flexible swatch column.
            pcall(function() gem.Slot:SetHorizontalAlignment(2); gem.Slot:SetVerticalAlignment(2) end)
        else
            pcall(function() b:SetRenderTransformAngle(0) end)
            add(b,1)
        end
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
    -- ScrollBoxSlot padding keeps text clear of panel borders and the scrollbar.
    -- Keep every source line; optional native setters never prevent report rendering.
    local function add(w,top,bottom)
        local slot=scroll:AddChild(w)
        pcall(function()
            if not C.valid(slot) then slot=w.Slot end
            slot:SetPadding({Left=10,Top=top or 0,Right=12,Bottom=bottom or 0})
            slot:SetHorizontalAlignment(0)
        end)
    end
    local function populate(value)
        scroll:ClearChildren()
        local body={}
        local gap=0
        local technical=false
        local function reportText(value,colour,size)
            local w=text(s,value,colour,size)
            pcall(function() w:SetLineHeightPercentage(1.10) end)
            return w
        end
        local function flush()
            if #body>0 then
                add(reportText(table.concat(body,'\n'),technical and Theme.technical or Theme.text,technical and 16 or 19),gap,3)
                body={}; gap=0
            end
        end
        local first=true
        local properties=false
        local function pair(key,val)
            local row=create(s,'HorizontalBox')
            for i,entry in ipairs({key..':',val}) do
                local c=reportText(entry,i==1 and Theme.reportLabel or Theme.text,19)
                local slot=row:AddChildToHorizontalBox(c)
                assert(C.valid(slot),'No property slot')
                slot:SetSize({SizeRule=1,Value=i==1 and 0.54 or 0.46})
                slot:SetPadding({Left=0,Top=1,Right=6,Bottom=1})
            end
            add(row,gap,0); gap=0
        end
        for line in (value..'\n'):gmatch('(.-)\n') do
            if first then
                local heading=#line<=72
                add(reportText(line,heading and Theme.accent or Theme.text,heading and 23 or 19),8,5)
                first=false
            elseif line=='' then
                flush(); properties=false; gap=6
            elseif line:match('^[A-Z][A-Z _]+$') then
                flush(); add(reportText(line,Theme.accent,20),math.max(gap,9),4)
                technical=line=='ASSET REFERENCE'
                properties=line=='PROPERTIES'; gap=0
            elseif properties and line:match('^[^:]+: .+$') then
                flush()
                local key,val=line:match('^([^:]+): (.+)$')
                pair(key,val)
            else body[#body+1]=line end
        end
        flush()
    end
    return {aleReport=true,SetText=function(_,value)
        assert(type(value)=='string','Report requires a Lua string')
        local ok=pcall(populate,value)
        if not ok then scroll:ClearChildren(); add(text(s,value,Theme.text),8,4) end
        pcall(function() scroll:ScrollToStart() end)
    end}
end
local function comboStyle(w)
    -- Keep the closed field light like the text inputs; popup rows retain their
    -- existing native heights and focus behaviour. All native style calls optional.
    local rows=pcall(function()
        local style=w.ItemStyle
        style.TextColor=Theme.slate(Theme.menuText)
        style.SelectedTextColor=Theme.slate(Theme.menuText)
        w:SetItemStyle(style)
    end)
    local field=pcall(function()
        local style=w.WidgetStyle
        local combo=style.ComboButtonStyle
        local button=combo.ButtonStyle
        button.Normal=rounded(button.Normal,4,Theme.outline,Theme.field)
        button.Hovered=rounded(button.Hovered,4,Theme.highlight,Theme.fieldHover)
        button.Pressed=rounded(button.Pressed,4,Theme.outline,Theme.fieldPressed)
        combo.ButtonStyle=button
        style.ComboButtonStyle=combo
        w:SetWidgetStyle(style)
    end)
    -- Separate optional calls so that an unavailable struct setter cannot
    -- suppress the foreground fallback or the proven popup text style.
    pcall(function() w:SetForegroundColor(Theme.ink) end)
    return rows and field
end
-- Explicitly read dropdown selection when the caller submits a form.
-- If native combo construction fails, the same options are exposed by a cycle button.
local function choice(s,values,format,x,y,r,b)
    local combo
    local ok=pcall(function()
        combo=create(s,'ComboBoxString')
        for _,value in ipairs(values) do combo:AddOption(format(value)) end
        combo:SetSelectedIndex(0)
        assert(combo:GetSelectedIndex()==0,'Combo selection unavailable')
        comboStyle(combo)
        place(s,combo,x,y,r,b)
    end)
    if ok then
        return function() return values[combo:GetSelectedIndex()+1] or values[1] end,
            function() combo:SetSelectedIndex(0) end
    end
    if combo and C.valid(combo) then pcall(function() combo:RemoveFromParent() end) end
    local i=1; local btn,label
    btn,label=button(s,format(values[i]),function() i=i%#values+1; set(label,format(values[i])) end)
    place(s,btn,x,y,r,b)
    return function() return values[i] end,function() i=1; set(label,format(values[i])) end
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
return {find=find,create=create,text=text,place=place,button=button,set=set,scan=scan,inputStyle=inputStyle,comboStyle=comboStyle,selected=selected,panel=panel,columns=columns,report=report,choice=choice,tooltip=tooltip}
