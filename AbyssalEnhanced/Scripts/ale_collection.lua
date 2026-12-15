-- Shared read-only master/detail view. Records and callbacks are local to this UI session.
local V=require('ale_widgets')
local Theme=require('ale_theme')
local M={}
function M.new(s,page,left,report,status)
    s.pageRows=s.pageRows or {}
    local self={rows={},controls={},selected=nil}
    local function select(i)
        if i and not self.rows[i] then return end
        self.selected=i
        for j,c in ipairs(self.controls) do
            V.set(c.label,(j==i and '> ' or '')..self.rows[j].label)
            V.selected(c.widget,c.label,j==i,true)
        end
        if i then V.set(report,self.rows[i].body) end
    end
    function self:show(body)
        select(nil); V.set(report,body)
    end
    function self:replace(rows,summary,empty)
        self.rows=rows; self.controls={}; self.selected=nil
        s.pageRows[page]=self.controls
        left:ClearChildren()
        V.set(status,summary)
        for i,row in ipairs(rows) do
            local b=V.button(s,row.label,function() select(i) end,self.controls)
            self.controls[#self.controls].page=page
            V.tooltip(b,row.label)
            left:AddChild(b)
        end
        if #rows>0 then select(1) else V.set(report,empty or 'No matching records.') end
        pcall(function() left:ScrollToStart() end)
    end
    return self
end
return M
