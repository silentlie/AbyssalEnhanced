-- Inserted immediately before return M in staged ale_interactive.lua.
-- Read-only inspection of real native UMG state; does not invoke handlers.
function M.ciSnapshot()
    local s=session
    if not s then return {active=false} end
    return {active=true,viewport=C.valid(s.root) and s.root:IsInViewport(),
        page=s.page or '',query=s.model.query or '',count=#(s.filtered or {}),
        selected=s.model.selected or '',pinned=s.compareId or '',
        status=C.scalar(s.status:GetText()) or '',available=s.model.available==true,
        detail=type(s.detail)=='table' and (s.detail.ciText or ''):sub(1,300) or '',cursor=C.scalar(C.get(s.pc,'bShowMouseCursor'))}
end
