-- Experimental non-interactive UMG overlay. Only creates mod-owned widgets.
-- Never changes mouse, focus, movement, game HUD or player input mode.
local C=require('ale_core')
local M={enabled=false,root=nil,text=nil}
local function get(path)
    local v=StaticFindObject(path); assert(C.valid(v),'Missing '..path); return v
end
local function create(class,outer)
    local o=StaticConstructObject(class,outer); assert(C.valid(o),'UMG construction failed'); return o
end
function M.close()
    if C.valid(M.root) then M.root:RemoveFromParent() end
    M.root=nil; M.text=nil
end
function M.visible() return C.valid(M.root) and C.try(function() return M.root:IsInViewport() end)==true end
function M.update(s)
    if not M.visible() or not C.valid(M.text) then return false end
    M.text:SetText(FText(s)); return true
end
function M.open(s)
    assert(M.enabled,'Experimental UI not enabled; enter ale_ui in game console')
    if M.visible() then return M.update(s) end
    M.close()
    local ok,err=pcall(function()
        local helper=require('UEHelpers')
        local pc=helper.GetPlayerController(); assert(C.valid(pc),'No local player controller')
        local lib=get('/Script/UMG.Default__WidgetBlueprintLibrary')
        local widget=lib:Create(pc,get('/Script/UMG.UserWidget'),pc)
        assert(C.valid(widget),'Cannot create UserWidget'); M.root=widget
        local tree=create(get('/Script/UMG.WidgetTree'),widget); widget.WidgetTree=tree
        local canvas=create(get('/Script/UMG.CanvasPanel'),tree); tree.RootWidget=canvas
        local border=create(get('/Script/UMG.Border'),tree)
        local slot=canvas:AddChildToCanvas(border); assert(C.valid(slot),'Cannot create Canvas slot')
        slot:SetAnchors({Minimum={X=0,Y=0},Maximum={X=0,Y=0}})
        slot:SetPosition({X=30,Y=75}); slot:SetSize({X=820,Y=560})
        border:SetBrushColor({R=0.025,G=0.03,B=0.045,A=0.94})
        border:SetPadding({Left=18,Top=14,Right=18,Bottom=14})
        local text=create(get('/Script/UMG.TextBlock'),tree); M.text=text
        border:SetContent(text); text:SetText(FText(s))
        -- Optional API: keep proven overlay even if wrap is unavailable.
        pcall(function() text:SetAutoWrapText(true) end)
        -- Keep the existing font object/typeface; change only size.
        local fontOK,fontErr=pcall(function()
            local font=text.Font
            font.Size=18
            text:SetFont(font)
        end)
        local clipOK,clipErr=pcall(function() border:SetClipping(3) end) -- ClipToBoundsAlways
        if not clipOK then
            clipOK,clipErr=pcall(function() border.Clipping=3 end)
        end
        if not fontOK then print('[AbyssalEnhanced] UI font fallback: '..tostring(fontErr)..'\n') end
        if not clipOK then print('[AbyssalEnhanced] UI clipping unavailable: '..tostring(clipErr)..'\n') end
        text:SetColorAndOpacity({SpecifiedColor={R=0.93,G=0.93,B=0.93,A=1},ColorUseRule=0})
        widget:SetVisibility(3) -- HitTestInvisible; no mouse capture.
        widget:AddToViewport(1000)
        assert(widget:IsInViewport(),'UMG root not in viewport')
    end)
    if not ok then pcall(M.close); M.enabled=false; error('Experimental UI failed; disabled for session: '..tostring(err)) end
    return true
end
return M
