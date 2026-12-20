local C=require('ale_core')
local R=require('ale_runtime')
local UI=require('ale_ui')
local T=require('ale_sources')
local W=require('ale_where')
local version='1.0.0-beta.4'
local modmenuTrial=nil
local interactive=nil
local sourceData=nil; local sourceResults={}; local sourceLicence=nil
local data=nil; local results={}; local mods={}; local page=1; local perPage=7
local selected=1; local listPage=1
local mode='list'; local query=''; local detail=nil
local function log(s) print('[AbyssalEnhanced] '..tostring(s)..'\n') end
local function emit(s,out)
    log(s); if out then pcall(function() out:Log(tostring(s)) end) end
end
local function guard(fn,out)
    local ok,err=pcall(fn); if not ok then emit('ERROR: '..tostring(err),out) end
end
local function refresh()
    data=R.catalogue(); mods={}; for _,m in ipairs(data.modifiers) do mods[m.id]=m end
end
local function ensure() if not data then refresh() end end
local function render()
    local lines={'ABYSSAL ENHANCED '..version..' | F8 close','F2 catalogue | F3 sources | F4/F5 select','F6/F7 page | Ctrl+F3 all | Ctrl+F4 details',''}
    if mode=='sources' then
        local count=#sourceResults; local max=math.max(1,math.ceil(count/3)); page=math.max(1,math.min(page,max))
        lines[#lines+1]=string.format('%s | Licence %s | %d matches | %d/%d',query,tostring(sourceLicence or '?'),count,page,max)
        lines[#lines+1]='Candidates only; stock/reputation unverified.'
        for i=(page-1)*3+1,math.min(page*3,count) do lines[#lines+1]=W.compact(sourceResults[i]) end
        if count==0 then lines[#lines+1]='No matching supply lines in captured pools. Not proof of absence.' end
    elseif mode=='detail' and detail then
        local fields={}; for line in C.detail(detail,mods):gmatch('[^\n]+') do fields[#fields+1]=line end
        local max=math.max(1,math.ceil(#fields/6)); page=math.max(1,math.min(page,max))
        lines[#lines+1]=string.format('Details | %d/%d',page,max)
        for i=(page-1)*6+1,math.min(page*6,#fields) do lines[#lines+1]=fields[i] end
    else
        local max=math.max(1,math.ceil(#results/perPage)); page=math.max(1,math.min(page,max))
        lines[#lines+1]=string.format('%d results | page %d/%d | %s',#results,page,max,query=='' and 'All visible gems' or query)
        for i=(page-1)*perPage+1,math.min(page*perPage,#results) do lines[#lines+1]=(i==selected and '> ' or '  ')..C.line(results[i]) end
        if #results==0 then lines[#lines+1]='No matching records (or incomplete runtime data).' end
    end
    return table.concat(lines,'\n')
end
local function show(out)
    local s=render(); emit(s,out)
    if UI.visible() then UI.update(s) end
end
local function search(q,opts)
    ensure(); query=q or ''; results=C.search(data.minerals,query,opts or {gems=true}); page=1; selected=1; listPage=1; mode='list'; detail=nil
end
local function defaultSearch() search('',{gems=true}) end
local function status(out)
    if not data then emit('Ready. Use ale_export or ale_find to load data. UI test: ale_ui.',out); return end
    local d=data.diagnostics
    emit(string.format('Mineral rows %d | visible %d | gems %d | modifier rows %d | missing fields %d | row errors %d | modifier errors %d',#data.minerals,d.visible,d.gems,#data.modifiers,#d.missingRequiredFields,#d.rowErrors,#d.modifierErrors),out)
end
local help=[[
ale_help                 Show commands
ale_status               Show current read status
ale_export               Refresh tables, write JSON snapshot
ale_discover             Dump loaded game object/class metadata (may hitch)
ale_ui_audit              Inventory loaded UI assets and widget metadata (read-only; may hitch)
ale_preview              Private preview pipeline: status; 'connect' links discovery state
ale_trusted              Validate discovery report provenance and budgets
ale_sources              Export loaded merchant supply lines and ore references
ale_player               Read workshop licence and quest array diagnostics
ale_where <gem>          Find pool candidates within your current licence
ale_where_all <gem>      Include locked supply lines and direct merchant candidates
ale_sources_refresh      Refresh cached source definitions
ale_find [name]          Search visible minerals and gems
ale_gems [name]          Search visible gemstones only
ale_family <family>      Exact material family, e.g. Crystal or NobleCrystal
ale_info <name or id>    Mineral details, heat stages and modifiers
ale_next / ale_prev      Page results
F2                       Return to gemstone catalogue
F3 / Ctrl+F3             Find sources for selected gemstone / all licences
F4 / F5                  Previous / next gemstone (catalogue)
Ctrl+F4                  Details for selected gemstone
ale_ui                   Open keyboard overlay
F1                       Open/close experimental mouse catalogue in workshop
ale_modmenu              Optional ModMenu settings (F11, separate install)
ale_requests / ale_inventory / ale_facets / ale_tools   Export read-only snapshots
ale_native_colour <record> <condition> confirm         Experimental native colour probe
ale_close                Remove overlay
ale_ui_off               Remove and disable overlay
F8                       Open or close overlay
F6 / F7                  Previous / next page while overlay is visible
Ctrl+F9                  Export runtime data
]]
local commands={}
commands.ale_help=function(_,o) emit(help,o) end
commands.ale_status=function(_,o) status(o) end
commands.ale_export=function(_,o) refresh(); local p=R.write('runtime-minerals',data); status(o); emit('Export: '..p,o) end
commands.ale_discover=function(_,o) local d=R.discover(); local p=R.write('discovery',d); emit(string.format('Discovery v2: %d visited, %d instances, %d assets, %d classes, %d structs | %s',d.visited,#d.instances,#d.assets,#d.classes,#d.structs,p),o) end
commands.ale_preview=function(a,o) local P=require('ale_preview').default(); if a and a[1]=='connect' then local d=R.discover(); local cat=R.catalogue(); local conn=P.connect(d,cat and cat.minerals); emit(string.format('Preview connect: matched %d | claimed %d | skipped %d | dropped %d',conn.matched,#conn.claimed,conn.skipped,conn.dropped),o); for _,r in ipairs(conn.reasons) do emit('  skip: '..tostring(r.slot)..' '..tostring(r.reason),o) end end; local s=P.status(); emit(string.format('Preview pipeline: %d slots | ready %d | locked %d | empty %d | unmatched %d | unavailable %d | dropped %d | host %s',s.slots,s.ready,s.locked,s.empty,s.unmatched,s.unavailable,s.dropped,s.hostAttached and 'attached' or 'not attached'),o); emit('Snapshot: '..R.write('preview-pipeline',s),o) end
commands.ale_trusted=function(_,o) local d=R.discover(); local v=require('ale_trusted').read(d); local p=R.write('trusted-discovery',v); emit(string.format('Trusted discovery: %s | accepted %d | rejected %d | truncated %d | %s',v.verdict,#v.items,#v.rejected,v.counts.truncated,p),o); if not v.ok then emit('Reasons: '..table.concat(v.reasons,'; '),o) end end
commands.ale_sources=function(_,o)
    local d=T.sources(); sourceData=d; local p=R.write('runtime-sources',d)
    emit(string.format('Sources: %d merchants | %d lines | %d ore references | %d diagnostics | %s',#d.merchants,#d.lines,#d.ores,#d.errors,p),o)
end
commands.ale_player=function(_,o)
    local d=T.player(); local p=R.write('runtime-player',d)
    emit('Player: licence='..tostring(d.licenseLevel or 'unavailable')..' | quest records='..tostring(d.questRecords or 'unavailable')..' | '..p,o)
end
local function where(a,o,all)
    local q=table.concat(a,' '); assert(q~='','Usage: ale_where Amethyst')
    ensure()
    local rows=C.search(data.minerals,q,{})
    for _,r in ipairs(rows) do
        if r.id:lower()==q:lower() or C.name(r):lower()==q:lower() then rows={r}; break end
    end
    if #rows==0 then emit('No visible mineral matches '..q,o); return end
    local player=T.player(); local level=player.licenseLevel
    if not all and type(level)~='number' then emit('Licence unavailable. Load workshop or use ale_where_all.',o); return end
    if not sourceData then sourceData=T.sources() end
    sourceResults=W.find(sourceData,rows,level,all)
    if mode=='list' then listPage=page end
    sourceLicence=level; query=q; mode='sources'; page=1; detail=nil
    show(o)
    if not UI.visible() then emit('Use ale_ui to display results, F6/F7 to page.',o) end
end
commands.ale_where=function(a,o) where(a,o,false) end
commands.ale_where_all=function(a,o) where(a,o,true) end
commands.ale_sources_refresh=function(_,o)
    sourceData=T.sources()
    emit('Source definitions refreshed: '..#sourceData.ores..' ores. Run ale_where again.',o)
end
commands.ale_find=function(a,o) search(table.concat(a,' '),{}); show(o) end
commands.ale_gems=function(a,o) search(table.concat(a,' '),{gems=true}); show(o) end
commands.ale_family=function(a,o) assert(#a>0,'Usage: ale_family Crystal'); search('',{family=table.concat(a,' ')}); query='Family: '..table.concat(a,' '); show(o) end
commands.ale_info=function(a,o)
    ensure(); local q=table.concat(a,' '):lower(); assert(q~='','Usage: ale_info Amethyst')
    local exact=nil; for _,r in ipairs(data.minerals) do if r.id:lower()==q or C.name(r):lower()==q then exact=r; break end end
    if exact then detail=exact; mode='detail'; show(o); return end
    search(q,{}); if #results==1 then detail=results[1]; mode='detail' end; show(o)
end
local function changePage(delta,o)
    page=page+delta
    if mode=='list' then
        page=math.max(1,math.min(page,math.max(1,math.ceil(#results/perPage))))
        selected=math.min(#results,(page-1)*perPage+1)
        listPage=page
    end
    show(o)
end
commands.ale_next=function(_,o) changePage(1,o) end
commands.ale_prev=function(_,o) changePage(-1,o) end
commands.ale_ui=function(_,o) if modmenuTrial then modmenuTrial.close() end; if interactive then interactive.close() end; ensure(); if mode=='list' and #results==0 and query=='' then defaultSearch() end; UI.enabled=true; UI.open(render()); emit('Experimental overlay enabled. F8 toggles it.',o) end
commands.ale_close=function(_,o) if modmenuTrial then modmenuTrial.close() end; if interactive then interactive.close() end; UI.close(); emit('Overlay closed',o) end
commands.ale_ui_off=function(_,o) if modmenuTrial then modmenuTrial.close() end; if interactive then interactive.close() end; UI.close(); UI.enabled=false; emit('Overlay disabled for this session',o) end
commands.ale_modmenu=function(_,o)
    if modmenuTrial and modmenuTrial.active() then modmenuTrial.close(); return end
    local player=T.player()
    assert(type(player.licenseLevel)=='number','Load the workshop before testing ModMenu')
    if interactive then interactive.close() end
    UI.close()
    modmenuTrial=require('ale_modmenu_trial')
    local ok,err=modmenuTrial.open(function() return UI.visible() or (interactive and interactive.active()) end)
    if not ok then emit('ModMenu settings unavailable: '..tostring(err)..'; F1/F8 still available.',o) end
end
commands.ale_requests=function(_,o) local d=require('ale_live').requests(); emit('Requests: '..R.write('runtime-requests',d),o) end
commands.ale_inventory=function(_,o) local d=require('ale_live').inventory(); emit('Inventory: '..R.write('runtime-inventory',d),o) end
commands.ale_facets=function(_,o) local d=require('ale_live').facets(); emit('Facets: '..R.write('runtime-facets',d),o) end
commands.ale_tools=function(_,o) local d=require('ale_live').tools(); emit('Tools: '..R.write('runtime-tools',d),o) end
commands.ale_ui_audit=function(_,o)
    local d=require('ale_ui_audit').scan()
    local path=R.write('runtime-ui-audit',d)
    emit('Native UI audit: '..#d.widgets..' widget blueprints | '..#d.candidates..' related assets | '..d.visited..' visited objects | '..path..' (metadata only; no widgets instantiated)',o)
    return path
end
commands.ale_native_colour=function(a,o)
    assert(a[3]=='confirm','Experimental native struct call: ale_native_colour <record> <condition> confirm. Save first. Not full request matching.')
    local d=require('ale_live').nativeColour(tonumber(a[1]),tonumber(a[2]))
    emit('Native colour probe: '..R.write('runtime-native-colour',d)..' | '..#d.rows..' results | '..#d.errors..' diagnostics',o)
end
for name,fn in pairs(commands) do
    RegisterConsoleCommandHandler(name,function(_,params,out) guard(function() fn(params or {},out) end,out); return true end)
end
local function onThread(fn) ExecuteInGameThread(function() guard(fn) end) end
local function key(k,fn,modsKey)
    local cb=function() onThread(fn) end
    if modsKey then RegisterKeyBind(k,modsKey,cb) else RegisterKeyBind(k,cb) end
end
-- No game access on initialisation. No background scans or gameplay hooks.
key(Key.F8,function()
    if modmenuTrial then modmenuTrial.close() end
    if interactive and interactive.active() then interactive.close(); return end
    if UI.visible() then UI.close(); return end
    ensure(); if mode=='list' and #results==0 and query=='' then defaultSearch() end
    UI.enabled=true; UI.open(render())
end)
-- Opt-in mouse UI; keep the validated keyboard overlay independent.
key(Key.F1,function()
    if modmenuTrial then modmenuTrial.close() end
    if interactive and interactive.active() then interactive.close(); return end
    local player=T.player()
    assert(type(player.licenseLevel)=='number','Open mouse catalogue only in the workshop, with all game menus closed')
    ensure()
    interactive=require('ale_interactive')
    UI.close()
    local ok,err=interactive.open(data.minerals,mods,player.licenseLevel,function()
        if not sourceData then sourceData=T.sources() end
        return sourceData
    end)
    if not ok then
        log('Interactive UI unavailable: '..tostring(err)..'; F8 keyboard fallback remains available.')
    end
end)
local function catalogue()
    if not UI.visible() then return end
    defaultSearch()
    show()
end
local function selectDelta(delta)
    if not UI.visible() or mode~='list' or #results==0 then return end
    selected=math.max(1,math.min(#results,selected+delta))
    page=math.floor((selected-1)/perPage)+1; listPage=page
    show()
end
local function selectedSources(all)
    if not UI.visible() or mode~='list' or not results[selected] then return end
    where({results[selected].id},nil,all)
end
key(Key.F2,catalogue)
key(Key.F3,function() selectedSources(false) end)
key(Key.F3,function() selectedSources(true) end,{ModifierKey.CONTROL})
key(Key.F4,function() selectDelta(-1) end)
key(Key.F5,function() selectDelta(1) end)
key(Key.F4,function()
    if UI.visible() and mode=='list' and results[selected] then
        detail=results[selected]; mode='detail'; page=1; show()
    end
end,{ModifierKey.CONTROL})
key(Key.F6,function() if UI.visible() then commands.ale_prev({}) end end)
key(Key.F7,function() if UI.visible() then commands.ale_next({}) end end)
key(Key.F9,function() commands.ale_export({}) end,{ModifierKey.CONTROL})
if type(RegisterLoadMapPreHook)=='function' then RegisterLoadMapPreHook(function() guard(function() if modmenuTrial then modmenuTrial.close() end; if interactive then interactive.close() end; UI.close(); data=nil; sourceData=nil; sourceResults={}; sourceLicence=nil; results={}; mods={}; query=''; detail=nil; mode='list'; page=1; selected=1; listPage=1; require('ale_preview').default().reset() end) end) end
log('v'..version..' loaded; read-only. Open game console (F10), type ale_help. No automation enabled.')
