-- Shared application navigation. Functional read-only pages.
local W=require('ale_widgets')
local M={}
M.pages={
    {id='catalogue',label='Catalogue'},
    {id='commissions',label='Commissions'},
    {id='inventory',label='Inventory'},
    {id='extraction',label='Extraction'},
    {id='faceting',label='Faceting'},
    {id='automation',label='Batch plans'},
    {id='settings',label='Settings'}
}
function M.mount(s,page)
    s.mount=page
    if page then s.pages[page]=s.pages[page] or {} end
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
    for key,label in pairs(s.navLabels) do W.set(label,(key==id and '> ' or '')..s.navNames[key]); W.selected(s.navButtons[key],label,key==id,false) end
    if chosen.note then W.set(s.placeholder,chosen.label..'\n\nNot available yet.\n'..chosen.note); s.placeholder:SetVisibility(0)
    else s.placeholder:SetVisibility(2) end
end
function M.build(s)
    s.pages={}; s.navLabels={}; s.navNames={}; s.navButtons={}
    for i,page in ipairs(M.pages) do
        local id=page.id
        local width=0.84/#M.pages
        local x=0.08+(i-1)*width
        local btn,label=W.button(s,page.label,function() M.show(s,id) end)
        W.place(s,btn,x,0.135,x+width,0.185)
        s.navLabels[id]=label; s.navNames[id]=page.label; s.navButtons[id]=btn
    end
    s.placeholder=W.text(s,'')
    W.place(s,s.placeholder,0.08,0.22,0.92,0.90)
    s.placeholder:SetVisibility(2)
end
return M
