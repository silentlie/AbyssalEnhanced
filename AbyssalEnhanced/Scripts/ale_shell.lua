-- Shared application navigation. Functional read-only pages.
local W=require('ale_widgets')
local Theme=require('ale_theme')
local M={}
M.pages={
    {id='catalogue',label='Catalogue',title='Gemstone Catalogue',icon='nobleGem'},
    {id='commissions',label='Commissions',title='Commission journal',icon='journal'},
    {id='inventory',label='Inventory',title='Inventory & merchant ledger',icon='ornamentB'},
    {id='extraction',label='Extraction',title='Extraction workshop',icon='whetstone'},
    {id='faceting',label='Faceting',title='Faceting & jewellery',icon='facet'},
    {id='automation',label='Batch plans',title='Acquisition plans',icon='ornamentC'},
    {id='settings',label='Settings',title='Preferences',icon='ornamentE'}
}
function M.mount(s,page)
    s.mount=page
    if page and not s.pages[page] then
        s.pages[page]={}
        if page~='catalogue' then
            W.panel(s,0.07,0.19,0.93,0.94,Theme.brass)
            W.panel(s,0.074,0.194,0.926,0.936,Theme.parchment)
            -- Solid paper deliberately replaces stretched book-page artwork.
        end
    end
end
function M.show(s,id)
    local chosen
    for _,page in ipairs(M.pages) do if page.id==id then chosen=page; break end end
    assert(chosen,'Unknown application page')
    for key,items in pairs(s.pages) do
        for _,w in ipairs(items) do w:SetVisibility(key==id and ((s.decor and s.decor[w]) and 3 or 0) or 2) end
    end
    for _,item in ipairs(s.controls) do item.pressed=false end
    for _,item in ipairs(s.rowControls) do item.pressed=false end
    for _,group in pairs(s.pageRows or {}) do for _,item in ipairs(group) do item.pressed=false end end
    s.page=id
    W.set(s.pageTitle,chosen.title)
    for key,label in pairs(s.navLabels) do
        local caption=(key==id and '> ' or '')..s.navNames[key]
        W.set(label,caption)
        W.selected(s.navButtons[key],label,key==id,false)
    end
    if chosen.note then W.set(s.placeholder,chosen.label..'\n\nNot available yet.\n'..chosen.note); s.placeholder:SetVisibility(0)
    else s.placeholder:SetVisibility(2) end
end
function M.build(s)
    s.pages={}; s.navLabels={}; s.navNames={}; s.navButtons={}
    W.panel(s,0.009,0.085,0.16,0.973,Theme.brass)
    W.panel(s,0.013,0.09,0.156,0.967,Theme.sidebar)
    W.art(s,'ornament',0.040,0.76,0.129,0.91,0.38,{tint=Theme.iconGold})
    W.panel(s,0.34,0.093,0.80,0.166,Theme.brass)
    W.panel(s,0.345,0.098,0.795,0.161,Theme.sidebar)
    W.art(s,'ribbon',0.345,0.10,0.795,0.158,0.86,{margin={Left=0.035,Right=0.035,Top=0.20,Bottom=0.20},tint=Theme.iconGold})
    W.art(s,'nobleGem',0.385,0.108,0.415,0.153,0.92,{tint=Theme.iconGold})
    s.pageTitle=W.text(s,'Gemstone Catalogue',Theme.accent,26)
    pcall(function() s.pageTitle:SetJustification(1) end)
    W.place(s,s.pageTitle,0.415,0.103,0.79,0.16)
    for i,page in ipairs(M.pages) do
        local id=page.id
        local y=0.164+(i-1)*0.082
        -- Frame is added above the button, with hit testing disabled.
        -- Keep the full-width button as the hit target, but render the label above
        -- the native side-tab frame so its contrast is not reduced by the texture.
        local btn,hitLabel=W.button(s,page.label,function() M.show(s,id) end)
        W.place(s,btn,0.019,y,0.151,y+0.072)
        -- Keep the real button label as its accessible name, but let the
        -- higher-contrast overlay below provide the visible text.
        pcall(function() hitLabel:SetColorAndOpacity(Theme.slate({R=0,G=0,B=0,A=0})) end)
        W.tooltip(btn,'')
        W.art(s,'tabFrame',0.019,y,0.151,y+0.072,0.78,{margin={Left=0.09,Right=0.09,Top=0.25,Bottom=0.25},tint=Theme.iconGold})
        if page.icon then
            local padded=pcall(function()
                local style=btn.WidgetStyle
                style.NormalPadding={Left=24,Top=2,Right=4,Bottom=2}
                style.PressedPadding={Left=24,Top=2,Right=4,Bottom=2}
                btn:SetStyle(style)
            end)
            if padded then W.art(s,page.icon,0.020,y+0.014,0.044,y+0.058,0.96,{tint=Theme.iconGold}) end
        end
        local label=W.text(s,page.label,Theme.iconLight,16)
        W.place(s,label,0.050,y+0.005,0.145,y+0.067)
        pcall(function() label:SetVisibility(3) end) -- HitTestInvisible: clicks reach the full-width button.
        s.navLabels[id]=label; s.navNames[id]=page.label; s.navButtons[id]=btn
    end
    W.place(s,W.text(s,'F1 / F8',Theme.accent,16),0.034,0.925,0.139,0.96)
    s.placeholder=W.text(s,'')
    W.place(s,s.placeholder,0.18,0.22,0.97,0.90)
    s.placeholder:SetVisibility(2)
end
return M
