-- Shared mineral table: real UMG columns when available, plain text fallback.
local W=require('ale_widgets')
local C=require('ale_core')
local P=require('ale_presentation')
local Theme=require('ale_theme')
local M={}
local function style(item,active)
    if item.cells then
        W.set(item.cells[1],(active and '> ' or '')..item.name)
        for _,cell in ipairs(item.cells) do W.selected(item.widget,cell,active,true) end
    else
        W.set(item.label,(active and '> ' or '')..item.caption)
        W.selected(item.widget,item.label,active,true)
    end
end
function M.select(s,id,onSelect)
    for _,item in ipairs(s.rowControls) do style(item,item.id==id) end
    if onSelect then onSelect(id) end
end
function M.render(s,rows,selected,format,onSelect)
    s.list:ClearChildren(); s.rowControls={}
    if s.columnSupport==nil then
        s.columnSupport=pcall(function() W.columns(s,{'Mineral','Family','Rank','H','T'},Theme.ink) end)
    end
    local structured=s.columnSupport
    if structured then
        local ok,header=pcall(W.columns,s,{'Mineral','Family','Rank','H','T'},Theme.ink)
        if ok then s.list:AddChild(header) else structured=false; s.columnSupport=false end
    end
    for _,r in ipairs(rows) do
        local id=r.id; local caption=format(r)
        local w,t=W.button(s,caption,function() M.select(s,id,onSelect) end,s.rowControls)
        local item=s.rowControls[#s.rowControls]; item.id=id; item.caption=caption
        if structured then
            local ok,box,cells=pcall(function()
                local c=r.Color
                if not c or type(c.R)~='number' or type(c.G)~='number' or type(c.B)~='number' then c=Theme.muted end
                local b,labels=W.columns(s,{C.name(r),C.family(r),P.number(r.GemRank),P.number(r.Hardness),P.number(r.Toughness)},Theme.ink,{R=c.R,G=c.G,B=c.B,A=1})
                w:SetContent(b); return b,labels
            end)
            if ok then item.cells=cells; item.name=C.name(r)
            else pcall(function() w:SetContent(t) end) end
        end
        style(item,id==selected)
        s.list:AddChild(w)
    end
    pcall(function() s.list:ScrollToStart() end)
end
return M
