-- Opt-in native UMG experiment. All objects and input changes belong to this window.
-- UE4SS RegisterHook does not hook delegates; sample pressed/released state on game thread.
local C=require('ale_core')
local W=require('ale_where')
local Model=require('ale_catalogue')
local M={}
local session=nil
local function log(s) print('[AbyssalEnhanced] Interactive: '..tostring(s)..'\n') end
local function find(name)
    local o=StaticFindObject('/Script/UMG.'..name)
    assert(C.valid(o),'Missing UMG '..name); return o
end
local function create(s,name)
    local o=StaticConstructObject(find(name),s.tree)
    assert(C.valid(o),'Cannot construct '..name); return o
end
local function text(s,value)
    local w=create(s,'TextBlock')
    w:SetText(FText(value))
    w:SetColorAndOpacity({SpecifiedColor={R=0.92,G=0.93,B=0.96,A=1},ColorUseRule=0})
    pcall(function() local f=w.Font; f.Size=18; w:SetFont(f) end)
    pcall(function() w:SetAutoWrapText(true) end)
    return w
end
local function place(s,w,x,y,r,b)
    local slot=s.canvas:AddChildToCanvas(w)
    assert(C.valid(slot),'No canvas slot')
    slot:SetAnchors({Minimum={X=x,Y=y},Maximum={X=r,Y=b}})
    slot:SetOffsets({Left=4,Top=4,Right=4,Bottom=4})
    return w
end
local function button(s,label,action,group)
    local w=create(s,'Button')
    local t=text(s,label); w:SetContent(t)
    pcall(function() w:SetBackgroundColor({R=0.12,G=0.16,B=0.22,A=1}) end)
    local item={widget=w,label=t,action=action,pressed=false}
    local list=group or s.controls; list[#list+1]=item
    return w,t
end
local function set(w,v) w:SetText(FText(v)) end
local function chosen(s)
    for _,r in ipairs(s.filtered or {}) do if r.id==s.model.selected then return r end end
end
local function details(s)
    local r=chosen(s)
    set(s.detail,Model.detail(s.model,r))
    if r and r.Color and type(r.Color.R)=='number' and type(r.Color.G)=='number' and type(r.Color.B)=='number' then
        s.swatch:SetBrushColor({R=r.Color.R,G=r.Color.G,B=r.Color.B,A=1})
    else s.swatch:SetBrushColor({R=0.2,G=0.2,B=0.2,A=1}) end
end
local function redraw(s)
    s.filtered=Model.filter(s.model)
    s.list:ClearChildren(); s.rowControls={}
    for _,r in ipairs(s.filtered) do
        local row=r
        local w,t=button(s,C.line(row),function()
            s.model.selected=row.id; details(s)
            for _,item in ipairs(s.rowControls) do
                set(item.label,(item.id==row.id and '> ' or '')..item.caption)
            end
        end,s.rowControls)
        local item=s.rowControls[#s.rowControls]; item.id=row.id; item.caption=C.line(row)
        set(t,(row.id==s.model.selected and '> ' or '')..item.caption)
        s.list:AddChild(w)
    end
    set(s.familyLabel,'Family: '..(s.model.family=='' and 'All' or s.model.family))
    set(s.rankLabel,'Rank: '..(s.model.rank==0 and 'All' or tostring(s.model.rank)))
    set(s.availableLabel,s.model.available and 'Licence matches only' or 'All gemstones')
    set(s.status,tostring(#s.filtered)..' results | Licence '..s.model.licence..' | Read-only')
    details(s)
end
local function sources(s,all)
    local r=chosen(s); if not r then return end
    local found=Model.sources(s.model,r,all)
    local lines={C.name(r)..' | '..#found..' candidates','Pool evidence only; stock/reputation unknown.',''}
    for _,x in ipairs(found) do lines[#lines+1]=W.compact(x); lines[#lines+1]='' end
    if #found==0 then lines[#lines+1]='No matches in captured pools; not proof of absence.' end
    set(s.detail,table.concat(lines,'\n'))
end
function M.active() return session~=nil end
function M.close()
    local s=session; session=nil
    if not s then return true end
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
    local function scan(items)
        for _,item in ipairs(items) do
            assert(C.valid(item.widget),'Invalid button')
            local pressed=item.widget:IsPressed()
            local released=item.pressed and not pressed
            item.pressed=pressed
            if released and item.widget:IsHovered() then item.action(); return true end
        end
    end
    if scan(s.controls) then return end
    scan(s.rowControls)
end
function M.open(rows,mods,licence,getSources)
    if session then return true end
    local s={controls={},rowControls={},model=Model.new(rows,mods,licence,getSources)}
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
        local bg=create(s,'Border')
        bg:SetBrushColor({R=0.025,G=0.035,B=0.05,A=0.98})
        place(s,bg,0.06,0.06,0.94,0.94)
        place(s,text(s,'ABYSSAL ENHANCED | Gemstone catalogue'),0.08,0.08,0.76,0.13)
        local close=button(s,'Close [F1/F8]',M.close); place(s,close,0.78,0.08,0.92,0.13)
        s.input=create(s,'EditableTextBox'); s.input:SetText(FText(''))
        s.input:SetHintText(FText('Search gemstone name'))
        place(s,s.input,0.08,0.14,0.41,0.20)
        local apply=button(s,'Search',function()
            local q=C.scalar(s.input:GetText()); assert(type(q)=='string','Text conversion failed')
            s.model.query=q; redraw(s)
        end); place(s,apply,0.41,0.14,0.51,0.20)
        local fam; fam,s.familyLabel=button(s,'Family: All',function()
            s.model.family=Model.cycle(s.model.families,s.model.family); redraw(s)
        end); place(s,fam,0.51,0.14,0.68,0.20)
        local rank; rank,s.rankLabel=button(s,'Rank: All',function()
            s.model.rank=Model.cycle(s.model.ranks,s.model.rank); redraw(s)
        end); place(s,rank,0.68,0.14,0.77,0.20)
        local avail; avail,s.availableLabel=button(s,'All gemstones',function()
            s.model.available=not s.model.available; redraw(s)
        end); place(s,avail,0.77,0.14,0.92,0.20)
        s.status=text(s,''); place(s,s.status,0.08,0.21,0.92,0.25)
        s.list=create(s,'ScrollBox'); place(s,s.list,0.08,0.27,0.51,0.90)
        local detailButton=button(s,'Details',function() details(s) end); place(s,detailButton,0.53,0.27,0.62,0.33)
        local sourceButton=button(s,'My licence',function() sources(s,false) end); place(s,sourceButton,0.62,0.27,0.75,0.33)
        local allButton=button(s,'All sources',function() sources(s,true) end); place(s,allButton,0.75,0.27,0.88,0.33)
        s.swatch=create(s,'Border'); place(s,s.swatch,0.89,0.27,0.92,0.33)
        local scroll=create(s,'ScrollBox'); place(s,scroll,0.53,0.34,0.92,0.90)
        s.detail=text(s,''); scroll:AddChild(s.detail)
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
    log('Catalogue opened successfully')
    return true
end
return M
