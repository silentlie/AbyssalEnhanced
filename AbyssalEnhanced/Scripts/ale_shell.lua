-- Shared application navigation. Functional read-only pages.
local W=require('ale_widgets')
local Theme=require('ale_theme')
local M={}
M.pages={
    {id='catalogue',label='Catalogue',title='Gemstone Catalogue',icon='ornament'},
    {id='commissions',label='Commissions',title='Commission journal',icon='journal'},
    {id='inventory',label='Inventory',title='Inventory & merchant ledger'},
    {id='extraction',label='Extraction',title='Extraction workshop',icon='tool'},
    {id='faceting',label='Faceting',title='Faceting & jewellery'},
    {id='automation',label='Batch plans',title='Acquisition plans'},
    {id='settings',label='Settings',title='Preferences'}
}
function M.mount(s,page)
    s.mount=page
    if page and not s.pages[page] then
        s.pages[page]={}
        if page~='catalogue' then
            W.panel(s,0.07,0.19,0.93,0.94,Theme.brass)
            W.panel(s,0.074,0.194,0.926,0.936,Theme.parchment)
            W.art(s,'paper',0.077,0.197,0.923,0.933,0.12)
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
    for key,label in pairs(s.navLabels) do W.set(label,(key==id and '> ' or '')..s.navNames[key]); W.selected(s.navButtons[key],label,key==id,false) end
    if chosen.note then W.set(s.placeholder,chosen.label..'\n\nNot available yet.\n'..chosen.note); s.placeholder:SetVisibility(0)
    else s.placeholder:SetVisibility(2) end
end
function M.build(s)
    s.pages={}; s.navLabels={}; s.navNames={}; s.navButtons={}
    W.panel(s,0.009,0.085,0.16,0.973,Theme.brass)
    W.panel(s,0.013,0.09,0.156,0.967,Theme.sidebar)
    W.art(s,'ornament',0.040,0.76,0.129,0.91,0.45)
    W.panel(s,0.34,0.093,0.80,0.166,Theme.brass)
    W.panel(s,0.345,0.098,0.795,0.161,Theme.sidebar)
    W.art(s,'ribbon',0.345,0.10,0.795,0.158,0.40)
    s.pageTitle=W.text(s,'Gemstone Catalogue',Theme.accent,26)
    pcall(function() s.pageTitle:SetJustification(2) end)
    W.place(s,s.pageTitle,0.35,0.103,0.79,0.16)
    for i,page in ipairs(M.pages) do
        local id=page.id
        local y=0.164+(i-1)*0.082
        W.art(s,'tabFrame',0.018,y-0.004,0.151,y+0.077,0.40)
        local btn,label=W.button(s,page.label,function() M.show(s,id) end)
        W.place(s,btn,0.019,y,0.151,y+0.072)
        -- Keep the full button hit target; actual asset icons are hit-test invisible.
        if page.icon then W.art(s,page.icon,0.022,y+0.009,0.047,y+0.062,0.90) end
        s.navLabels[id]=label; s.navNames[id]=page.label; s.navButtons[id]=btn
    end
    W.place(s,W.text(s,'F1 / F8',Theme.accent,16),0.034,0.925,0.139,0.96)
    s.placeholder=W.text(s,'')
    W.place(s,s.placeholder,0.18,0.22,0.97,0.90)
    s.placeholder:SetVisibility(2)
end
return M
