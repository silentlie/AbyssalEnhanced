-- Appended only to the staged main.lua by the homelab harness.
-- No CI hook in the shipped mod. No commands from network or arbitrary Lua execution.
local ciOut=os.getenv('ALE_NATIVE_CI_OUT')
if ciOut and ciOut~='' then
    local function note(message)
        local f=assert(io.open(ciOut..'/stages.txt','a'))
        f:write(message,'\n'); f:close()
        print('[ALE_NATIVE_CI] '..message..'\n')
    end
    local function state(value)
        local f=assert(io.open(ciOut..'/state.json','wb'))
        f:write(C.json(value)); f:close()
    end
    note('LUA_STARTED')
    local helper=require('UEHelpers')
    local statics=StaticFindObject('/Script/Engine.Default__GameplayStatics')
    local lastPC,licence,level,lastCommand=nil,nil,nil,''
    local specimen=require('ale_ci_specimen')
    local frame,previous
    local gate=specimen.new(function(value) frame=value end)
    local tick=0
    local function pollCI()
        tick=tick+1
        local pc=helper.GetPlayerController()
        if not C.valid(pc) then return end
        if not C.valid(statics) then statics=StaticFindObject('/Script/Engine.Default__GameplayStatics') end
        if not C.valid(statics) then return end
        local current=C.scalar(statics:GetCurrentLevelName(pc,true))
        if current~=level then
            level=current; licence=nil; lastPC=nil
            note('LEVEL '..tostring(level))
        end
        if not lastPC then
            statics:SetEnableWorldRendering(pc,false)
            assert(statics:GetEnableWorldRendering(pc)==false,'World rendering did not disable')
            lastPC=true
            note('WORLD_RENDER_DISABLED')
        end
        if not licence and type(level)=='string' and level:find('Map_Game',1,true) and tick%4==0 then
            local p=T.player()
            licence=p.licenseLevel
            if type(licence)=='number' then note('WORKSHOP_READY '..licence) end
        end
        local cmd=io.open(ciOut..'/command.txt','r')
        if cmd then
            local line=cmd:read('*l'); cmd:close()
            if line and line~=lastCommand then
                local sequence,verb=line:match('^(%d+) (%a+)$')
                if sequence and verb=='snapshot' then
                    assert(type(licence)=='number','Snapshot requires workshop')
                    local live=require('ale_live')
                    local datasets={catalogue=R.catalogue,sources=T.sources,player=T.player,
                        inventory=live.inventory,requests=live.requests,facets=live.facets,tools=live.tools}
                    local report={schema=1,licence=licence,level=level,sets={}}
                    local extracted={}
                    for _,name in ipairs({'catalogue','sources','player','inventory','requests','facets','tools'}) do
                        local ok,value=pcall(datasets[name])
                        if ok and type(value)=='table' then
                            extracted[name]=value
                            local entry={ok=true}
                            for _,key in ipairs({'minerals','modifiers','rows','merchants','lines','ores','offers','scores','errors'}) do
                                if type(value[key])=='table' then entry[key]=#value[key] end
                            end
                            if name=='catalogue' then
                                local d=value.diagnostics
                                entry.gems=d.gems;entry.visible=d.visible
                                entry.rowErrors=#d.rowErrors;entry.modifierErrors=#d.modifierErrors
                                entry.missingRequiredFields=#d.missingRequiredFields
                            elseif name=='player' then entry.licence=value.licenseLevel;entry.questRecords=value.questRecords end
                            report.sets[name]=entry
                            -- Full structured snapshots remain in the run-local directory, never artifacted.
                            local file=assert(io.open(ciOut..'/local-'..name..'.json','wb'))
                            file:write(C.json(value));file:close()
                        else report.sets[name]={ok=false,error=tostring(value)} end
                    end
                    -- Counterfactual licence filters use real source definitions,
                    -- not modified player state; they do not certify higher-level saves.
                    if extracted.catalogue and extracted.sources then
                        local model=require('ale_catalogue')
                        local gems=C.search(extracted.catalogue.minerals,'',{gems=true})
                        local scenarios=C.array()
                        local previous={}
                        for l=1,3 do
                            local m=model.new(extracted.catalogue.minerals,{},l,function() return extracted.sources end)
                            m.available=true
                            local filtered=model.filter(m)
                            local eligible=W.find(extracted.sources,gems,l,false)
                            local ids={}
                            for _,route in ipairs(eligible) do ids[route.id]=true end
                            local count=0;for _ in pairs(ids) do count=count+1 end
                            local monotonic=true;for id in pairs(previous) do if not ids[id] then monotonic=false end end
                            local agreement=#filtered==count
                            for _,row in ipairs(filtered) do if not ids[row.id] then agreement=false end end
                            scenarios[#scenarios+1]={licence=l,availableGems=#filtered,sourceRoutes=#eligible,
                                modelAgreement=agreement,monotonic=monotonic}
                            previous=ids
                        end
                        report.licenceScenarios=scenarios
                    end
                    local file=assert(io.open(ciOut..'/runtime-summary.json','wb'))
                    file:write(C.json(report));file:close()
                    lastCommand=line;note('COMMAND_OK '..line)
                elseif sequence and verb=='uiaudit' then
                    assert(type(licence)=='number','Native UI audit requires workshop')
                    -- One invocation per explicit CI command, never at startup or on a timer.
                    -- Use the actual production console handler and copy its new JSON result.
                    lastCommand=line
                    local ok,e=pcall(function()
                        assert(type(commands.ale_ui_audit)=='function','Production ale_ui_audit command unavailable')
                        local path=commands.ale_ui_audit({},nil)
                        assert(type(path)=='string' and path:match('runtime%-ui%-audit%-%d+%-%d+%-%d+%.json$'),
                            'Production audit did not return a newly written report path')
                        local source=assert(io.open(path,'rb'))
                        local report=assert(source:read('*a')); source:close()
                        assert(#report>0,'Production audit report is empty')
                        local tmp=ciOut..'/ui-native-audit.json.tmp'
                        local dest=ciOut..'/ui-native-audit.json'
                        local file=assert(io.open(tmp,'wb'))
                        local wrote,err=file:write(report)
                        local closed,closeErr=file:close()
                        assert(wrote and closed,err or closeErr or 'Cannot copy native audit')
                        assert(os.rename(tmp,dest))
                        -- Remove only this run's newly created mod-output file after evidence is copied.
                        local removed,removeErr=os.remove(path)
                        if not removed then note('AUDIT_OUTPUT_RETAINED '..tostring(removeErr)) end
                    end)
                    if ok then note('COMMAND_OK '..line)
                    else
                        local file=assert(io.open(ciOut..'/ui-native-audit-error.json','wb'))
                        file:write(C.json({error=tostring(e)})); file:close()
                        note('COMMAND_ERROR '..line..' '..tostring(e))
                    end
                elseif sequence and (verb=='previewscan' or verb=='previewopen' or verb=='previewclose') then
                    assert(type(licence)=='number','Item preview probe requires workshop')
                    lastCommand=line
                    local name=verb=='previewscan' and 'ui-preview-baseline.json' or
                        (verb=='previewopen' and 'ui-preview-probe.json' or 'ui-preview-close.json')
                    if tonumber(sequence)>=710 then name='ui-preview-'..sequence..'.json' end
                    local ok,report=pcall(function()
                        local trace=require('ale_ci_preview_trace')
                        if verb=='previewscan' then return trace.scan()
                        elseif verb=='previewopen' then return trace.open(pc)
                        else return {closed=trace.close()} end
                    end)
                    if not ok then report={error=tostring(report)} end
                    local file=assert(io.open(ciOut..'/'..name,'wb'))
                    file:write(C.json(report));file:close()
                    note((ok and 'COMMAND_OK ' or 'COMMAND_ERROR ')..line)
                elseif sequence and verb=='previewrender' then
                    assert(type(licence)=='number','Production preview render probe requires workshop')
                    lastCommand=line
                    local name='ui-preview-'..sequence..'.json'
                    local ok,report=pcall(function()
                        local P=require('ale_preview').default()
                        P.reset()
                        local d=R.discover()
                        local cat=R.catalogue()
                        local minerals=(cat and cat.minerals) or {}
                        -- Genuine discovery connection: honest counters, nothing invented.
                        local conn=P.connect(d,minerals)
                        -- Record discovery's honest counters, then reset so the slots
                        -- connect claimed never crowd out the dedicated render slot
                        -- below (no eviction, no invented state).
                        local discovery={matched=conn.matched,claimed=conn.claimed,skipped=conn.skipped,dropped=conn.dropped,reasons=conn.reasons}
                        P.reset()
                        -- Gemstone rendering through the production pipeline: a dedicated,
                        -- mod-owned camera and render target; the shared target is never bound.
                        local gem=(minerals[1] and (minerals[1].MineralName or minerals[1].name or minerals[1].id)) or 'ProbeGem'
                        assert(P.claim('ci-render','ci://preview-render',{gem=gem})==true,'render slot claim failed')
                        local cmd=P.render3d('ci-render')
                        assert(cmd.command=='draw3d','render slot produced no draw3d command')
                        assert(cmd.camera and cmd.camera.owner=='mod','preview camera is not mod-owned')
                        assert(cmd.renderTarget and cmd.renderTarget.owner=='mod','preview render target is not mod-owned')
                        local cameraBefore=P.camera('ci-render')
                        local targetBefore=P.renderTarget('ci-render')
                        -- Selection change: the specimen swaps; dedicated resources persist.
                        local other='ProbeGemOther'
                        for _,row in ipairs(minerals) do
                            local n=row.MineralName or row.name or row.id
                            if type(n)=='string' and n~=gem then other=n; break end
                        end
                        assert(P.claim('ci-render','ci://preview-selection',{gem=other})==true,'selection-change claim failed')
                        local changed=P.render3d('ci-render')
                        assert(changed.specimen and changed.specimen.gem==other,'selection change not reflected')
                        local cameraRetained=(P.camera('ci-render')==cameraBefore)
                        local targetRetained=(P.renderTarget('ci-render')==targetBefore)
                        assert(cameraRetained,'selection change replaced the dedicated camera')
                        assert(targetRetained,'selection change replaced the render target')
                        -- Cleanup: every slot removed; renders degrade to explicit placeholders.
                        P.reset()
                        local status=P.status()
                        assert(status.slots==0,'cleanup left preview slots behind')
                        local after=P.render3d('ci-render')
                        assert(after.command=='placeholder' and after.reason=='missing_slot','cleanup placeholder missing')
                        return {schema=1,
                            discovery=discovery,
                            rendering={slot='ci-render',command=cmd.command,camera=cmd.camera,renderTarget=cmd.renderTarget,specimen=cmd.specimen},
                            selectionChange={slot='ci-render',specimen=changed.specimen,cameraRetained=cameraRetained,targetRetained=targetRetained},
                            cleanup={slots=status.slots,placeholder=after.reason}}
                    end)
                    if not ok then report={error=tostring(report)} end
                    local file=assert(io.open(ciOut..'/'..name,'wb'))
                    file:write(C.json(report));file:close()
                    note((ok and 'COMMAND_OK ' or 'COMMAND_ERROR ')..line)
                elseif sequence and verb=='resourceprobe' then
                    assert(type(licence)=='number','Resource probe requires workshop')
                    local ok,report=pcall(function() return require('ale_ci_resource_probe').run(pc) end)
                    if not ok then report={previewAttached=false,errors=C.array({tostring(report)})} end
                    local file=assert(io.open(ciOut..'/resource-report.json','wb'))
                    file:write(C.json(report));file:close()
                    lastCommand=line;note('COMMAND_OK '..line)
                elseif sequence and verb=='resourceclose' then
                    local module=package.loaded['ale_ci_resource_probe']
                    if module then module.close() end
                    lastCommand=line;note('COMMAND_OK '..line)
                elseif sequence and (verb=='survey' or verb=='fontpage' or verb=='assetpage') then
                    assert(type(licence)=='number','Survey requires workshop')
                    local name=verb=='survey' and 'ui-resource-survey.json' or
                        (verb=='fontpage' and 'ui-font-specimens.json' or string.format('ui-gallery-%02d.json',tonumber(sequence)-500))
                    local ok,result=pcall(function()
                        local survey=require('ale_ci_resource_survey')
                        if verb=='survey' then return survey.scan() end
                        if verb=='fontpage' then return survey.fonts(pc) end
                        return survey.page(pc,tonumber(sequence)-500)
                    end)
                    if not ok then result={error=tostring(result)} end
                    local file=assert(io.open(ciOut..'/'..name,'wb'))
                    file:write(C.json(result));file:close()
                    lastCommand=line;note('COMMAND_OK '..line)
                elseif sequence and verb=='surveyclose' then
                    local module=package.loaded['ale_ci_resource_survey']
                    if module then module.close() end
                    lastCommand=line;note('COMMAND_OK '..line)
                elseif sequence and (verb=='renderon' or verb=='renderoff') then
                    assert(type(licence)=='number','Render control requires workshop')
                    local enabled=verb=='renderon'
                    statics:SetEnableWorldRendering(pc,enabled)
                    assert(statics:GetEnableWorldRendering(pc)==enabled,'Render state mismatch')
                    lastCommand=line; note('COMMAND_OK '..line)
                elseif sequence and (verb=='rescompact' or verb=='resbase') then
                    assert(type(licence)=='number','Resolution probe requires workshop')
                    local lib=StaticFindObject('/Script/Engine.Default__KismetSystemLibrary')
                    assert(C.valid(lib),'KismetSystemLibrary unavailable')
                    local resolution=verb=='rescompact' and '960x540w' or '1280x800w'
                    lib:ExecuteConsoleCommand(pc,'r.SetRes '..resolution,pc)
                    lastCommand=line; note('COMMAND_OK '..line)
                elseif sequence and (verb=='pause' or verb=='resume') then
                    assert(type(licence)=='number','Pause control requires workshop')
                    local paused=verb=='pause'
                    assert(statics:SetGamePaused(pc,paused),'SetGamePaused failed')
                    assert(statics:IsGamePaused(pc)==paused,'Pause state mismatch')
                    lastCommand=line; note('COMMAND_OK '..line)
                end
            end
        end
        local ui=interactive and interactive.ciSnapshot and interactive.ciSnapshot() or {active=false}
        local selected=ui.active and ui.page=='catalogue' and ui.selected or ''
        if selected~=previous then
            previous=selected
            -- No trusted discovery provider on this fixture. Never infer from a search.
            gate:select(selected,nil)
        end
        ui.specimen={id=selected,visible=frame~=nil,reason='discovery-unverified'}
        if selected=='Amethyst' or selected=='Citrine' then
            if ui.query==selected and not specimen[selected] then
                local ok,result=pcall(specimen.calibrate,selected)
                specimen[selected]=ok and result or {error=tostring(result)}
                local file=assert(io.open(ciOut..'/ui-specimen-'..selected..'.json','wb'))
                file:write(C.json(specimen[selected]));file:close()
            end
            ui.specimen.binding=specimen[selected]
        end
        state({tick=tick,level=level or '',licence=licence or -1,
            worldRendering=statics:GetEnableWorldRendering(pc),paused=statics:IsGamePaused(pc),
            overlay=UI.visible(),ui=ui,command=lastCommand})
    end
    assert(type(LoopInGameThreadWithDelay)=='function','Missing game-thread timer')
    LoopInGameThreadWithDelay(500,function()
        local ok,e=pcall(pollCI)
        if not ok then
            note('ERROR '..tostring(e))
            -- The controller can be temporarily invalid during a map transition.
        end
    end)
end
