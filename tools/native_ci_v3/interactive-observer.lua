-- CI-only inspection of the real rendered widget tree. No input handlers invoked.
local function ciRect(w,slate)
    local g=w:GetCachedGeometry()
    local p=slate:LocalToAbsolute(g,{X=0,Y=0})
    local size=slate:GetAbsoluteSize(g)
    assert(type(p.X)=='number' and type(p.Y)=='number' and type(size.X)=='number' and type(size.Y)=='number','Geometry fields unavailable')
    return {x=p.X,y=p.Y,w=size.X,h=size.Y}
end
local function ciRelative(w,slate,root)
    local r=ciRect(w,slate)
    assert(root.w>0 and root.h>0,'Root geometry not ready')
    return {x=(r.x-root.x)/root.w,y=(r.y-root.y)/root.h,w=r.w/root.w,h=r.h/root.h}
end
function M.ciSnapshot()
    local s=session
    if not s then return {active=false} end
    local report={active=true,viewport=C.valid(s.root) and s.root:IsInViewport(),
        page=s.page or '',query=s.model.query or '',count=#(s.filtered or {}),
        selected=s.model.selected or '',pinned=s.compareId or '',
        status=C.scalar(s.status:GetText()) or '',available=s.model.available==true,
        detail=type(s.detail)=='table' and (s.detail.ciText or ''):sub(1,300) or '',
        cursor=C.scalar(C.get(s.pc,'bShowMouseCursor')),targets={}}
    local ok,err=pcall(function()
        local slate=StaticFindObject('/Script/UMG.Default__SlateBlueprintLibrary')
        assert(C.valid(slate),'SlateBlueprintLibrary unavailable')
        local root=ciRect(s.canvas,slate)
        report.root=root
        for name,w in pairs(s.ciTargets or {}) do
            if s.page=='catalogue' or name=='close' then
                local good,r=pcall(ciRelative,w,slate,root)
                if good then
                    r.hovered=w:IsHovered()
                    if name~='input' then r.pressed=w:IsPressed() end
                    report.targets[name]=r
                else report.targets[name]={error=tostring(r)} end
            end
        end
        for name,w in pairs(s.navButtons or {}) do
            local good,r=pcall(ciRelative,w,slate,root)
            if good then
                r.hovered=w:IsHovered(); r.pressed=w:IsPressed()
                report.targets['nav_'..name]=r
            else report.targets['nav_'..name]={error=tostring(r)} end
        end
        if s.page=='catalogue' and s.rowControls[1] then
            local row=s.rowControls[1]
            local layout={structured=row.cells~=nil,cells=C.array(),header=C.array()}
            report.tableLayout=layout
            local success,why=pcall(function()
                layout.row=ciRelative(row.widget,slate,root)
                if row.cells then
                    for _,w in ipairs(row.cells) do layout.cells[#layout.cells+1]=ciRelative(w,slate,root) end
                end
                if s.ciHeader then
                    for i=1,5 do layout.header[#layout.header+1]=ciRelative(s.ciHeader:GetChildAt(i),slate,root) end
                end
            end)
            if not success then layout.error=tostring(why) end
        end
    end)
    if not ok then report.geometryError=tostring(err) end
    return report
end
