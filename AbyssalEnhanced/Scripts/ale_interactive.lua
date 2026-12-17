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
local function details(s)
    detailMode(s,'details')
    local r=chosen(s)
    set(s.detail,Model.detail(s.model,r))
    if r and r.Color and type(r.Color.R)=='number' and type(r.Color.G)=='number' and type(r.Color.B)=='number' then
        s.swatch:SetBrushColor({R=r.Color.R,G=r.Color.G,B=r.Color.B,A=1})
    else s.swatch:SetBrushColor({R=0.2,G=0.2,B=0.2,A=1}) end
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
        -- Full viewport modal with inset contents; no original widgets modified.
        s.canvas=create(s,'CanvasPanel'); s.tree.RootWidget=s.canvas
        Widgets.panel(s,0.035,0.035,0.965,0.965,Theme.brass)
        Widgets.panel(s,0.039,0.039,0.961,0.961,Theme.panel)
        Widgets.panel(s,0.055,0.195,0.945,0.945,Theme.brass)
        Widgets.panel(s,0.059,0.199,0.941,0.941,Theme.parchment)
        Widgets.panel(s,0.065,0.117,0.935,0.121,Theme.brass)
        Widgets.panel(s,0.065,0.19,0.935,0.194,Theme.brass)
        local heading=text(s,'ABYSSAL ENHANCED',Theme.accent,24)
        heading:SetColorAndOpacity(Theme.slate(Theme.accent))
        place(s,heading,0.08,0.048,0.38,0.115)
        place(s,text(s,'Artisan’s Lapidary  |  Workshop reference',Theme.text,16),0.385,0.062,0.70,0.115)
        place(s,text(s,'1.0.0-beta.4',Theme.accent,16),0.70,0.08,0.78,0.13)
        local close=button(s,'Close [F1/F8]',M.close); place(s,close,0.78,0.08,0.92,0.13)
        Shell.build(s)
        Shell.mount(s,'catalogue')
        place(s,text(s,'Gemstone Catalogue',Theme.ink,23),0.08,0.205,0.51,0.25)
        place(s,text(s,'Reference index  |  Read-only',Theme.muted,18),0.53,0.205,0.92,0.25)
        s.input=create(s,'EditableTextBox'); s.input:SetText(FText(s.model.query))
        s.input:SetHintText(FText('Search gemstone name'))
        -- Dark foreground on Unreal's existing light edit box; optional reflected style API.
        if not Widgets.inputStyle(s.input) then log('Search contrast styling unavailable') end
        place(s,s.input,0.08,0.255,0.41,0.305)
        local apply=button(s,'Search',function()
            local q=C.scalar(s.input:GetText()); assert(type(q)=='string','Text conversion failed')
            s.model.query=q; redraw(s)
        end); place(s,apply,0.41,0.255,0.51,0.305)
        filter(s,'family',s.model.families,function(v) return v=='' and 'Family: All' or v end,0.51,0.255,0.70,0.305)
        filter(s,'rank',s.model.ranks,function(v) return v==0 and 'Rank: All' or ('Rank '..v) end,0.70,0.255,0.81,0.305)
        local avail; avail,s.availableLabel=button(s,'All gems',function()
            s.model.available=not s.model.available; redraw(s)
        end); place(s,avail,0.81,0.255,0.92,0.305)
        filter(s,'colour',s.model.colours,function(v) return v=='' and 'Colour: All' or v end,0.08,0.31,0.25,0.36)
        filter(s,'sort',s.model.sorts,function(v) return 'Sort: '..v end,0.25,0.31,0.42,0.36)
        local resetButton=button(s,'Reset',function() reset(s) end); place(s,resetButton,0.42,0.31,0.51,0.36)
        local direction,label=button(s,'Ascending',function() s.model.descending=not s.model.descending; redraw(s) end); place(s,direction,0.53,0.31,0.67,0.36)
        s.direction=label
        local pin,pinLabel; pin,pinLabel=button(s,'Pin compare',function()
            local r=chosen(s)
            if s.compareId then s.compareId=nil; set(pinLabel,'Pin compare')
            elseif r then s.compareId=r.id; set(pinLabel,'Clear pin') end
            Widgets.selected(pin,pinLabel,s.compareId~=nil,false)
            updateStatus(s)
        end); place(s,pin,0.67,0.31,0.79,0.36)
        local compare,compareLabel=button(s,'Compare',function()
            local r=chosen(s); local p=s.compareId and Plan.find(s.model.rows,s.compareId)
            detailMode(s,'comparison')
            if p and r then set(s.detail,Plan.compare(p,r)) else set(s.detail,'Select a mineral and Pin compare, then select another and Compare.') end
        end); place(s,compare,0.79,0.31,0.92,0.36)
        s.status=text(s,''); place(s,s.status,0.08,0.365,0.92,0.405)
        place(s,text(s,'MINERALS  |  H hardness · T toughness',Theme.ink,18),0.08,0.415,0.51,0.46)
        Widgets.panel(s,0.075,0.465,0.515,0.925,Theme.brass)
        Widgets.panel(s,0.08,0.47,0.51,0.92,Theme.parchment)
        local ok,header=pcall(Widgets.columns,s,{'Mineral','Family','Rank','H','T'},Theme.ink)
        s.columnSupport=ok
        if ok then
            place(s,header,0.088,0.47,0.502,0.51)
            Widgets.panel(s,0.084,0.51,0.506,0.514,Theme.brass)
        end
        s.list=create(s,'ScrollBox'); place(s,s.list,0.08,ok and 0.515 or 0.47,0.51,0.92)
        local detailButton,detailLabel=button(s,'Details',function() details(s) end); place(s,detailButton,0.53,0.41,0.62,0.46)
        local sourceButton,sourceLabel=button(s,'My licence',function() sources(s,false) end); place(s,sourceButton,0.62,0.41,0.75,0.46)
        local allButton,allLabel=button(s,'All sources',function() sources(s,true) end); place(s,allButton,0.75,0.41,0.88,0.46)
        s.detailButtons={details={detailButton,detailLabel},licence={sourceButton,sourceLabel},all={allButton,allLabel},comparison={compare,compareLabel}}
        s.swatch=create(s,'Border'); place(s,s.swatch,0.89,0.41,0.92,0.46)
        Widgets.panel(s,0.525,0.465,0.925,0.925,Theme.brass)
        Widgets.panel(s,0.53,0.47,0.92,0.92,Theme.detail)
        local scroll=create(s,'ScrollBox'); place(s,scroll,0.53,0.47,0.92,0.92)
        s.detail=Widgets.report(s,scroll)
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
