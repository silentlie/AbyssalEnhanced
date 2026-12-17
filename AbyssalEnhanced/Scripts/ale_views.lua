-- Mount functional read-only pages on the existing application shell.
local C=require('ale_core')
local P=require('ale_presentation')
local W=require('ale_where')
local Live=require('ale_live')
local Plan=require('ale_planning')
local R=require('ale_runtime')
local Shell=require('ale_shell')
local V=require('ale_widgets')
local Display=require('ale_display')
local Theme=require('ale_theme')
local Collection=require('ale_collection')
local M={}
local function title(s,t,x,y,r,b) return V.place(s,V.text(s,t,Theme.ink,20),x,y,r,b) end
local function input(s,hint,x,y,r,b)
    local w=V.create(s,'EditableTextBox'); w:SetText(FText('')); w:SetHintText(FText(hint))
    V.inputStyle(w); return V.place(s,w,x,y,r,b)
end
local function value(w)
    return (C.scalar(w:GetText()) or ''):match('^%s*(.-)%s*$')
end
local function button(s,label,fn,x,y,r,b)
    return V.place(s,V.button(s,label,fn),x,y,r,b)
end
local function area(s,x,y,r,b)
    V.panel(s,x-0.004,y-0.004,r+0.004,b+0.004,Theme.brass)
    V.panel(s,x,y,r,b,Theme.detail)
    local scroll=V.create(s,'ScrollBox'); V.place(s,scroll,x,y,r,b)
    return V.report(s,scroll)
end
local function master(s,page,x,y,r,b)
    V.panel(s,x-0.004,y-0.004,r+0.004,b+0.004,Theme.brass)
    V.panel(s,x,y,r,b,Theme.parchment)
    local list=V.create(s,'ScrollBox'); V.place(s,list,x,y,r,b)
    return list
end
local function summary(d)
    return #(d.rows or {})..' records  |  '..#(d.errors or {})..' diagnostics'
end
local function output(t,lines) V.set(t,type(lines)=='table' and table.concat(lines,'\n') or lines) end
local function diagnostics(d)
    local out={d.kind or 'Snapshot',#(d.rows or {})..' rows | '..#(d.errors or {})..' diagnostics'}
    if #(d.errors or {})>0 then out[#out+1]='Partial or unavailable data; see export for diagnostics.' end
    return out
end
local function safely(t,fn)
    return function()
        local ok,e=pcall(fn)
        if not ok then output(t,'Unavailable: '..tostring(e)) end
    end
end
local function export(t,prefix,d,ledger)
    local function show(message)
        if ledger then ledger:show(message) else output(t,message) end
    end
    if not d then show('Refresh first.'); return end
    local path=R.write(prefix,d); show('Exported: '..path)
end
local function requests(s)
    Shell.mount(s,'commissions')
    title(s,'Commission journal',0.08,0.20,0.51,0.25)
    title(s,'Manual candidate search',0.53,0.20,0.92,0.25)
    local status=V.place(s,V.text(s,'Read quest records to begin',Theme.muted,16),0.08,0.375,0.51,0.425)
    local left=area(s,0.08,0.65,0.51,0.90)
    local right=area(s,0.53,0.49,0.92,0.90)
    local ledger=Collection.new(s,'commissions',master(s,'commissions',0.08,0.43,0.51,0.60),left,status)
    title(s,'SELECTED REQUEST',0.08,0.605,0.51,0.645)
    local snap
    local function show(mode)
        if not snap then output(left,'Read quest records first.'); return end
        local rows={}
        local function add(r,label)
            local name=r.QuestName or r.typeLabel or r.kind or '?'
            local a={label..' | '..name}
            if r.kind=='authored quest' then a[#a+1]=r.QuestDescription_Short or ''
            else
                a[#a+1]=''; a[#a+1]='PROPERTIES'
                a[#a+1]='Deadline: '..P.number(r.DeadlineDay)
                a[#a+1]='Reward: '..P.number(r.RewardCurrencyAmount)
                if r.TextScenario and r.TextScenario~='' then a[#a+1]=''; a[#a+1]=r.TextScenario end
                a[#a+1]=''; a[#a+1]='CONDITIONS'
                if #(r.conditions or {})==0 then a[#a+1]='No captured conditions.' end
                for i,c in ipairs(r.conditions or {}) do a[#a+1]='Condition '..i..': '..Display.condition(c) end
            end
            rows[#rows+1]={label=label..' | '..name,body=table.concat(a,'\n')}
        end
        if mode~='offers' then for _,r in ipairs(snap.rows or {}) do add(r,'Journal '..r.index) end end
        if mode~='journal' then
            for i,r in ipairs(snap.offers or {}) do
                local state=r.bCompleted==true and 'Completed' or (r.bAccepted==true and 'Accepted' or (r.bAccepted==false and r.bCompleted==false and 'Not accepted' or 'Unknown'))
                add(r,'Offer '..i..' | '..state)
            end
        end
        ledger:replace(rows,snap.kind..' | '..#rows..' shown | '..#(snap.errors or {})..' diagnostics','No captured records in this view.')
    end
    button(s,'Read quest records',safely(left,function() snap=Live.requests(); show('all') end),0.08,0.26,0.31,0.31)
    button(s,'Export',safely(left,function() export(left,'runtime-requests',snap,ledger) end),0.32,0.26,0.51,0.31)
    button(s,'All records',safely(left,function() show('all') end),0.08,0.32,0.22,0.37)
    button(s,'Journal',safely(left,function() show('journal') end),0.23,0.32,0.37,0.37)
    button(s,'Offers',safely(left,function() show('offers') end),0.38,0.32,0.51,0.37)
    local q=input(s,'Name / ID',0.53,0.26,0.72,0.31)
    local family,resetFamily=V.choice(s,s.model.families,function(x) return x=='' and 'Any family' or x end,0.73,0.26,0.92,0.31)
    local lo=input(s,'Min rank',0.53,0.32,0.65,0.37)
    local hi=input(s,'Max rank',0.66,0.32,0.78,0.37)
    local colour,resetColour=V.choice(s,s.model.colours,function(x) return x=='' and 'Any colour' or x end,0.79,0.32,0.92,0.37)
    local licenceOnly=false; local gate,gateLabel
    gate,gateLabel=V.button(s,'All gems',function()
        licenceOnly=not licenceOnly
        V.set(gateLabel,licenceOnly and 'My licence' or 'All gems')
        V.selected(gate,gateLabel,licenceOnly,false)
    end); V.place(s,gate,0.53,0.38,0.65,0.43)
    button(s,'Find candidates',safely(right,function()
        local min,max=tonumber(value(lo)),tonumber(value(hi))
        assert(value(lo)=='' or (min and min>=0 and min%1==0),'Invalid minimum rank')
        assert(value(hi)=='' or (max and max>=0 and max%1==0),'Invalid maximum rank')
        assert(not min or not max or min<=max,'Minimum exceeds maximum')
        local a=Plan.commission(s.model.rows,value(q),family(),min,max,colour())
        if licenceOnly then
            local ids={}; for _,x in ipairs(W.find(s.model.getSources(),a,s.model.licence,false)) do ids[x.id]=true end
            local subset={}; for _,r in ipairs(a) do if ids[r.id] then subset[#subset+1]=r end end; a=subset
        end
        local lines={#a..' candidates','Manual constraints only; not verified commission matches. '..(licenceOnly and 'Licence pool evidence only.' or 'All gems.'),'','MATCHING MINERALS'}
        for _,r in ipairs(a) do lines[#lines+1]=P.row(r)..' | '..P.colour(r) end
        if #a==0 then lines[#lines+1]='No candidates. Try fewer constraints.' end
        output(right,lines)
    end),0.66,0.38,0.83,0.43)
    button(s,'Clear',safely(right,function()
        for _,field in ipairs({q,lo,hi}) do field:SetText(FText('')) end
        resetFamily(); resetColour()
        licenceOnly=false; V.set(gateLabel,'All gems'); V.selected(gate,gateLabel,false,false)
        output(right,'Filters cleared. Enter requirements and find candidates.')
    end),0.84,0.38,0.92,0.43)
    local guidance=V.place(s,V.text(s,'Approximate colours; native probe in Settings.',Theme.muted,16),0.53,0.435,0.92,0.49)
    V.tooltip(guidance,'Native probe: ale_native_colour RECORD CONDITION confirm (save first).')
    output(left,'Select a journal or offer record to inspect its conditions.')
    output(right,'Find candidates\n\nEnter known requirements. Weight, quality and facet conditions are not evaluated.')
end
local function inventory(s)
    Shell.mount(s,'inventory')
    title(s,'Inventory & merchant ledger',0.08,0.20,0.56,0.25)
    V.place(s,V.text(s,'Character items · supply definitions, not live stock',Theme.muted,16),0.57,0.205,0.92,0.25)
    local q=input(s,'Filter item / merchant asset name',0.08,0.26,0.44,0.31)
    local status=title(s,'Read a snapshot to begin',0.08,0.38,0.92,0.43)
    local t=area(s,0.44,0.49,0.92,0.90)
    title(s,'RECORDS',0.08,0.44,0.42,0.48)
    title(s,'ITEM / SUPPLY DETAILS',0.44,0.44,0.92,0.48)
    local ledger=Collection.new(s,'inventory',master(s,'inventory',0.08,0.49,0.42,0.90),t,status)
    local snap
    local function show()
        if not snap then output(t,'Read inventory or merchant definitions first.'); return end
        local rows={}
        local needle=value(q):lower()
        for _,r in ipairs(snap.rows or {}) do
            local name=Display.itemName(r,s.model.rows)
            local owner=r.OwnerMerchant and W.merchantLabel(r.OwnerMerchant) or ''
            local caption=r.OpenLicenseLevel~=nil and (owner..' / '..tostring(r.LineName or '?')) or name
            if (caption..' '..name..' '..tostring(r.asset or '')..' '..tostring(r.group or '')..' '..tostring(r.OwnerMerchant or '')):lower():find(needle,1,true) then
                local lines={caption,'','PROPERTIES'}
                if r.count~=nil then
                    lines[#lines+1]='Count: '..P.number(r.count)
                    lines[#lines+1]='Group: '..tostring(r.group or '?')
                    lines[#lines+1]='Recorded price: '..P.number(r.price)
                elseif r.OpenLicenseLevel~=nil then
                    lines[#lines+1]='Licence: '..P.number(r.OpenLicenseLevel)
                    lines[#lines+1]='Daily limit: '..P.number(r.MaxGoodsPerDay)
                    lines[#lines+1]='Call price: '..P.number(r.CallPrice)
                    lines[#lines+1]=''; lines[#lines+1]='SUPPLY ENTRIES'
                    for _,e in ipairs(r.entries or {}) do
                        lines[#lines+1]=W.oreLabel({oreAsset=e.Ore})..' | raw weight '..P.number(e.SpawnWeight)..' | reputation '..P.number(e.SumReputationLow)..' to '..P.number(e.SumReputationHigh)
                    end
                end
                if #(r.details or {})>0 then lines[#lines+1]=''; lines[#lines+1]='ITEM METADATA' end
                for _,d in ipairs(r.details or {}) do lines[#lines+1]=tostring(d.key)..': '..(d.value==nil and '?' or tostring(d.value)) end
                lines[#lines+1]=''; lines[#lines+1]=''; lines[#lines+1]='ASSET REFERENCE'; lines[#lines+1]=tostring(r.asset or '?')
                rows[#rows+1]={label=caption..(r.count~=nil and ('  x'..P.number(r.count)) or ('  L'..P.number(r.OpenLicenseLevel))),body=table.concat(lines,'\n')}
            end
        end
        local caption=snap.kind..' | '..#rows..' shown / '..summary(snap)
        ledger:replace(rows,caption,'No matching records. Clear the filter or read another snapshot.')
    end
    button(s,'Read inventory',safely(t,function() snap=Live.inventory(); show() end),0.45,0.26,0.60,0.31)
    button(s,'Merchant lines',safely(t,function()
        local report=s.model.getSources()
        snap={kind='Merchant supply definitions',rows=report.lines,errors=report.errors}; show()
    end),0.61,0.26,0.78,0.31)
    button(s,'Filter',safely(t,show),0.79,0.26,0.92,0.31)
    button(s,'Export snapshot',safely(t,function() export(t,'runtime-inventory-view',snap,ledger) end),0.08,0.32,0.27,0.37)
    button(s,'Player summary',safely(t,function()
        if not snap or not snap.player then output(t,'Read character inventory first.'); return end
        local a={'Player snapshot','','PROPERTIES'}
        local keys={}; for k in pairs(snap.player) do keys[#keys+1]=k end; table.sort(keys)
        for _,k in ipairs(keys) do a[#a+1]=k..': '..P.number(snap.player[k]) end
        ledger:show(table.concat(a,'\n'))
    end),0.28,0.32,0.46,0.37)
    button(s,'Clear filter',safely(t,function() q:SetText(FText('')); show() end),0.47,0.32,0.61,0.37)
    output(t,'Read on demand. World storage and live stock are not included.')
end
local function extraction(s)
    Shell.mount(s,'extraction')
    title(s,'Extraction workshop',0.08,0.20,0.53,0.25)
    V.place(s,V.text(s,'Compare raw mineral properties; not a safe-work formula',Theme.muted,16),0.55,0.205,0.92,0.25)
    local target=input(s,'Target mineral',0.08,0.26,0.38,0.31)
    local host=input(s,'Host mineral',0.39,0.26,0.69,0.31)
    title(s,'TARGET / HOST COMPARISON',0.08,0.39,0.53,0.44)
    title(s,'MINERAL & TOOL REFERENCE',0.55,0.39,0.92,0.44)
    local t=area(s,0.08,0.45,0.53,0.90)
    local reference=area(s,0.55,0.51,0.92,0.90)
    local function resolved(field)
        local q=value(field); local r=Plan.find(s.model.rows,q)
        if r then return r end
        local a={q=='' and 'Enter a mineral name.' or ('No unique match for '..q)}
        if q~='' then
            local matches=C.search(s.model.rows,q,{})
            for i=1,math.min(12,#matches) do a[#a+1]=C.name(matches[i]) end
            if #matches>12 then a[#a+1]='Refine search ('..#matches..' matches)' end
        end
        output(reference,a); return nil
    end
    button(s,'Compare',safely(t,function()
        local a,b=resolved(target),resolved(host)
        if not a or not b then output(t,'Choose two exact or uniquely matching mineral names. See reference for suggestions.'); return end
        output(t,Plan.compare(a,b)); output(reference,P.detail(a,s.model.mods))
    end),0.70,0.26,0.92,0.31)
    button(s,'Use selected gem',safely(t,function()
        local r=s.model.selected and Plan.find(s.model.rows,s.model.selected)
        if r then target:SetText(FText(Plan.reference(s.model.rows,r))) else output(t,'Select a catalogue gemstone first.') end
    end),0.08,0.32,0.26,0.37)
    button(s,'Use pinned gem',safely(t,function()
        local r=s.compareId and Plan.find(s.model.rows,s.compareId)
        if r then host:SetText(FText(Plan.reference(s.model.rows,r))) else output(t,'Pin a catalogue gemstone first.') end
    end),0.27,0.32,0.44,0.37)
    button(s,'Swap',safely(t,function()
        local a,b=value(target),value(host); target:SetText(FText(b)); host:SetText(FText(a))
    end),0.45,0.32,0.53,0.37)
    button(s,'Read tool definitions',safely(reference,function()
        local d=Live.tools(); local a=diagnostics(d)
        for _,r in ipairs(d.rows) do a[#a+1]=''; a[#a+1]=Display.name(r.asset); a[#a+1]='Repair cost: '..P.number(r.RepairCurrencyCost)..' | repair time: '..P.number(r.MaxRepairTime)..' | repair '..tostring(r.CanRepair)..' | upgrade '..tostring(r.CanUpgrade) end
        output(reference,a)
    end),0.55,0.32,0.92,0.37)
    button(s,'Target details',safely(reference,function()
        local r=resolved(target); if r then output(reference,P.detail(r,s.model.mods)) end
    end),0.55,0.45,0.73,0.50)
    button(s,'Host details',safely(reference,function()
        local r=resolved(host); if r then output(reference,P.detail(r,s.model.mods)) end
    end),0.74,0.45,0.92,0.50)
    output(t,'Compare raw physical/acid factors, heat stages and hazards. No unverified tool-efficiency or safe-temperature formula.')
    output(reference,'Enter mineral names, or use the current catalogue selection and pin.')
end
local function faceting(s)
    Shell.mount(s,'faceting')
    title(s,'Faceting & jewellery',0.08,0.20,0.53,0.25)
    V.place(s,V.text(s,'Method library · recorded scores · mineral modifiers',Theme.muted,16),0.55,0.205,0.92,0.25)
    local q=input(s,'Mineral name / ID',0.08,0.26,0.42,0.31)
    local status=title(s,'Read facet data to begin',0.08,0.38,0.92,0.43)
    local t=area(s,0.44,0.49,0.92,0.90)
    title(s,'FACET METHODS',0.08,0.44,0.42,0.48)
    title(s,'TECHNIQUE DETAILS',0.44,0.44,0.92,0.48)
    local ledger=Collection.new(s,'faceting',master(s,'faceting',0.08,0.49,0.42,0.90),t,status)
    local snap,owned
    local function methods(onlyOwned)
        if not snap then output(t,'Read facet data first.'); return end
        local rows={}
        for _,r in ipairs(snap.rows) do
            local o=owned[r.asset]; local d=o and o.details or {}
            if not onlyOwned or o then
                local name=Display.name(r.asset)
                local a={name,'','PROPERTIES','Angle tolerance: '..P.number(r.AngleTolerance),'Distance tolerance: '..P.number(r.DistanceTolerance)}
                if o then
                    a[#a+1]='Owned '..P.number(o.count)
                    a[#a+1]='Faces: '..P.number(d.FaceNum)
                    a[#a+1]='Shape enum: '..P.number(d.FacetShape)
                    a[#a+1]='Price addend: '..P.number(d.SellPriceAddendFactor)
                else a[#a+1]='Not found in captured inventory (not proof of locked method)' end
                a[#a+1]=''; a[#a+1]='ASSET REFERENCE'; a[#a+1]=tostring(r.asset)
                rows[#rows+1]={label=name..(o and '  |  Owned' or ''),body=table.concat(a,'\n')}
            end
        end
        ledger:replace(rows,snap.kind..' | '..#rows..' shown / '..summary(snap),'No captured owned methods.')
    end
    button(s,'Read facet data',safely(t,function()
        snap=Live.facets(); local inv=Live.inventory(); owned=Display.facets(inv); methods(false)
    end),0.43,0.26,0.65,0.31)
    button(s,'Mineral modifiers',safely(t,function()
        local r=Plan.find(s.model.rows,value(q)); assert(r,'Enter a unique mineral name')
        ledger:show(P.detail(r,s.model.mods))
    end),0.66,0.26,0.92,0.31)
    button(s,'Export facet data',safely(t,function() export(t,'runtime-facets',snap,ledger) end),0.08,0.32,0.28,0.37)
    button(s,'All methods',safely(t,function() methods(false) end),0.29,0.32,0.45,0.37)
    button(s,'Owned methods',safely(t,function() methods(true) end),0.46,0.32,0.63,0.37)
    button(s,'Score history',safely(t,function()
        if not snap then output(t,'Read facet data first.'); return end
        local a={'Recorded scores',tostring(#(snap.scores or {}))..' captured records'}
        for _,r in ipairs(snap.scores or {}) do
            local name=tostring(r.MineralIndex or '?')
            for _,m in ipairs(s.model.rows) do if m.MaterialIndex==r.MineralIndex then name=C.name(m); break end end
            a[#a+1]=''; a[#a+1]=Display.name(r.FacetTechnique)..' | '..name; a[#a+1]='Score: '..P.number(r.FinalScore)
        end
        ledger:show(table.concat(a,'\n'))
    end),0.64,0.32,0.82,0.37)
    output(t,'Read facet definitions and recorded scores. No predicted yield, price or unlock claim.')
end
local function batch(s)
    Shell.mount(s,'automation')
    title(s,'Acquisition plans',0.08,0.20,0.53,0.25)
    V.place(s,V.text(s,'Read-only planning · no purchases or game actions',Theme.muted,16),0.55,0.205,0.92,0.25)
    local q=input(s,'Comma-separated mineral names',0.08,0.26,0.65,0.31)
    local status=title(s,'Build a plan to begin',0.08,0.38,0.92,0.43)
    local t=area(s,0.38,0.49,0.92,0.90)
    title(s,'REQUESTED MINERALS',0.08,0.44,0.36,0.48)
    title(s,'ACQUISITION CANDIDATES',0.38,0.44,0.92,0.48)
    local ledger=Collection.new(s,'automation',master(s,'automation',0.08,0.49,0.36,0.90),t,status)
    local snap
    button(s,'Build plan',safely(t,function()
        local queries={}
        for part in value(q):gmatch('[^,]+') do
            local name=part:match('^%s*(.-)%s*$')
            if name~='' then queries[#queries+1]=name end
            assert(#queries<=40,'Maximum 40 names per batch')
        end
        assert(#queries>0,'Enter mineral names')
        snap=Plan.batch(s.model.getSources(),s.model.rows,queries,s.model.licence)
        local rows={}
        for _,r in ipairs(snap.items) do
            local name=r.name or r.query
            local a={name,r.error or (#r.candidates..' candidates'),'Candidates only; stock/reputation unverified.'}
            for _,x in ipairs(r.candidates or {}) do a[#a+1]=''; a[#a+1]=W.compact(x); a[#a+1]='Pool: '..tostring(x.pool or '?') end
            rows[#rows+1]={label=name..' | '..(r.error and 'Unresolved' or #r.candidates),body=table.concat(a,'\n')}
        end
        ledger:replace(rows,'Licence '..snap.licence..' | '..#snap.items..' minerals','No minerals in plan.')
    end),0.66,0.26,0.92,0.31)
    button(s,'Export plan',safely(t,function() export(t,'acquisition-plan',snap,ledger) end),0.08,0.32,0.29,0.37)
    button(s,'Add selected gem',safely(t,function()
        local r=s.model.selected and Plan.find(s.model.rows,s.model.selected)
        if not r then output(t,'Select a gemstone in Catalogue first.'); return end
        local current,ref=value(q),Plan.reference(s.model.rows,r); q:SetText(FText(current=='' and ref or (current..', '..ref)))
    end),0.30,0.32,0.49,0.37)
    output(t,'Batch source lookup and export only. Select a mineral to inspect its routes.')
end
function M.build(s)
    requests(s); inventory(s); extraction(s); faceting(s); batch(s)
    Shell.mount(s,nil)
end
return M
