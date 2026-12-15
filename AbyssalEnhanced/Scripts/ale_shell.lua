-- Shared application navigation. Only the catalogue and settings are implemented.
local W=require('ale_widgets')
local M={}
M.pages={
    {id='catalogue',label='Catalogue'},
    {id='commissions',label='Commissions',note='Planned v0.3.0: live request conditions and exact game colour matching.'},
    {id='inventory',label='Inventory',note='Planned v0.4.0: live inventory and merchant stock.'},
    {id='extraction',label='Extraction',note='Planned v0.5.0: extraction planning. No automatic tool actions.'},
    {id='faceting',label='Faceting',note='Planned v0.6.0: facet and jewellery analysis.'},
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
        for _,w in ipairs(items) do w:SetVisibility(key==id and 0 or 2) end
    end
    for _,item in ipairs(s.controls) do item.pressed=false end
    for _,item in ipairs(s.rowControls) do item.pressed=false end
    s.page=id
    for key,label in pairs(s.navLabels) do W.set(label,(key==id and '> ' or '')..s.navNames[key]) end
    if chosen.note then W.set(s.placeholder,chosen.label..'\n\nNot available yet.\n'..chosen.note); s.placeholder:SetVisibility(0)
    else s.placeholder:SetVisibility(2) end
end
function M.build(s)
    s.pages={}; s.navLabels={}; s.navNames={}
    for i,page in ipairs(M.pages) do
        local id=page.id
        local x=0.08+(i-1)*0.14
        local btn,label=W.button(s,page.label,function() M.show(s,id) end)
        W.place(s,btn,x,0.135,x+0.14,0.185)
        s.navLabels[id]=label; s.navNames[id]=page.label
    end
    s.placeholder=W.text(s,'')
    W.place(s,s.placeholder,0.08,0.22,0.92,0.90)
    s.placeholder:SetVisibility(2)
end
return M
