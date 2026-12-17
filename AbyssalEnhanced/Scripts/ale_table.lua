-- Shared mineral table: real UMG columns when available, plain text fallback.
local W=require('ale_widgets')
local C=require('ale_core')
local P=require('ale_presentation')
local Theme=require('ale_theme')
local M={}
local function style(item,active,pinned)
    if item.cells then
        if item.marker then W.set(item.marker,pinned and '*' or ''); W.selected(item.widget,item.marker,active,true) end
        W.set(item.cells[1],(active and '> ' or '')..item.name)
        for _,cell in ipairs(item.cells) do W.selected(item.widget,cell,active,true) end
    else
        W.set(item.label,(active and '> ' or '')..item.caption)
        W.selected(item.widget,item.label,active,true)
    end
end
function M.select(s,id,onSelect)
    for _,item in ipairs(s.rowControls) do style(item,item.id==id,item.id==s.compareId) end
    if onSelect then onSelect(id) end
end
function M.markPin(s)
    for _,item in ipairs(s.rowControls) do style(item,item.id==s.model.selected,item.id==s.compareId) end
end
function M.render(s,rows,selected,format,onSelect)
    s.list:ClearChildren(); s.rowControls={}
    local structured=s.columnSupport
    for _,r in ipairs(rows) do
        local id=r.id; local caption=format(r)
        local w,t=W.button(s,caption,function() M.select(s,id,onSelect) end,s.rowControls)
        local item=s.rowControls[#s.rowControls]; item.id=id; item.caption=caption
        W.tooltip(w,caption)
        if structured then
            local ok,box,cells,marker=pcall(function()
                local c=r.Color
                if not c or type(c.R)~='number' or type(c.G)~='number' or type(c.B)~='number' then c=Theme.muted end
                local b,labels,mark=W.columns(s,{C.name(r),C.family(r),P.number(r.GemRank),P.number(r.Hardness),P.number(r.Toughness),(P.colour(r))},Theme.ink,{R=c.R,G=c.G,B=c.B,A=1})
                w:SetContent(b)
                -- A Button's content slot defaults to non-filling alignment.
                -- Without Fill, the weighted columns compress to their desired size
                -- and collide instead of sharing the full row width.
                local aligned=pcall(function()
                    b.Slot:SetHorizontalAlignment(0) -- HAlign_Fill
                end)
                if aligned then
                    pcall(function() b.Slot:SetVerticalAlignment(2) end) -- VAlign_Center
                    return b,labels,mark
                end
                w:SetContent(t)
                return nil,nil
            end)
            if ok and box then item.cells=cells; item.marker=marker; item.name=C.name(r)
            else pcall(function() w:SetContent(t) end) end
        end
        style(item,id==selected,id==s.compareId)
        s.list:AddChild(w)
    end
    pcall(function() s.list:ScrollToStart() end)
end
return M
