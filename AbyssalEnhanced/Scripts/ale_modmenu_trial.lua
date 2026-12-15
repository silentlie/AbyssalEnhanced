-- Optional ModMenu v1.4.0 compatibility trial. Do not load at normal startup.
local C=require('ale_core')
local P=require('ale_presentation')
local Model=require('ale_catalogue')
local W=require('ale_where')
local M={}
local lib,initialised,armed,model,blocked
local section='ALECatalogue'
local function log(s) print('[AbyssalEnhanced] ModMenu: '..tostring(s)..'\n') end
local function requireAPI()
    if lib then return lib end
    local ok,m=pcall(require,'ModMenu.ModMenu')
    assert(ok and type(m)=='table','Optional ModMenu v1.4.0 runtime missing or failed to load: '..tostring(m))
    for _,k in ipairs({'Init','Register','Get','Set','SetLabel','SetOptions','Open','Close','IsOpen'}) do
        assert(type(m[k])=='function','Unsupported ModMenu API: '..k)
    end
    lib=m; return m
end
function M.active()
    return lib~=nil and C.try(function() return lib.IsOpen() end)==true
end
function M.close()
    armed=false; model=nil
    if lib then
        local ok,e=pcall(lib.Close)
        if not ok then log('Close failed: '..tostring(e)); return false end
    end
    return true
end
local function safe(fn)
    return function(...)
        if not armed or not model or not M.active() then return end
        local ok,e=pcall(fn,...)
        if not ok then log('Callback failed: '..tostring(e)) end
    end
end
local function selected()
    if not model then return nil end
    for _,r in ipairs(model.rows) do if r.id==model.selected then return r end end
end
local function detail()
    lib.SetLabel(section,'details',Model.detail(model,selected()))
end
local function options(values,format)
    local a={}
    for _,v in ipairs(values) do a[#a+1]={label=format(v),value=tostring(v)} end
    return a
end
local function refresh()
    local rows=Model.filter(model)
    local opts={}
    for _,r in ipairs(rows) do opts[#opts+1]={label=P.row(r),value=r.id} end
    lib.SetOptions(section,'gem',opts,model.selected or false)
    lib.SetLabel(section,'status',#rows..' results | Licence snapshot '..model.licence)
    detail()
end
local function sources(all)
    local r=selected(); if not r then return end
    local rows=Model.sources(model,r,all)
    local lines={C.name(r)..' | '..#rows..' candidates','Stock and reputation unverified.'}
    for _,x in ipairs(rows) do lines[#lines+1]=W.compact(x) end
    if #rows==0 then lines[#lines+1]='No captured pool matches; not proof of absence.' end
    lib.SetLabel(section,'details',table.concat(lines,'\n\n'))
end
function M.open(rows,mods,licence,getSources,isBlocked)
    if M.active() then return M.close() end
    local ok,e=pcall(function()
        local m=requireAPI()
        blocked=isBlocked
        model=Model.new(rows,mods,licence,getSources)
        armed=true
        if not initialised then
            m.Init({title='Abyssal Enhanced | GUI library trial',instanceId='ALEModMenuTrial',
                key=Key.F11,keyHint='F11',dock='right',widthFrac=0.45,theme='dark',
                ignoreLook=true,debug=true,canOpen=function()
                    return armed==true and model~=nil and not (blocked and blocked()),'Open from the workshop using ale_modmenu'
                end})
            initialised=true
        end
        local list=Model.filter(model)
        local gems={}; for _,r in ipairs(list) do gems[#gems+1]={label=P.row(r),value=r.id} end
        m.Register({id=section,title='Gemstone catalogue',items={
            {type='label',id='status',label=#list..' results | Licence snapshot '..licence},
            {type='label',label='Read-only trial. Display colours are not commission classes.'},
            {type='textinput',id='query',label='Search',default='',placeholder='Gem name',debounceMs=250,
                onChange=safe(function(v) model.query=v or ''; refresh() end)},
            {type='dropdown',id='family',label='Family',options=options(model.families,function(v) return v=='' and 'All' or v end),default='',
                onChange=safe(function(v) model.family=v or ''; refresh() end)},
            {type='dropdown',id='rank',label='Rank',options=options(model.ranks,function(v) return v==0 and 'All' or tostring(v) end),default='0',
                onChange=safe(function(v) model.rank=tonumber(v) or 0; refresh() end)},
            {type='checkbox',id='available',label='My licence only',default=false,
                onChange=safe(function(v) model.available=v==true; refresh() end)},
            {type='dropdown',id='gem',label='Gemstone',searchable=true,allowEmpty=true,options=gems,default=model.selected,
                maxVisible=120,listMaxHeight=320,onChange=safe(function(v)
                    -- Never accept an ID outside the filtered catalogue.
                    for _,r in ipairs(Model.filter(model)) do if r.id==v then model.selected=v; detail(); return end end
                end)},
            {type='row',items={
                {type='button',id='detail',label='Details',onClick=safe(detail)},
                {type='button',id='my',label='My sources',onClick=safe(function() sources(false) end)},
                {type='button',id='all',label='All sources',onClick=safe(function() sources(true) end)}}},
            {type='label',id='details',label=Model.detail(model,selected())}
        }})
        -- Re-register can preserve old control values. Synchronise every input.
        m.Set(section,'query',''); m.Set(section,'family',''); m.Set(section,'rank','0'); m.Set(section,'available',false)
        m.SetOptions(section,'gem',gems,model.selected or false)
        m.Open()
    end)
    if not ok then M.close(); return false,e end
    log('Open requested; F11 toggles trial, F1/F8 return to established catalogue')
    return true
end
return M
