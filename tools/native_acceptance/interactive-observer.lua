-- Diagnostic adapter for staged candidate only. Never invokes application handlers.
local function probe(fn)
    local ok,v=pcall(fn)
    if ok then return v end
    return {error=tostring(v)}
end
local function vec(v) return {x=v.X,y=v.Y} end
local function geometry(w,slate)
    return probe(function()
        local g=w:GetCachedGeometry()
        return {absolute=vec(slate:GetAbsoluteSize(g)),localSize=vec(slate:GetLocalSize(g)),
            origin=vec(slate:LocalToAbsolute(g,{X=0,Y=0}))}
    end)
end
local function slotRect(w)
    return probe(function()
        local slot=w.Slot
        assert(C.valid(slot),'Canvas slot unavailable')
        local a=slot:GetAnchors()
        local o=slot:GetOffsets()
        local min,max=a.Minimum,a.Maximum
        assert(max.X>min.X and max.Y>min.Y,'Expected stretched anchors')
        return {x=min.X,y=min.Y,w=max.X-min.X,h=max.Y-min.Y,
            offsets={left=o.Left,right=o.Right,top=o.Top,bottom=o.Bottom}}
    end)
end
local function nonzero(g)
    return g and g.absolute and g.absolute.x>0 and g.absolute.y>0
end
local function relative(g,root)
    if nonzero(g) and nonzero(root) then
        return {x=(g.origin.x-root.origin.x)/root.absolute.x,y=(g.origin.y-root.origin.y)/root.absolute.y,
            w=g.absolute.x/root.absolute.x,h=g.absolute.y/root.absolute.y}
    end
end
function M.ciSnapshot()
    local s=session
    if not s then return {active=false} end
    local report={active=true,viewport=C.valid(s.root) and s.root:IsInViewport(),
        page=s.page or '',query=s.model.query or '',count=#(s.filtered or {}),
        selected=s.model.selected or '',pinned=s.compareId or '',
        status=C.scalar(s.status:GetText()) or '',available=s.model.available==true,
        detail=type(s.detail)=='table' and (s.detail.ciText or ''):sub(1,1200) or '',
        cursor=C.scalar(C.get(s.pc,'bShowMouseCursor')),targets={},
        first=s.filtered[1] and s.filtered[1].id or '',descending=s.model.descending,
        resourceBindings=s.resourceBindings or {},fontBindings=s.fontBindings or {},
        gemPreview=probe(function()
            local function brushPath(w)
                assert(C.valid(w),'Gem preview widget unavailable')
                return C.scalar(C.get(C.get(w,'Brush'),'ResourceObject')) or ''
            end
            return {base=brushPath(s.gemBase),symbol=brushPath(s.gemSymbol)}
        end),filters={},pageReports=C.array(),pageRowCount=#((s.pageRows or {})[s.page] or {}),
        preferences={rememberFilters=Config.get().rememberFilters,defaultLicenceOnly=Config.get().defaultLicenceOnly}}
    local slate=StaticFindObject('/Script/UMG.Default__SlateBlueprintLibrary')
    report.root=geometry(s.root,slate)
    report.canvas=geometry(s.canvas,slate)
    report.viewportSize=probe(function() return vec(s.lib:GetViewportSize(s.pc)) end)
    report.viewportScale=probe(function() return s.lib:GetViewportScale(s.pc) end)
    report.rootVisibility=probe(function() return s.root:GetVisibility() end)
    report.canvasVisibility=probe(function() return s.canvas:GetVisibility() end)
    report.desired=probe(function() return vec(s.canvas:GetDesiredSize()) end)
    local root=nonzero(report.canvas) and report.canvas or report.root
    local function add(name,w,isCombo)
        local g=geometry(w,slate)
        local slot=slotRect(w)
        local r=relative(g,root)
        local source='cached'
        if not r or r.w<=0 or r.h<=0 then
            source='slot'
            if not slot.error then r={x=slot.x,y=slot.y,w=slot.w,h=slot.h} else r={} end
        end
        r.source=source; r.geometry=g; r.slot=slot
        r.hovered=probe(function() return w:IsHovered() end)
        if name~='input' and not isCombo then r.pressed=probe(function() return w:IsPressed() end) end
        report.targets[name]=r
    end
    for name,w in pairs(s.ciTargets or {}) do if s.page=='catalogue' or name=='close' then add(name,w) end end
    if s.page=='catalogue' then
        for _,f in ipairs(s.filters) do
            report.filters[f.key]={value=s.model[f.key],next=f.values[2],combo=f.combo~=nil}
            local entry=report.filters[f.key]
            if f.combo then
                entry.open=probe(function() return f.combo:IsOpen() end)
                entry.index=probe(function() return f.combo:GetSelectedIndex() end)
                entry.option=probe(function() return C.scalar(f.combo:GetSelectedOption()) end)
                entry.focus=probe(function() return f.combo:HasKeyboardFocus() end)
            end
            if f.ciWidget then add('filter_'..f.key,f.ciWidget,f.combo~=nil) end
        end
    end
    for name,w in pairs((s.ciPageTargets or {})[s.page] or {}) do add('view_'..name,w) end
    local status=(s.ciLedgerStatus or {})[s.page]
    if status then report.ledgerStatus=C.scalar(status:GetText()) or '' end
    for _,r in ipairs((s.ciPageReports or {})[s.page] or {}) do report.pageReports[#report.pageReports+1]=(r.ciText or ''):sub(1,1200) end
    for name,w in pairs(s.navButtons or {}) do add('nav_'..name,w) end
    if s.page=='catalogue' and s.rowControls[1] then
        local row=s.rowControls[1]
        local layout={structured=row.cells~=nil,cells=C.array(),header=C.array(),row=geometry(row.widget,slate)}
        report.tableLayout=layout
        if row.cells then for _,w in ipairs(row.cells) do layout.cells[#layout.cells+1]=geometry(w,slate) end end
        if s.ciHeader then
            for i=0,7 do layout.header[#layout.header+1]=probe(function() return geometry(s.ciHeader:GetChildAt(i),slate) end) end
        end
    end
    return report
end
