-- Reusable scrollable master list, keyed by stable row ID.
local W=require('ale_widgets')
local M={}
function M.select(s,id,onSelect)
    for _,item in ipairs(s.rowControls) do
        W.set(item.label,(item.id==id and '> ' or '')..item.caption)
        W.selected(item.widget,item.label,item.id==id,true)
    end
    if onSelect then onSelect(id) end
end
function M.render(s,rows,selected,format,onSelect)
    s.list:ClearChildren(); s.rowControls={}
    for _,r in ipairs(rows) do
        local id=r.id; local caption=format(r)
        local w,t=W.button(s,caption,function() M.select(s,id,onSelect) end,s.rowControls)
        local item=s.rowControls[#s.rowControls]; item.id=id; item.caption=caption
        W.set(t,(id==selected and '> ' or '')..caption)
        W.selected(w,t,id==selected,true)
        s.list:AddChild(w)
    end
    pcall(function() s.list:ScrollToStart() end)
end
return M
