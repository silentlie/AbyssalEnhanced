-- Opt-in native UMG experiment. All objects and input changes belong to this window.
-- UE4SS RegisterHook does not hook delegates; sample pressed/released state on game thread.
local C=require('ale_core')
local W=require('ale_where')
local Model=require('ale_catalogue')
local P=require('ale_presentation')
local M={}
local session=nil
local remembered=nil
local Shell=require('ale_shell')
local Table=require('ale_table')
local Config=require('ale_config')
local Views=require('ale_views')
local Plan=require('ale_planning')
local function log(s) print('[AbyssalEnhanced] Interactive: '..tostring(s)..'\n') end
local Widgets=require('ale_widgets')
local Theme=require('ale_theme')
local find,create,text,place,button,set=Widgets.find,Widgets.create,Widgets.text,Widgets.place,Widgets.button,Widgets.set
local function chosen(s)
    for _,r in ipairs(s.filtered or {}) do if r.id==s.model.selected then return r end end
end
local function detailMode(s,mode)
    for key,pair in pairs(s.detailButtons or {}) do Widgets.selected(pair[1],pair[2],key==mode,false) end
end
local function gemPreviewColour(s,colour)
    local base={R=math.max(0,colour.R*0.48),G=math.max(0,colour.G*0.48),B=math.max(0,colour.B*0.48),A=1}
    -- Tint the circular native sphere itself; a square Border swatch made the
    -- preview look like a flat colour tile rather than a faceted specimen.
    if s.gemBase then pcall(function() s.gemBase:SetColorAndOpacity(base) end) end
    if s.gemSymbol then pcall(function() s.gemSymbol:SetColorAndOpacity(colour) end) end
end
-- Render the selected mineral through the private preview pipeline and bind the
-- slot's dedicated native render target to the detail-panel gem image. Honest:
-- when no native host is attached (offline, or capability missing) the static
-- tinted sphere remains and nothing is invented. Never binds the game's shared
-- render target; the slot owns its dedicated camera and target.
-- One stable slot serves the detail panel: selection changes re-bind the same
-- dedicated geometry in place. Per-row slots would spawn display actors for
-- every row ever clicked and never release them, starving the game loop.
local PREVIEW_SLOT='catalogue-detail'
-- Production shows the static tinted fallback until the live path proves
-- specimen-specific pixels AND the capture-actor leak is fixed (issue #47):
-- claim/render here would spawn a capture actor per selection and bind
-- world-level pixels to the hero image. Flip to true only with native evidence.
local LIVE_PREVIEW_ENABLED=false
local function renderGemPreview(s,r)
    if not LIVE_PREVIEW_ENABLED then return end
    if not r then return end
    local ok,P=pcall(require,'ale_preview')
    if not ok then return end
    local pipe=P.default()
    local id=PREVIEW_SLOT
    local colour=(r.Color and type(r.Color.R)=='number') and {R=r.Color.R,G=r.Color.G,B=r.Color.B,A=1} or {R=0.35,G=0.35,B=0.35,A=1}
    if pipe.claim(id,'catalogue://preview',{gem=C.name(r),color=colour})~=true then return end
    local cmd=pipe.render3d(id,{gem=C.name(r),color=colour})
    if cmd.command~='draw3d' or not cmd.hostRendered then return end
    local target=pipe.nativeTarget(id)
    if not target then return end
    -- The game displays captures through materials that sample the target; a
    -- raw render target bound straight to a brush renders flat black in this
    -- engine. Prefer the slot's transient dynamic material, then the direct
    -- texture binding (two-argument arity first: the one-argument call fails
    -- UFunction setup on this surface), falling back to the Slate brush
    -- resource when both method surfaces are unavailable.
    local mid=pipe.previewMaterial(id)
    if s.gemBase then
        pcall(function()
            if mid and C.valid(mid) then
                local ok=pcall(function() s.gemBase:SetBrushFromMaterial(mid) end)
                if ok then return end
            end
            local ok=pcall(function() s.gemBase:SetBrushFromTexture(target,false) end)
            if ok then return end
            ok=pcall(function() s.gemBase:SetBrushFromTexture(target) end)
            if ok then return end
            -- Native-verified fallback: assign the render target straight onto
            -- the image's Slate brush resource (the method surface above is
            -- absent in this engine; the brush path renders real capture content).
            local brush=s.gemBase.Brush
            brush.ResourceObject=target
            brush.DrawAs=3
            s.gemBase:SetBrush(brush)
        end)
    end
end
local function details(s)
    detailMode(s,'details')
    local r=chosen(s)
    set(s.detail,Model.detail(s.model,r))
    set(s.heroName,r and C.name(r) or 'No mineral selected')
    set(s.heroMeta,r and (C.family(r)..' | Rank '..P.number(r.GemRank)) or 'Choose a gemstone from the catalogue')
    if r and r.Color and type(r.Color.R)=='number' and type(r.Color.G)=='number' and type(r.Color.B)=='number' then
        local colour={R=r.Color.R,G=r.Color.G,B=r.Color.B,A=1}
        gemPreviewColour(s,colour)
    else gemPreviewColour(s,{R=0.2,G=0.2,B=0.2,A=1}) end
    renderGemPreview(s,r)
end
local function updateStatus(s)
    local pinned=s.compareId and Plan.find(s.model.rows,s.compareId)
    local status=tostring(#s.filtered)..' results | Licence '..s.model.licence..' | Pinned: '..(pinned and C.name(pinned) or 'None')..' | Display colours approximate'
    set(s.status,status); Widgets.tooltip(s.status,status)
end
local function redraw(s)
    s.pendingQuery=nil; s.queryTicks=0
    s.filtered=Model.filter(s.model)
    Table.render(s,s.filtered,s.model.selected,P.row,function(id) s.model.selected=id; details(s) end)
    for _,f in ipairs(s.filters) do
        if f.label then set(f.label,f.format(s.model[f.key])) end
    end
    set(s.availableLabel,s.model.available and 'My licence' or 'All gems')
    if s.direction then set(s.direction,s.model.descending and 'Descending' or 'Ascending') end
    pcall(function() s.list:ScrollToStart() end)
    updateStatus(s)
    details(s)
end
-- Native combo boxes have no Lua delegate requirement: read selection on the existing timer.
-- If construction or string marshalling fails, retain a cycling button.
local function filter(s,key,values,format,x,y,r,b)
    local f={key=key,values=values,format=format}
    local w
    local ok,err=pcall(function()
        w=create(s,'ComboBoxString')
        if not Widgets.comboStyle(w) then log('Dropdown styling unavailable: '..key) end
        for _,v in ipairs(values) do w:AddOption(format(v)) end
        local index=0; for i,v in ipairs(values) do if v==s.model[key] then index=i-1; break end end
        w:SetSelectedIndex(index)
        assert(w:GetSelectedIndex()==index,'ComboBox selection unavailable')
        place(s,w,x,y,r,b)
        f.combo=w
    end)
    if not ok then
        if w and C.valid(w) then pcall(function() w:RemoveFromParent() end) end
        log('Dropdown fallback '..key..': '..tostring(err))
        local btn; btn,f.label=button(s,format(s.model[key]),function()
            s.model[key]=Model.cycle(values,s.model[key]); redraw(s)
        end)
        place(s,btn,x,y,r,b)
    end
    s.filters[#s.filters+1]=f
end
local function reset(s)
    Model.reset(s.model)
    s.input:SetText(FText(''))
    for _,f in ipairs(s.filters) do if f.combo then f.combo:SetSelectedIndex(0) end end
    redraw(s)
end
local function sources(s,all)
    local r=chosen(s); if not r then return end
    detailMode(s,all and 'all' or 'licence')
    set(s.heroName,C.name(r)); set(s.heroMeta,all and 'All source pools' or 'Current licence pools')
    local found=Model.sources(s.model,r,all)
    local lines={C.name(r)..' | '..#found..' candidates','Pool evidence only; stock/reputation unknown.',''}
    for _,x in ipairs(found) do lines[#lines+1]=W.sourceDetail(x); lines[#lines+1]='' end
    if #found==0 then lines[#lines+1]='No matches in captured pools; not proof of absence.' end
    set(s.detail,table.concat(lines,'\n'))
end
function M.active() return session~=nil end
function M.close()
    local s=session; session=nil
    if not s then return true end
    if s.ready then
        if Config.get().rememberFilters then
            -- Capture the latest edit even if close precedes the search debounce.
            local ok,q=pcall(function() return C.scalar(s.input:GetText()) end)
            if ok and type(q)=='string' then s.model.query=q end
            remembered=Model.snapshot(s.model)
        else remembered=nil end
    end
    local errors={}
    local function attempt(fn) local ok,e=pcall(fn); if not ok then errors[#errors+1]=tostring(e) end end
    if s.timer then attempt(function() CancelDelayedAction(s.timer) end) end
    if s.root and C.valid(s.root) then attempt(function() s.root:RemoveFromParent() end) end
    -- Release the detail-panel preview slot so closing the catalogue destroys
    -- its display geometry instead of leaking it into the world.
    attempt(function()
        local ok,P=pcall(require,'ale_preview')
        if ok and type(P)=='table' and P.default then
            local pipe=P.default()
            if pipe and pipe.release then pipe.release(PREVIEW_SLOT) end
        end
    end)
    if s.ownsInput and C.valid(s.pc) then
        attempt(function() s.lib:SetInputMode_GameOnly(s.pc,true) end)
        attempt(function() s.pc.bShowMouseCursor=s.oldCursor end)
    end
    if #errors>0 then log('Cleanup warning: '..table.concat(errors,'; ')); return false end
    return true
end
local function poll(s)
    if session~=s then return end
    if not C.valid(s.root) or not s.root:IsInViewport() then M.close(); return end
    if Widgets.scan(s.controls,s.page) then return end
    if s.page~='catalogue' then
        local group=s.pageRows and s.pageRows[s.page]
        if group then Widgets.scan(group,s.page) end
        return
    end
    if Widgets.scan(s.rowControls,s.page) then return end
    local changed=false
    for _,f in ipairs(s.filters) do
        if f.combo then
            local i=f.combo:GetSelectedIndex()
            if type(i)=='number' and f.values[i+1]~=nil and s.model[f.key]~=f.values[i+1] then
                s.model[f.key]=f.values[i+1]; changed=true
            end
        end
    end
    local q=C.scalar(s.input:GetText())
    if type(q)=='string' and q~=s.model.query then
        if q~=s.pendingQuery then s.pendingQuery=q; s.queryTicks=0 else s.queryTicks=s.queryTicks+1 end
        if s.queryTicks>=8 then s.model.query=q; changed=true end
    else s.pendingQuery=nil; s.queryTicks=0 end
    if changed then redraw(s) end
end
function M.open(rows,mods,licence,getSources)
    if session then return true end
    local s={controls={},rowControls={},filters={},model=Model.new(rows,mods,licence,getSources)}
    local prefs=Config.get()
    s.model.available=prefs.defaultLicenceOnly
    if prefs.rememberFilters then Model.restore(s.model,remembered) else remembered=nil end
    session=s
    local stage='preflight'
    local ok,err=pcall(function()
        assert(type(LoopInGameThreadWithDelay)=='function' and type(CancelDelayedAction)=='function','Game-thread timer API unavailable')
        s.pc=require('UEHelpers').GetPlayerController()
        assert(C.valid(s.pc),'No local player controller')
        -- The game manages cursor visibility independently of menu state.
        -- Accept both booleans; do not infer input mode from this flag.
        local raw=C.get(s.pc,'bShowMouseCursor')
        s.oldCursor=C.scalar(raw)
        log('Cursor before open: '..tostring(s.oldCursor)..' (raw type '..type(raw)..')')
        assert(type(s.oldCursor)=='boolean','Cannot read cursor state; refusing to change player input')
        stage='widget root'
        s.lib=find('Default__WidgetBlueprintLibrary')
        s.root=s.lib:Create(s.pc,find('UserWidget'),s.pc)
        assert(C.valid(s.root),'Cannot create window')
        s.tree=StaticConstructObject(find('WidgetTree'),s.root)
        assert(C.valid(s.tree),'Cannot create widget tree')
        s.root.WidgetTree=s.tree
        stage='canvas and controls'
        -- Reference-inspired codex workspace: fixed sidebar, wide table, persistent inspector.
        s.canvas=create(s,'CanvasPanel'); s.tree.RootWidget=s.canvas
        Widgets.panel(s,0.002,0.005,0.998,0.995,Theme.brass)
        Widgets.panel(s,0.006,0.010,0.994,0.990,Theme.panel)
        Widgets.panel(s,0.008,0.076,0.992,0.080,Theme.brass)
        local heading=text(s,'ABYSSAL ENHANCED',Theme.accent,25)
        place(s,heading,0.023,0.009,0.35,0.077)
        place(s,text(s,'Artisan’s Lapidary  |  Workshop reference',Theme.text,16),0.35,0.014,0.73,0.077)
        place(s,text(s,'1.0.0-beta.4',Theme.accent,16),0.755,0.014,0.85,0.077)
        local close=button(s,'Close [F1/F8]',M.close); place(s,close,0.855,0.014,0.982,0.071)
        Shell.build(s)
        Shell.mount(s,'catalogue')
        Widgets.panel(s,0.167,0.174,0.665,0.967,Theme.brass)
        Widgets.panel(s,0.172,0.18,0.660,0.961,Theme.parchment)
        -- The square Codex spread fits this near-square catalogue workspace; keep it subtle beneath content.
        Widgets.art(s,'paper',0.172,0.18,0.660,0.961,0.34,{tint=Theme.white})
        -- The Codex background is an illustration of a book, not a tiling paper texture.
        Widgets.panel(s,0.672,0.174,0.984,0.967,Theme.brass)
        Widgets.panel(s,0.677,0.18,0.979,0.961,Theme.sidebar)
        Widgets.art(s,'crystal',0.183,0.192,0.207,0.236,0.72,{tint=Theme.iconGold})
        place(s,text(s,'Search & Filters',Theme.paperHeading,20),0.210,0.190,0.43,0.239)
        place(s,text(s,'Reference index | Read-only',Theme.paperMuted,15),0.43,0.195,0.650,0.239)
        s.input=create(s,'EditableTextBox'); s.input:SetText(FText(s.model.query))
        s.input:SetHintText(FText('Search gemstone name'))
        -- Dark foreground on Unreal's existing light edit box; optional reflected style API.
        if not Widgets.inputStyle(s.input,s) then log('Search contrast styling unavailable') end
        place(s,s.input,0.183,0.244,0.462,0.301)
        local apply=button(s,'Search',function()
            local q=C.scalar(s.input:GetText()); assert(type(q)=='string','Text conversion failed')
            s.model.query=q; redraw(s)
        end); place(s,apply,0.462,0.244,0.556,0.301)
        filter(s,'family',s.model.families,function(v) return v=='' and 'Family: All' or v end,0.183,0.305,0.337,0.362)
        filter(s,'rank',s.model.ranks,function(v) return v==0 and 'Rank: All' or ('Rank '..v) end,0.337,0.305,0.427,0.362)
        local avail; avail,s.availableLabel=button(s,'All gems',function()
            s.model.available=not s.model.available; redraw(s)
        end); place(s,avail,0.183,0.369,0.304,0.426)
        filter(s,'colour',s.model.colours,function(v) return v=='' and 'Colour: All' or v end,0.427,0.305,0.539,0.362)
        filter(s,'sort',s.model.sorts,function(v) return 'Sort: '..v end,0.539,0.305,0.650,0.362)
        local resetButton=button(s,'Reset',function() reset(s) end); place(s,resetButton,0.556,0.244,0.650,0.301)
        local direction,label=button(s,'Ascending',function() s.model.descending=not s.model.descending; redraw(s) end); place(s,direction,0.304,0.369,0.438,0.426)
        s.direction=label
        local pin,pinLabel; pin,pinLabel=button(s,'Pin compare',function()
            local r=chosen(s)
            if s.compareId then s.compareId=nil; set(pinLabel,'Pin compare')
            elseif r then s.compareId=r.id; set(pinLabel,'Clear pin') end
            Widgets.selected(pin,pinLabel,s.compareId~=nil,false)
            Table.markPin(s)
            updateStatus(s)
        end); place(s,pin,0.690,0.890,0.826,0.949)
        local compare,compareLabel=button(s,'Compare',function()
            local r=chosen(s); local p=s.compareId and Plan.find(s.model.rows,s.compareId)
            detailMode(s,'comparison')
            if p and r then set(s.heroName,'Comparison'); set(s.heroMeta,C.name(p)..' / '..C.name(r)); set(s.detail,Plan.compare(p,r)) else set(s.detail,'Select a mineral and Pin compare, then select another and Compare.') end
        end); place(s,compare,0.826,0.890,0.966,0.949)
        s.status=text(s,'',Theme.paperInk,16); place(s,s.status,0.183,0.431,0.650,0.492)
        place(s,text(s,'MINERALS | H hardness · T toughness',Theme.paperHeading,16),0.183,0.487,0.650,0.53)
        Widgets.panel(s,0.180,0.531,0.652,0.952,Theme.outline)
        Widgets.panel(s,0.183,0.535,0.649,0.948,Theme.parchment)
        Widgets.panel(s,0.184,0.537,0.648,0.585,Theme.sidebar)
        local ok,header=pcall(Widgets.columns,s,{'Mineral','Family','Rank','H','T','Colour'},Theme.accent)
        s.columnSupport=ok
        if ok then
            place(s,header,0.188,0.539,0.644,0.584)
        end
        s.list=create(s,'ScrollBox'); place(s,s.list,0.184,ok and 0.586 or 0.537,0.648,0.948)
        -- Inspector hero uses a real colour swatch, never an invented gem thumbnail.
        Widgets.panel(s,0.689,0.195,0.765,0.305,Theme.brass)
        Widgets.panel(s,0.694,0.200,0.760,0.300,Theme.detail)
        s.gemBase=Widgets.art(s,'sphere',0.705,0.213,0.749,0.287,1.0)
        s.gemSymbol=Widgets.art(s,'nobleGem',0.713,0.222,0.741,0.278,0.98,{tint=Theme.iconGold})
        Widgets.art(s,'medallion',0.690,0.195,0.765,0.305,0.76,{tint=Theme.iconGold})
        s.heroName=text(s,'Select a gemstone',Theme.accent,24)
        place(s,s.heroName,0.772,0.195,0.969,0.254)
        s.heroMeta=text(s,'',Theme.text,16)
        place(s,s.heroMeta,0.772,0.254,0.969,0.311)
        Widgets.tooltip(s.heroMeta,'Original in-game faceted crystal icon, tinted by mineral display colour; not a live 3D render.')
        local detailButton,detailLabel=button(s,'Details',function() details(s) end); place(s,detailButton,0.688,0.320,0.775,0.378)
        local sourceButton,sourceLabel=button(s,'My licence',function() sources(s,false) end); place(s,sourceButton,0.775,0.320,0.869,0.378)
        local allButton,allLabel=button(s,'All sources',function() sources(s,true) end); place(s,allButton,0.869,0.320,0.969,0.378)
        s.detailButtons={details={detailButton,detailLabel},licence={sourceButton,sourceLabel},all={allButton,allLabel},comparison={compare,compareLabel}}
        Widgets.panel(s,0.685,0.384,0.971,0.884,Theme.brass)
        Widgets.panel(s,0.690,0.390,0.966,0.878,Theme.parchment)
        -- Keep the report surface flat pending reviewed paper swatches.
        local scroll=create(s,'ScrollBox'); place(s,scroll,0.690,0.390,0.966,0.878)
        s.detail=Widgets.report(s,scroll,true)
        Views.build(s)
        Shell.mount(s,'settings')
        local settingsTitle=text(s,'Preferences | Read-only gameplay',Theme.ink,23)
        place(s,settingsTitle,0.08,0.22,0.92,0.28)
        local rememberLabel,licenceLabel,saveStatus
        local function labels()
            local c=Config.get()
            set(rememberLabel,'Remember filters: '..(c.rememberFilters and 'On' or 'Off'))
            set(licenceLabel,'Default licence filter: '..(c.defaultLicenceOnly and 'On' or 'Off'))
        end
        local remember; remember,rememberLabel=button(s,'Remember filters',function()
            Config.set('rememberFilters',not Config.get().rememberFilters)
            if not Config.get().rememberFilters then remembered=nil end
            labels()
        end); place(s,remember,0.08,0.30,0.43,0.36)
        local licence; licence,licenceLabel=button(s,'Default licence filter',function()
            Config.set('defaultLicenceOnly',not Config.get().defaultLicenceOnly); labels()
        end); place(s,licence,0.08,0.37,0.43,0.43)
        local save=button(s,'Save preferences',function()
            local path,e=Config.save(); set(saveStatus,path and ('Saved: '..path) or ('Save failed: '..tostring(e)))
        end); place(s,save,0.08,0.45,0.30,0.51)
        saveStatus=text(s,'Default licence applies when no filters are remembered. Save preferences to keep across restarts.')
        place(s,saveStatus,0.08,0.52,0.43,0.66)
        Widgets.panel(s,0.49,0.29,0.92,0.88,Theme.brass)
        Widgets.panel(s,0.494,0.294,0.916,0.876,Theme.detail)
        place(s,text(s,'WORKSHOP NOTES',Theme.accent,23),0.51,0.31,0.90,0.37)
        place(s,text(s,'F1  Open application\nF8  Keyboard fallback\nF10 ale_modmenu, then F11  Optional settings\n\nAutomation disabled. No game saves are modified.\n\nDisplay colours are approximate. Native integration requires in-game testing.\n\nNative colour probe (save first):\nale_native_colour RECORD CONDITION confirm',Theme.text,18),0.51,0.38,0.90,0.84)
        labels()
        Shell.mount(s,nil)
        Shell.show(s,'catalogue')
        stage='populate catalogue'
        redraw(s)
        stage='attach viewport'
        s.root:SetVisibility(0)
        s.root:AddToViewport(1000)
        assert(s.root:IsInViewport(),'Window not in viewport')
        -- Only enter modal input after successful construction.
        stage='set modal input'
        s.ownsInput=true
        s.lib:SetInputMode_UIOnlyEx(s.pc,s.input,0,true)
        s.pc.bShowMouseCursor=true
        stage='start polling timer'
        s.timer=LoopInGameThreadWithDelay(20,function()
            local good,e=pcall(poll,s)
            if not good then log(e); M.close() end
        end)
        assert(type(s.timer)=='number','Timer creation failed')
    end)
    if not ok then M.close(); return false,stage..': '..tostring(err) end
    s.ready=true
    log('Application opened successfully')
    return true
end
return M
