-- Appended only to the staged main.lua by the homelab harness.
-- No CI hook in the shipped mod. No commands from network or arbitrary Lua execution.
local ciOut=os.getenv('ALE_NATIVE_CI_OUT')
if ciOut and ciOut~='' then
    -- Phase 1C isolation config: independent switches, defaults preserve the
    -- shipped behaviour exactly (toggle suppression, pooling on, full profile,
    -- pause acceptance steps run). The harness maps workflow inputs to these.
    local ciWorld=os.getenv('ALE_CI_WORLD') or 'toggle'
    local ciPooling=os.getenv('ALE_CI_POOLING') or 'enabled'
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
    -- Phase 1C: apply the pooling switch before any verb runs, so a disabled
    -- pool never adopts a rig it was told not to adopt.
    local okPool,poolErr=pcall(function()
        local P=require('ale_preview').default()
        local H=P.host and P.host()
        assert(H and H.setPoolingEnabled,'preview host pooling switch unavailable')
        H.setPoolingEnabled(ciPooling~='disabled')
    end)
    note((okPool and ('POOLING '..ciPooling) or ('POOLING_CONFIG_UNAPPLIED '..tostring(poolErr))))
    local frame,previous
    -- Private preview shot state (previewshots verb): the temporary mod-owned
    -- UMG panel displaying the slot's dedicated native render target, and the
    -- target itself, so phase B proves the dedicated target survives selection.
    local shotsRoot,shotsTarget=nil,nil
    -- Re-capture hook set while the shots panel is open: SpawnActor registration
    -- can settle a frame late, and a same-tick capture misses the display
    -- geometry (run 50595246055: RT held the world without the specimen).
    local recapture=nil
    -- RT filename re-exported on every re-capture tick so the artifact reflects
    -- the settled capture, not the same-tick one.
    local shotRtName=nil
    local function buildShotPanel(pc,target,label,mid)
        local V=require('ale_widgets')
        local Theme=require('ale_theme')
        local lib=V.find('Default__WidgetBlueprintLibrary')
        local root=lib:Create(pc,V.find('UserWidget'),pc)
        assert(C.valid(root),'Temporary preview root unavailable')
        local s={root=root,tree=StaticConstructObject(V.find('WidgetTree'),root)}
        assert(C.valid(s.tree),'Preview tree unavailable')
        root.WidgetTree=s.tree
        s.canvas=V.create(s,'CanvasPanel'); s.tree.RootWidget=s.canvas
        V.panel(s,0.05,0.05,0.95,0.95,Theme.panel)
        V.place(s,V.text(s,'Private 3D preview | dedicated native capture | CI evidence',Theme.accent,22),0.07,0.07,0.93,0.13)
        local img=V.create(s,'Image')
        -- Bind the slot's DEDICATED render target (never the game's shared
        -- RT_ShowItem) to the image. This engine renders a raw render target
        -- straight on a brush as flat black, so the slot's transient dynamic
        -- material (which samples the target) is preferred; the production
        -- SetBrushFromTexture path (two-argument arity first: the one-argument
        -- call fails UFunction setup on this surface) and the explicit Slate
        -- brush resource remain as fallbacks. No other display path is used.
        local display=nil
        local probe={}
        if mid and C.valid(mid) then
            local ok,e=pcall(function() img:SetBrushFromMaterial(mid) end)
            probe.material=ok and 'ok' or tostring(e):sub(1,80)
            if ok then display='SetBrushFromMaterial(mid)' end
        else
            probe.material='no material'
        end
        if not display then
            local ok,e=pcall(function() img:SetBrushFromTexture(target,false) end)
            probe.texture2=ok and 'ok' or tostring(e):sub(1,80)
            if ok then display='SetBrushFromTexture(target,false)' end
        end
        if not display then
            local ok,e=pcall(function() img:SetBrushFromTexture(target) end)
            probe.texture=ok and 'ok' or tostring(e):sub(1,80)
            if ok then display='SetBrushFromTexture' end
        end
        if not display then
            local ok,e=pcall(function()
                local brush=img.Brush
                brush.ResourceObject=target
                brush.DrawAs=3 -- ESlateBrushDrawType.Image
                img:SetBrush(brush)
            end)
            probe.brush=ok and 'ok' or tostring(e):sub(1,80)
            if ok then display='brush.ResourceObject' end
        end
        assert(display,'dedicated render target could not bind to a UMG image')
        -- Read back what Slate actually received: if the brush resource is the
        -- render target yet the screen region stays flat, the engine cannot
        -- draw an RT brush and the gap travels as evidence, not as a guess.
        probe.brushReadback=(function()
            local ok,v=pcall(function()
                local r=img.Brush and img.Brush.ResourceObject
                return (C.valid(r) and r:GetFullName()) or 'nil'
            end)
            return ok and tostring(v) or ('error:'..tostring(v))
        end)()
        V.place(s,img,0.32,0.19,0.68,0.62)
        V.place(s,V.text(s,label,Theme.text,16),0.07,0.66,0.93,0.73)
        root:SetVisibility(3)
        root:AddToViewport(1200)
        assert(root:IsInViewport(),'Preview root not in viewport')
        return root,display,probe
    end
    -- Diagnostic display panel state (verbs 770/780) and cube A/B actor handles
    -- (verb 790: phase A spawns, phase B hides after the harness settle window).
    local diagRoot=nil
    local cubeHandles=nil
    -- Probe recorder for diagnostic verbs: every surface records its own reason
    -- (value, 'error:<native message>' or 'nil'), so an inert or missing surface
    -- stays visible in the artifact instead of silently dropping a field.
    local function diagProbe(tbl,key,fn)
        local ok,v,e=pcall(fn)
        if not ok then tbl[key]='error:'..tostring(e):gsub('%s+',' '):sub(1,200)
        elseif v~=nil then tbl[key]=v
        else tbl[key]='nil' end
    end
    local function teardownDiag()
        if diagRoot then
            pcall(function() diagRoot:RemoveFromParent() end)
            diagRoot=nil
        end
    end
    -- Diagnostic slot guard: claim returns true even when the native resources
    -- degrade, so every verb that needs a host slot verifies it and records the
    -- pipeline reason instead of indexing nil (run 50949984322: a host-side
    -- release left the pipeline slot 'ready', the re-claim skipped recreation
    -- and H.slots[id] was nil).
    local function diagSlot(P,H,id)
        local slot=H.slots and H.slots[id]
        if slot then return slot,nil end
        local st=P.render(id)
        return nil,'host slot missing after claim: state='..tostring(st.state)..
            ', detail='..tostring(st.detail or st.reason or 'none')
    end
    -- Diagnostic display panel: binds a render target or material to a fresh
    -- UMG image through the production brush path. Never asserts — every probe
    -- reason travels with the report — and tears the previous diagnostic panel
    -- down first so only one is in the viewport at a time.
    local function buildDiagPanel(resource,label,viaMaterial)
        teardownDiag()
        local V=require('ale_widgets')
        local Theme=require('ale_theme')
        local lib=V.find('Default__WidgetBlueprintLibrary')
        local pc2=helper.GetPlayerController()
        local root=lib:Create(pc2,V.find('UserWidget'),pc2)
        if not C.valid(root) then return nil,'widget root unavailable' end
        local s={root=root,tree=StaticConstructObject(V.find('WidgetTree'),root)}
        if not C.valid(s.tree) then return nil,'preview tree unavailable' end
        root.WidgetTree=s.tree
        s.canvas=V.create(s,'CanvasPanel'); s.tree.RootWidget=s.canvas
        V.panel(s,0.05,0.05,0.95,0.95,Theme.panel)
        local img=V.create(s,'Image')
        local probe={}
        local ok,e
        if viaMaterial then
            ok,e=pcall(function() return img:SetBrushFromMaterial(resource) end)
            probe.brush=ok and 'SetBrushFromMaterial:ok' or ('SetBrushFromMaterial:'..tostring(e):gsub('%s+',' '):sub(1,80))
        else
            ok,e=pcall(function()
                local brush=img.Brush
                brush.ResourceObject=resource
                brush.DrawAs=3 -- ESlateBrushDrawType.Image
                img:SetBrush(brush)
            end)
            probe.brush=ok and 'ok' or tostring(e):sub(1,80)
        end
        -- Read back what Slate actually received; the Material field raises on
        -- this build's SlateBrush (audit run 50937070450), so record the raise
        -- reason instead of losing it.
        probe.readback=(function()
            local function rd(field)
                local okr,v=pcall(function()
                    local r=img.Brush and img.Brush[field]
                    return (C.valid(r) and r:GetFullName()) or 'nil'
                end)
                return okr and tostring(v) or ('error:'..tostring(v):gsub('%s+',' '):sub(1,80))
            end
            return {resourceObject=rd('ResourceObject'),material=rd('Material')}
        end)()
        V.place(s,img,0.32,0.19,0.68,0.62)
        V.place(s,V.text(s,label,Theme.text,16),0.07,0.66,0.93,0.73)
        root:SetVisibility(3)
        root:AddToViewport(1200)
        local inv=C.try(function() return root:IsInViewport() end)
        probe.inViewport=(inv~=nil) and tostring(inv) or 'error'
        diagRoot=root
        return {root=root,img=img,probe=probe},nil
    end
    local gate=specimen.new(function(value) frame=value end)
    -- Pixel evidence of what a capture actually saw: export the slot's render
    -- target to disk. This engine's ExportRenderTarget UFunction takes four
    -- parameters; try the plausible call shapes once and record which worked.
    -- A capability gap degrades to a recorded reason, never fatal.
    local function exportRenderTarget(obj,name)
        local lib=StaticFindObject('/Script/Engine.Default__KismetRenderingLibrary')
        if not C.valid(lib) then return 'library unavailable' end
        local ctx=nil
        local helpers=UEHelpers
        if type(helpers)=='table' and type(helpers.GetWorld)=='function' then
            ctx=C.try(helpers.GetWorld)
        end
        local path=ciOut..'/'..name..'.png'
        -- ExportRenderTarget(UObject* WorldContext, UTextureRenderTarget2D*,
        -- FString FilePath, FString FileName): directory and file are separate.
        local shapes={
            function() return lib:ExportRenderTarget(ctx,obj,ciOut,name..'.png') end,
            function() return lib:ExportRenderTarget(obj,ciOut,name..'.png',ctx) end,
            function() return lib:ExportRenderTarget(nil,obj,ciOut,name..'.png') end
        }
        local errs={}
        for i,shape in ipairs(shapes) do
            local ok,err=pcall(shape)
            if ok then return 'ok:'..tostring(i) end
            errs[#errs+1]=tostring(err):gsub('%s+',' '):sub(1,120)
        end
        return 'error:'..table.concat(errs,' | ')
    end
    -- Phase 1C evidence: world-render/pause state plus capture identity at
    -- every phase boundary, so a blank preview is attributable to suppression,
    -- staleness or pooling from the artifacts alone.
    local function envEvidence(slotId)
        local ev={}
        local pc0=helper.GetPlayerController()
        if C.valid(pc0) and C.valid(statics) then
            ev.worldRendering=C.try(function() return statics:GetEnableWorldRendering(pc0) end)
            ev.paused=C.try(function() return statics:IsGamePaused(pc0) end)
        end
        local ok,P=pcall(function() return require('ale_preview').default() end)
        if ok and P and P.host then
            local H=P.host()
            if H then
                ev.poolingEnabled=(H.stats() or {}).poolingEnabled
                local slot=slotId and H.slots and H.slots[slotId]
                if slot then
                    ev.captureActorName=C.try(function() return slot.captureActor and slot.captureActor:GetFullName() end)
                    ev.captureCompName=C.try(function() return slot.capture and slot.capture:GetFullName() end)
                    ev.captureValid=C.try(function() return slot.capture and (C.valid(slot.capture) and 'valid' or 'invalid') or 'nil' end)
                    local rt=slot.renderTarget
                    ev.rtWidth=C.try(function() return rt and rt:Blueprint_GetSizeX() end)
                    ev.rtHeight=C.try(function() return rt and rt:Blueprint_GetSizeY() end)
                end
            end
        end
        return ev
    end
    local tick=0
    -- Transient mod-owned preview actors in the world (capture/display/light
    -- classes, outer on the persistent level or under /Engine/Transient).
    -- Phase A records the count before any preview resource exists; the
    -- settled rescan (verb 733) must return the world to it, proving release
    -- destroyed every spawned actor instead of trusting the call.
    local transientBaseline=nil
    local settledState=nil
    -- Destruction detection. AActor::Destroy is latent and the GC-time
    -- EInternalObjectFlags::PendingKill only appears once garbage collection
    -- processes the object; immediately after a destroy the object carries the
    -- EObjectFlags destruction bits instead (RF_BeginDestroyed 0x8000 /
    -- RF_FinishDestroyed 0x10000). Check every destruction signal so a
    -- deferred-but-real destroy is excluded from the leak count, and tally which
    -- signals the lingering actors actually carry as evidence.
    local DESTROY_SIGNALS={
        {mode='flags',value=0x8000,label='beginDestroyed'},    -- RF_BeginDestroyed
        {mode='flags',value=0x10000,label='finishDestroyed'},  -- RF_FinishDestroyed
        {mode='internal',value=0x20000000,label='pendingKill'},-- EInternalObjectFlags::PendingKill
    }
    local function destroySignal(o)
        for _,s in ipairs(DESTROY_SIGNALS) do
            local ok,v
            if s.mode=='flags' then
                ok,v=pcall(function() return o:HasAnyFlags(s.value) end)
            else
                ok,v=pcall(function() return o:HasAnyInternalFlags(s.value) end)
            end
            if ok and v==true then return s.label end
        end
        return nil
    end
    local transientFlagTally=nil
    local function transientModActors()
        local n=0
        local pending=0
        local tally={}
        local each=ForEachUObject
        if type(each)~='function' then return -1,0 end
        each(function(o)
            local nm=C.try(function() return o:GetFullName() end)
            -- Runtime-spawned actors outer on the persistent level; widget-tree
            -- objects sit under /Engine/Transient. Both are scanned; class match
            -- keeps the count to preview actor kinds only.
            if not nm or not (nm:find(':PersistentLevel.',1,true) or nm:find('/Engine/Transient',1,true)) then return end
            local cls=C.try(function() local c=o:GetClass(); return c and c:GetFullName() end)
            if cls and (cls:find('SceneCapture2D',1,true) or cls:find('StaticMeshActor',1,true)
                or cls:find('PointLight',1,true)) then
                local sig=destroySignal(o)
                if sig then
                    pending=pending+1
                    tally[sig]=(tally[sig] or 0)+1
                else
                    n=n+1
                    tally.alive=(tally.alive or 0)+1
                end
            end
        end)
        transientFlagTally=tally
        return n,pending
    end
    local function pollCI()
        tick=tick+1
        if shotsRoot and recapture and tick%4==0 then
            pcall(recapture)
            if shotRtName and shotsTarget then
                pcall(function() return exportRenderTarget(shotsTarget,shotRtName) end)
            end
        end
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
            if ciWorld=='always' then
                -- Experiment B/C: world rendering stays on from startup through
                -- termination; never suppress, even for observer init.
                note('WORLD_RENDER_ALWAYS_ON')
            else
                statics:SetEnableWorldRendering(pc,false)
                assert(statics:GetEnableWorldRendering(pc)==false,'World rendering did not disable')
                note('WORLD_RENDER_DISABLED')
            end
            lastPC=true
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
                elseif sequence and verb=='unlockaudit' then
                    assert(type(licence)=='number','Unlock audit requires workshop')
                    lastCommand=line
                    -- Validate the catalogue's licence-gated 'available' set with
                    -- the production auditor against GENUINE game state: the real
                    -- supply report and the real player licence. Read-only; the
                    -- honest fabricated/missing counters travel in the report.
                    local name='ui-unlock-audit.json'
                    local ok,report=pcall(function()
                        local cat=R.catalogue()
                        local rows=(cat and cat.minerals) or {}
                        local sources=T.sources()
                        local player=T.player()
                        local Audit=require('ale_unlock_audit')
                        local result=Audit.audit(rows,licence,sources)
                        assert(type(result)=='table' and type(result.ok)=='boolean','Unlock audit returned an invalid result')
                        assert(result.counts,'Unlock audit returned no counters')
                        return {schema=1,licence=licence,playerLicence=player.licenseLevel,rows=#rows,audit=result}
                    end)
                    if not ok then report={error=tostring(report)} end
                    local file=assert(io.open(ciOut..'/'..name,'wb'))
                    file:write(C.json(report));file:close()
                    note((ok and 'COMMAND_OK ' or 'COMMAND_ERROR ')..line)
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
                elseif sequence and verb=='midcheck' then
                    -- Phase 1C harness probe: read-only metadata scan reporting whether
                    -- the game inventory bound its transient item-show MID. The fixed
                    -- keypress wait can miss a slow UI under full world rendering, so the
                    -- calibration gate would otherwise measure input timing instead of
                    -- the experiment. Identical probe in every run.
                    assert(type(licence)=='number','Inventory MID probe requires workshop')
                    lastCommand=line
                    local ok,report=pcall(function()
                        local trace=require('ale_ci_preview_trace')
                        local rep,_=trace.scan()
                        local mid=false;local visible=0;local transient=false
                        for _,c in ipairs(rep.consumers or {}) do
                            local nm=tostring(c.name or '')
                            if nm:find('/Engine/Transient',1,true) and nm:find('WBP_CharacterPage',1,true) then transient=true end
                            if c.visible==true then visible=visible+1 end
                            if c.visible==true and tostring(c.brushResource or ''):match('^MaterialInstanceDynamic ') then mid=true end
                        end
                        return {midPresent=mid,transientPage=transient,visibleConsumers=visible,consumers=#(rep.consumers or {}),tick=tick}
                    end)
                    if not ok then report={error=tostring(report)} end
                    local file=assert(io.open(ciOut..'/ui-preview-'..sequence..'.json','wb'))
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
                            cleanup={slots=status.slots,placeholder=after.reason},
                            evidence=envEvidence('ci-render')}
                    end)
                    if not ok then report={error=tostring(report)} end
                    local file=assert(io.open(ciOut..'/'..name,'wb'))
                    file:write(C.json(report));file:close()
                    note((ok and 'COMMAND_OK ' or 'COMMAND_ERROR ')..line)
                elseif sequence and verb=='previewshots' then
                    assert(type(licence)=='number','Private preview shots require workshop')
                    lastCommand=line
                    -- Actual private 3D rendering, proven by screenshot comparison:
                    -- phase A renders specimen A through the slot's dedicated native
                    -- capture and displays the dedicated target on a mod-owned panel;
                    -- phase B re-renders specimen B through the SAME dedicated target
                    -- (selection change); cleanup removes every resource. The harness
                    -- compares the two captures: they must differ (specimen-specific)
                    -- and be non-blank. Never binds the game's shared RT_ShowItem.
                    -- Capability diagnostic: the pipeline degrades a failed slot to a
                    -- generic reason, so probe the host chain directly and carry the
                    -- exact degradation reason in the report.
                    local function capabilityDiagnostic(pc)
                        local rep={}
                        local function probe(name,fn)
                            local ok,v,e=pcall(fn)
                            if not ok then rep[name]='error:'..tostring(v)
                            elseif v~=nil then rep[name]='ok:'..tostring(v)
                            else rep[name]='nil:'..tostring(e) end
                        end
                        probe('renderLibrary',function()
                            local o=StaticFindObject('/Script/Engine.Default__KismetRenderingLibrary')
                            return C.valid(o) and 'valid' or nil end)
                        probe('ueHelpersGlobal',function() return type(UEHelpers) end)
                        -- The preview host resolves the world through the require'd
                        -- UEHelpers module (the global UEHelpers is nil in this
                        -- engine), so probe that same path; a bare UEHelpers.GetWorld()
                        -- only errors and hides the real capability.
                        local function probeWorld()
                            local helpers=UEHelpers
                            if type(helpers)~='table' and type(require)=='function' then
                                local ok,h=pcall(require,'UEHelpers')
                                if ok and type(h)=='table' then helpers=h end
                            end
                            if type(helpers)=='table' and type(helpers.GetWorld)=='function' then
                                local ok,w=pcall(helpers.GetWorld)
                                if ok and C.valid(w) then return w end
                            end
                            return nil
                        end
                        probe('ueHelpersGetWorld',function()
                            local w=probeWorld()
                            return C.valid(w) and 'valid' or nil end)
                        probe('pcGetWorld',function()
                            local w=pc:GetWorld()
                            return C.valid(w) and 'valid' or nil end)
                        probe('worldSpawnActor',function()
                            local w=probeWorld()
                            if not C.valid(w) then return 'noWorld' end
                            return 'SpawnActorType='..type(w.SpawnActor) end)
                        probe('hostCreatePreview',function()
                            local Host=require('ale_preview_host')
                            local H=Host.new()
                            local v,e=H.create_preview('ci-diag')
                            if v~=nil then pcall(function() H.release('ci-diag') end); return 'created' end
                            return nil,(e or 'unknown') end)
                        -- Exercise the FULL host chain (create -> render3d) on a
                        -- throwaway host and carry the exact degradation reason,
                        -- display state and binding read-back, so a phase-A assert
                        -- failure is never generic. Uses a real catalogue mineral so
                        -- the specimen material resolves and the display path runs.
                        probe('hostRender3d',function()
                            local Host=require('ale_preview_host')
                            local H=Host.new()
                            local v,e=H.create_preview('ci-diag2')
                            if v==nil then return nil,('create:'..tostring(e)) end
                            local cat=R.catalogue()
                            local minerals=(cat and cat.minerals) or {}
                            local diagGem=(minerals[1] and (minerals[1].MineralName or minerals[1].name or minerals[1].id)) or 'Cidiag'
                            local rcmd={slot='ci-diag2',
                                camera={position={x=0,y=0,z=4},target={x=0,y=0,z=0}},
                                specimen={gem=diagGem,color={R=1,G=0,B=0}}}
                            local rv,re=H.render3d(rcmd)
                            local out={}
                            out.specimen=tostring(diagGem)
                            out.render=(rv~=nil) and 'ok' or ('fail:'..tostring(re))
                            out.display=rcmd.display and C.json(rcmd.display) or 'none'
                            local slot=H.slots and H.slots['ci-diag2']
                            if slot then
                                out.displayActors=slot.displayActors and #slot.displayActors or 0
                                out.displayError=slot.displayError or 'none'
                                out.captureSource=slot.captureSource or 'none'
                                out.displaySource=slot.displaySource or 'none'
                                local capt=slot.capture
                                local cok,cm=pcall(function() return capt and capt.CaptureScene end)
                                out.captureScene=cok and (cm~=nil and 'present' or 'absent') or 'indexError'
                                local rt=slot.renderTarget
                                -- Binding read-back: did the TextureTarget property
                                -- write in attachCapture actually take? A silent
                                -- no-op would leave CaptureScene rendering to nothing.
                                local bok,bc=pcall(function() return capt and capt.TextureTarget end)
                                out.targetBound= bok and (bc~=nil and (C.valid(bc) and 'valid' or 'invalid') or 'nil') or 'indexError'
                                if bok and bc~=nil and C.valid(bc) then
                                    local n1=C.try(function() return bc:GetFullName() end)
                                    local n2=C.try(function() return rt and rt:GetFullName() end)
                                    out.targetMatchesRt= (n1~=nil and n1==n2) and 'same' or 'different'
                                end
                            end
                            local st=H.stats()
                            out.stats='created='..st.created..',rendered='..st.rendered..',degraded='..st.degraded
                            pcall(function() H.release('ci-diag2') end)
                            return C.json(out)
                        end)
                        -- Display geometry surface: can the mod spawn its own
                        -- specimen mesh actor, bind the mineral's material instance
                        -- and read the binding back? Destroyed best-effort after.
                        probe('displaySpawn',function()
                            local cat=R.catalogue()
                            local minerals=(cat and cat.minerals) or {}
                            local n=(minerals[1] and (minerals[1].MineralName or minerals[1].name or minerals[1].id)) or nil
                            if not n then return nil,'no catalogue mineral to display' end
                            local w=probeWorld()
                            if not C.valid(w) then return nil,'no world' end
                            local actorCls=StaticFindObject('/Script/Engine.StaticMeshActor')
                            local compCls=StaticFindObject('/Script/Engine.StaticMeshComponent')
                            local mesh=StaticFindObject('/Game/AGCMC/OreAndGem/Meshes/Cuts/SM_Cut_RoundBrilliant.SM_Cut_RoundBrilliant')
                            local base='MI_'..tostring(n)
                            local mat=StaticFindObject('/Game/AGCMC/OreAndGem/Material/'..base..'.'..base)
                            local missing={}
                            if not C.valid(actorCls) then missing[#missing+1]='actorClass' end
                            if not C.valid(compCls) then missing[#missing+1]='compClass' end
                            if not C.valid(mesh) then missing[#missing+1]='mesh' end
                            if not C.valid(mat) then missing[#missing+1]='material' end
                            if #missing>0 then return nil,table.concat(missing,',')..' unresolved for '..tostring(n) end
                            local sok,actor,ae=pcall(function() return w:SpawnActor(actorCls,{X=16,Y=0,Z=0},{Pitch=0,Yaw=0,Roll=0}) end)
                            if not sok or not C.valid(actor) then return nil,'spawn:'..tostring(ae or actor) end
                            -- Prefer the actor-owned root component, like production.
                            local comp,pok=pcall(function() return actor.StaticMeshComponent end)
                            local src='owned'
                            if not pok or not C.valid(comp) then
                                src='added'
                                local cok,added,ce=pcall(function() return actor:AddComponentByClass(compCls,false,{X=0,Y=0,Z=0},true) end)
                                if not cok or not C.valid(added) then return nil,'component:'..tostring(ce or added) end
                                comp=added
                            end
                            local bok,se,sse=pcall(function() comp:SetStaticMesh(mesh); comp:SetMaterial(0,mat); return true end)
                            if not bok or not se then return nil,'bind:'..tostring(sse or se) end
                            local rmk,rmv=pcall(function() return comp:GetMaterial(0) end)
                            local bound= not rmk and 'readError'
                                or (C.valid(rmv) and tostring(rmv:GetFullName()) or 'nil')
                            pcall(function() actor:K2_DestroyActor() end)
                            return 'spawned,src='..src..',bound='..bound
                        end)
                        -- Mesh-capture viability: does a per-specimen gem material
                        -- (MI_<MineralName>) actually exist for the preview specimens,
                        -- and is the StaticMeshComponent surface present? Read-only
                        -- StaticFindObject checks; nothing is spawned or bound.
                        probe('gemMaterials',function()
                            local cat=R.catalogue()
                            local minerals=(cat and cat.minerals) or {}
                            local out={}
                            for i=1,math.min(2,#minerals) do
                                local row=minerals[i]
                                local n=row.MineralName or row.name or row.id
                                local base='MI_'..tostring(n)
                                local path='/Game/AGCMC/OreAndGem/Material/'..base..'.'..base
                                local ok,obj=pcall(StaticFindObject,path)
                                out[tostring(n)]= ok and (C.valid(obj) and 'exists' or 'nil') or 'error'
                            end
                            return C.json(out)
                        end)
                        probe('staticMeshSurface',function()
                            local cls=StaticFindObject('/Script/Engine.StaticMeshComponent')
                            local mesh=StaticFindObject('/Game/AGCMC/OreAndGem/Meshes/Cuts/SM_Cut_RoundBrilliant.SM_Cut_RoundBrilliant')
                            return 'comp='..(C.valid(cls) and 'valid' or 'nil')..',cutMesh='..(C.valid(mesh) and 'valid' or 'nil')
                        end)
                        return rep
                    end
                    local name='ui-preview-'..sequence..'.json'
                    local n=tonumber(sequence)
                    -- Capability diagnostic runs OUTSIDE the work pcall so the
                    -- exact degradation reason survives even when a phase assert
                    -- fails; it is attached to every report for phase A.
                    local diagnostic=(n==730) and capabilityDiagnostic(pc) or nil
                    local ok,report=pcall(function()
                        local P=require('ale_preview').default()
                        local cat=R.catalogue()
                        local minerals=(cat and cat.minerals) or {}
                        local function nameOf(row) return row.MineralName or row.name or row.id end
                        local function colourOf(row)
                            if type(row)=='table' and type(row.Color)=='table' and type(row.Color.R)=='number' then
                                return {R=row.Color.R,G=row.Color.G,B=row.Color.B,A=1}
                            end
                            return {R=0.35,G=0.35,B=0.35,A=1}
                        end
                        if n==730 then
                            -- Phase A: fresh pipeline; specimen A through native host.
                            -- reset() detaches the native host; default()'s ensureHost
                            -- re-attaches it, so re-fetch the instance after resetting.
                            P.reset()
                            P=require('ale_preview').default()
                            assert(P.status().hostAttached,'native preview host unavailable')
                            assert(#minerals>=2,'Private preview shots need at least two minerals')
                            -- World baseline BEFORE any preview actor exists: cleanup
                            -- must return the transient actor count to this value.
                            transientBaseline=transientModActors()
                            local a=minerals[1]
                            assert(P.claim('ci-shots','ci://preview-shots',{gem=nameOf(a),color=colourOf(a)})==true,'shot slot claim failed')
                            local cmd=P.render3d('ci-shots')
                            local evidence={command=cmd.command,hostRendered=cmd.hostRendered,hostError=cmd.hostError,
                                reason=cmd.reason,detail=cmd.detail,state=cmd.state}
                            assert(cmd.command=='draw3d' and cmd.hostRendered==true,
                                'native host did not render specimen A: '..tostring(evidence.hostError or evidence.detail or evidence.reason or cmd.command))
                            local target=P.nativeTarget('ci-shots')
                            assert(target,'slot has no dedicated native render target')
                            local label='specimen A: '..tostring(nameOf(a))
                            local root,bind,probe=buildShotPanel(pc,target,label,P.previewMaterial('ci-shots'))
                            shotsRoot=root
                            shotsTarget=target
                            shotRtName='preview-rt-a'
                            recapture=function() return P.render3d('ci-shots') end
                            local targetName=C.try(function() return target:GetFullName() end) or tostring(target)
                            -- Material-invisibility probe: export once more with
                            -- the specimen material cleared. Identical hashes mean
                            -- the specimen contributes no pixels at all (geometry
                            -- or visibility problem); a grey cut-gem silhouette in
                            -- the second export proves the material is what hides
                            -- it. render3d re-binds afterwards, so nothing else
                            -- changes.
                            local hMat=P.host()
                            local matEntries=(hMat and hMat.slots and hMat.slots['ci-shots']
                                and hMat.slots['ci-shots'].displayActors) or {}
                            for _,e in ipairs(matEntries) do
                                pcall(function() e.component:SetMaterial(0,nil) end)
                            end
                            local defaultExport=exportRenderTarget(target,'preview-rt-a-default')
                            P.render3d('ci-shots')
                            -- Read-back of the bound display geometry and pixel
                            -- evidence of what the capture saw, so a blank preview
                            -- is diagnosable from the artifact alone.
                            return {schema=1,phase='a',specimen={gem=nameOf(a),color=colourOf(a)},
                                hostRendered=true,display='panel',binding=bind,renderDisplay=cmd.display,target=targetName,
                                geometry=P.bindings('ci-shots'),bindingProbe=probe,rtExport=exportRenderTarget(target,'preview-rt-a'),
                                rtExportDefault=defaultExport,
                                diagnostic=diagnostic,evidence=envEvidence('ci-shots')}
                        elseif n==731 then
                            -- Phase B: selection change; specimen B through the SAME
                            -- dedicated camera and render target.
                            local b=minerals[2]
                            assert(P.claim('ci-shots','ci://preview-shots',{gem=nameOf(b),color=colourOf(b)})==true,'selection-change claim failed')
                            local cmd=P.render3d('ci-shots',{gem=nameOf(b),color=colourOf(b)})
                            local evidence={command=cmd.command,hostRendered=cmd.hostRendered,hostError=cmd.hostError,reason=cmd.reason}
                            assert(cmd.command=='draw3d' and cmd.hostRendered==true,
                                'native host did not re-render specimen B: '..tostring(evidence.hostError or evidence.reason or cmd.command))
                            local target=P.nativeTarget('ci-shots')
                            assert(target==shotsTarget,'selection change replaced the dedicated render target')
                            shotRtName='preview-rt-b'
                            local targetName=C.try(function() return target:GetFullName() end) or tostring(target)
                            return {schema=1,phase='b',specimen={gem=nameOf(b),color=colourOf(b)},
                                hostRendered=true,retained=true,renderDisplay=cmd.display,target=targetName,
                                geometry=P.bindings('ci-shots'),rtExport=exportRenderTarget(target,'preview-rt-b'),
                                evidence=envEvidence('ci-shots')}
                        elseif n==733 then
                            -- Settled cleanup rescan: destroyed actors purge on GC,
                            -- so the world check runs after the settle window instead
                            -- of trusting immediate post-release counts. Pending-kill
                            -- actors are excluded from the live count (deferred
                            -- destroys, not leaks); pendingKillExcluded proves it.
                            local st=settledState
                            assert(st,'cleanup settle state missing (run 732 first)')
                            local transientAfter,pendingAfter=transientModActors()
                            return {schema=1,phase='settled',
                                nativeLiveAfter=st.host and st.host.stats().live or nil,
                                transientAfter=transientAfter,pendingKillExcluded=pendingAfter,
                                flagTally=transientFlagTally,transientBaseline=st.baseline}
                        else
                            if shotsRoot and C.valid(shotsRoot) then
                                shotsRoot:RemoveFromParent()
                                assert(not shotsRoot:IsInViewport(),'preview panel remained attached')
                            end
                            shotsRoot,shotsTarget=nil,nil
                            recapture=nil
                            shotRtName=nil
                            local hostBefore=P.host()
                            local liveBefore=hostBefore and hostBefore.stats().live or -1
                            local transientBefore,pendingBefore=transientModActors()
                            local tallyBefore=transientFlagTally
                            local reset=P.reset()
                            local status=P.status()
                            assert(status.slots==0,'cleanup left preview slots behind')
                            local liveAfter=hostBefore and hostBefore.stats().live or nil
                            local transientAfter,pendingAfter=transientModActors()
                            local tallyAfter=transientFlagTally
                            assert(liveAfter==0,'cleanup left native preview slots behind: '..tostring(liveAfter))
                            -- Repeated cleanup cycle: cycle 1's release pooled
                            -- the rig; cycle 2 claims through the pool and must
                            -- not grow the world. World counts are the proof
                            -- (host counters restart per instance); adoption or
                            -- fresh-spawn reasons travel with lastPop. A failure
                            -- degrades to a recorded error so the settled rescan
                            -- still adjudicates the world state.
                            local cycle2=nil
                            do
                                local ok2,r2=pcall(function()
                                    -- reset() detached the host; re-fetch default()
                                    -- so ensureHost re-attaches a fresh one over
                                    -- the module-scope pool.
                                    local P2=require('ale_preview').default()
                                    assert(P2.status().hostAttached,'cycle-2 host re-attach failed')
                                    local sp0=(function() local h=P2.host(); return h and h.stats().rigSpawns or -1 end)()
                                    local transientBefore2=transientModActors()
                                    assert(P2.claim('ci-shots','ci://preview-shots-cycle2',{gem=nameOf(minerals[1])})==true,'cycle-2 claim failed')
                                    local c2=P2.render3d('ci-shots')
                                    local h2=P2.host()
                                    local st2=(h2 and h2.stats()) or {}
                                    local rep={command=c2.command,hostRendered=c2.hostRendered,
                                        geometryProven=(P2.bindings('ci-shots')~=nil),
                                        created=st2.created,pooled=st2.pooled,live=st2.live,
                                        transientBefore=transientBefore2}
                                    rep.transientDuring=transientModActors()
                                    -- Capture before reset(): release deletes the
                                    -- slot, and the light diagnostics travel with it.
                                    rep.bindings=P2.bindings('ci-shots')
                                    local rel=P2.reset()
                                    rep.releaseErrors=(rel and rel.errors) or {}
                                    local stEnd=(h2 and h2.stats()) or {}
                                    rep.pooledFinal=stEnd.pooled
                                    rep.liveFinal=stEnd.live
                                    rep.transientAfterCycle=transientModActors()
                                    rep.lastPop=(h2 and h2.lastPop) or nil
                                    -- Session spawn tally delta: adoption must add
                                    -- zero rig actors (accumulation proof).
                                    rep.rigSpawnsSpawned=((h2 and h2.stats() or {}).rigSpawns or 0)-sp0
                                    rep.adoptLog=(h2 and h2.stats() or {}).adoptLog
                                    rep.spawnLog=(h2 and h2.stats() or {}).spawnLog
                                    rep.evidence=envEvidence('ci-shots')
                                    return rep
                                end)
                                cycle2=ok2 and r2 or {error=tostring(r2)}
                            end
                            -- Per-handle destroy verification travels as evidence;
                            -- the authoritative world check is the settled rescan
                            -- (verb 733), because destroyed actors purge on GC and
                            -- immediate counts cannot distinguish deferred from leaked.
                            -- pendingKillExcluded* count actors destroyed-but-deferred
                            -- (excluded from the live count), proving a clean release.
                            settledState={host=hostBefore,baseline=transientBaseline,liveBefore=liveBefore}
                            return {schema=1,phase='cleanup',slots=status.slots,hostAttached=status.hostAttached,
                                nativeLiveBefore=liveBefore,nativeLiveAfter=liveAfter,
                                transientActorsBefore=transientBefore,transientActorsAfter=transientAfter,
                                pendingKillExcludedBefore=pendingBefore,pendingKillExcludedAfter=pendingAfter,
                                flagTallyBefore=tallyBefore,flagTallyAfter=tallyAfter,
                                lastReleaseDiag=(hostBefore and hostBefore.lastReleaseDiag) or nil,
                                hostStatsBefore=(hostBefore and hostBefore.stats and hostBefore.stats()) or nil,
                                hostLastPop=(hostBefore and hostBefore.lastPop) or nil,
                                transientBaseline=transientBaseline,releaseErrors=(reset and reset.errors) or {},
                                evidence=envEvidence('ci-shots'),
                                cycle2=cycle2}
                        end
                    end)
                    if not ok then report={error=tostring(report),diagnostic=diagnostic} end
                    local file=assert(io.open(ciOut..'/'..name,'wb'))
                    file:write(C.json(report));file:close()
                    note((ok and 'COMMAND_OK ' or 'COMMAND_ERROR ')..line)
                elseif sequence and verb=='captureisolation' then
                    assert(type(licence)=='number','Capture isolation requires workshop')
                    lastCommand=line
                    local name='ui-preview-'..sequence..'.json'
                    local report
                    local ok,rep=pcall(function()
                        local P=require('ale_preview').default()
                        assert(P.status().hostAttached,'isolation host not attached')
                        local cat=R.catalogue()
                        local minerals=(cat and cat.minerals) or {}
                        local first=minerals[1]
                        local gem=first and (first.MineralName or first.name or first.id)
                        assert(P.claim('ci-isolate','ci://capture-isolation',{gem=gem})==true,'isolation claim failed')
                        local c=P.render3d('ci-isolate')
                        local H=P.host()
                        local slot=H.slots['ci-isolate']
                        rep={schema=1,gem=gem,rendered=c.hostRendered}
                        -- 1. Known opaque test mesh at the cluster centre: an engine
                        -- cube whose pixels are unambiguous if the capture sees them.
                        -- Bright emissive surface probed first; opaque default with a
                        -- recorded reason is the honest fallback.
                        local w=nil
                        do
                            local pc0=C.try(function() return helper.GetPlayerController() end)
                            if C.valid(pc0) then w=C.try(function() return pc0:GetWorld() end) end
                            if not C.valid(w) then
                                local helpers=UEHelpers
                                if type(helpers)~='table' and type(require)=='function' then
                                    local h2=pcall(require,'UEHelpers'); if h2 and type(h2)=='table' then helpers=h2 end
                                end
                                if type(helpers)=='table' and type(helpers.GetWorld)=='function' then
                                    w=C.try(helpers.GetWorld)
                                end
                            end
                        end
                        rep.testMesh={}
                        if C.valid(w) and C.valid(statics) then
                            local cls=StaticFindObject('/Script/Engine.StaticMeshActor')
                            local mesh=StaticFindObject('/Engine/BasicShapes/Cube.Cube')
                            rep.testMesh.meshClass=C.valid(cls) and 'valid' or 'unresolved'
                            rep.testMesh.meshAsset=C.valid(mesh) and 'valid' or 'unresolved'
                            local loc=C.try(function() return slot.captureActor:K2_GetActorLocation() end)
                            local at={X=(loc and loc.X or 0)+64,Y=loc and loc.Y or 0,Z=loc and loc.Z or 0}
                            local sok,actor=pcall(function() return w:SpawnActor(cls,at,{Pitch=0,Yaw=0,Roll=0}) end)
                            rep.testMesh.spawned=(sok and C.valid(actor)) and 'ok' or ('failed:'..tostring(actor))
                            if sok and C.valid(actor) then
                                local comp=actor.StaticMeshComponent
                                rep.testMesh.comp=C.valid(comp) and 'valid' or 'nil'
                                if C.valid(comp) then
                                    local base=nil
                                    local bind=H.bindings('ci-isolate')
                                    local matName=bind and bind.material
                                    if matName and type(StaticFindObject)=='function' then
                                        base=C.try(function() return StaticFindObject(matName) end)
                                    end
                                    local bright=nil
                                    if base and C.valid(base) then
                                        bright=C.try(function()
                                            local mid=UMaterialInstanceDynamic.CreateDynamicMaterialInstance(base)
                                            if not mid then return nil end
                                            pcall(function() mid:SetVectorParameterValue('EmissiveColor',{R=8,G=8,B=8,A=1}) end)
                                            pcall(function() mid:SetVectorParameterValue('BaseColor',{R=1,G=1,B=1,A=1}) end)
                                            return mid
                                        end)
                                    end
                                    local applied=bright or nil
                                    rep.testMesh.materialSurface=applied and 'emissive-mid' or 'default-opaque'
                                    if applied then
                                        local okm,err=pcall(function() comp:SetMaterial(0,applied) end)
                                        rep.testMesh.setMaterial=okm and 'ok' or ('error:'..tostring(err))
                                    end
                                    local readback=C.try(function() return tostring(comp:GetMaterial(0)) end)
                                    rep.testMesh.readback=readback or 'nil'
                                end
                            end
                        else
                            rep.testMesh={spawned='no-world'}
                        end
                        -- 2. Camera direction / positioning / clipping surfaces.
                        rep.camera={
                            loc=C.try(function() local v=slot.captureActor:K2_GetActorLocation(); return (v and string.format('%s,%s,%s',tostring(v.X),tostring(v.Y),tostring(v.Z))) or nil end),
                            controlRotation=C.try(function() local v=slot.captureActor.ControlRotation; return (v and type(v)=='table') and 'table' or tostring(type(v)) end),
                            k2GetRotation=C.try(function() local v=slot.captureActor:K2_GetActorRotation(); return v and 'valid' or 'nil' end),
                            getRotation=C.try(function() local v=slot.captureActor:GetActorRotation(); return v and 'valid' or 'nil' end),
                            fov=C.try(function() local v=slot.capture.ConeOfViewFOV or slot.capture.FOV; return v~=nil and tostring(v) or 'unexposed' end),
                            compositePlane=C.try(function() local v=slot.capture.CompositePlaneDistance; return v~=nil and tostring(v) or 'unexposed' end)
                        }
                        -- 3. Show-only list: probe candidate property names, keep the
                        -- first that accepts a write and reads back, isolate the test
                        -- mesh + display components, re-capture and export.
                        rep.showOnly={}
                        local isolated=false
                        for _,name in ipairs({'ShowOnlyActors','bUseShowOnlyList','ShowOnlyList'}) do
                            local r={}
                            r.read=C.try(function() local v=slot.capture[name]; return type(v)=='table' and ('table#'..#v) or tostring(type(v)) end)
                            r.write=C.try(function()
                                slot.capture[name]={slot.capture}
                                local v=slot.capture[name]
                                return (type(v)=='table' and #v==1) and 'wrote-readback' or 'write-not-reflected'
                            end)
                            rep.showOnly[name]=r
                            if not isolated and r.write=='wrote-readback' then
                                local cap=C.try(function() slot.capture:CaptureScene() end)
                                rep.showOnly.captureAfterIsolation=cap and 'ok' or ('error:'..tostring(cap))
                                rep.isolationExport=exportRenderTarget(slot.renderTarget,'isolation-a')
                                isolated=true
                            end
                        end
                        rep.isolated=isolated
                        rep.evidence=envEvidence('ci-isolate')
                        -- Release ONLY the isolation slot: a full reset() here would
                        -- clear the live ci-shots slot the shot gates still read.
                        pcall(function() H.release('ci-isolate') end)
                        return rep
                    end)
                    report=ok and rep or {error=tostring(rep)}
                    local file=assert(io.open(ciOut..'/'..name,'wb'))
                    file:write(C.json(report));file:close()
                    note((ok and 'COMMAND_OK ' or 'COMMAND_ERROR ')..line)
                elseif sequence and verb=='respawnbound' then
                    assert(type(licence)=='number','Respawn-bound proof requires workshop')
                    lastCommand=line
                    local name='ui-preview-'..sequence..'.json'
                    local report
                    local ok,rep=pcall(function()
                        -- Item 5: three claim/render/release cycles under pooling on;
                        -- each cycle may respawn exactly one capture actor and nothing
                        -- else, and every cycle must end with zero live slots.
                        local minerals=(R.catalogue() or {}).minerals or {}
                        local cycles={}
                        local lastH=nil
                        -- Pool state before the first claim: an empty pool makes the
                        -- first claim a cold full-rig spawn; the harness gates that
                        -- recorded exception instead of assuming a warm pool.
                        local P0=require('ale_preview').default()
                        local pool0=((P0.host() and P0.host().stats()) or {}).pooled or 0
                        for i=1,3 do
                            local P=require('ale_preview').default()
                            assert(P.status().hostAttached,'respawn-bound host attach failed cycle '..i)
                            local H=P.host()
                            local sp0=H.stats().rigSpawns
                            local t0=transientModActors()
                            local row=minerals[((i-1)%math.max(#minerals,1))+1]
                            local gem=row and (row.MineralName or row.name or row.id)
                            assert(P.claim('ci-bound','ci://respawn-bound-'..i,{gem=gem})==true,'cycle '..i..' claim failed')
                            local c=P.render3d('ci-bound')
                            -- Stats come from the host instance captured before
                            -- reset(): reset detaches the default() host, so a
                            -- post-reset P.host() read would index nil.
                            local rel=P.reset()
                            local st=H.stats()
                            lastH=H
                            cycles[i]={spawnDelta=(st.rigSpawns or 0)-sp0,
                                transientDelta=transientModActors()-t0,
                                pooledFinal=st.pooled,liveFinal=st.live,
                                rendered=c.hostRendered,releaseErrors=(rel and rel.errors) or {}}
                        end
                        return {schema=1,cycles=C.array(cycles),poolAtStart=pool0,
                            liveFinal=(lastH and lastH.stats() or {}).live}
                    end)
                    report=ok and rep or {error=tostring(rep)}
                    local file=assert(io.open(ciOut..'/'..name,'wb'))
                    file:write(C.json(report));file:close()
                    note((ok and 'COMMAND_OK ' or 'COMMAND_ERROR ')..line)
                elseif sequence and verb=='opaquealpha' then
                    assert(type(licence)=='number','Opaque-alpha probe requires workshop')
                    lastCommand=line
                    local name='ui-preview-'..sequence..'.json'
                    local report
                    local ok,rep=pcall(function()
                        -- P0: force opaque alpha on the capture target through every
                        -- Lua-reachable surface, then verify UMG presentation of the
                        -- result. Each candidate records its own reason; a capability
                        -- gap travels as evidence, never as a guess. The harness
                        -- measures the re-exported PNG's alpha channel to adjudicate.
                        local P=require('ale_preview').default()
                        assert(P.status().hostAttached,'opaque-alpha host not attached')
                        local H=P.host()
                        local minerals=(R.catalogue() or {}).minerals or {}
                        local first=minerals[1]
                        local gem=first and (first.MineralName or first.name or first.id)
                        assert(P.claim('ci-diag','ci://opaque-alpha',{gem=gem})==true,'opaque-alpha claim failed')
                        local c=P.render3d('ci-diag')
                        rep={schema=1,gem=gem,rendered=c.hostRendered}
                        local slot,derr=diagSlot(P,H,'ci-diag')
                        if not slot then rep.degraded=derr; return rep end
                        local rt=slot.renderTarget
                        rep.target=C.try(function() return rt:GetFullName() end) or 'nil'
                        -- RT-side forcing candidates. ClearColor write is a documented
                        -- silent no-op and SetClearColor non-callable on this build;
                        -- probe both anyway so the record shows their current state.
                        rep.forcing={}
                        diagProbe(rep.forcing,'clearColorWrite',function()
                            rt.ClearColor={R=0,G=0,B=0,A=1}
                            local v=rt.ClearColor
                            return (v~=nil) and ('write-attempted:'..tostring(type(v))) or 'write-not-reflected'
                        end)
                        diagProbe(rep.forcing,'setClearColor',function()
                            rt:SetClearColor({R=0,G=0,B=0,A=1})
                            return 'callable'
                        end)
                        diagProbe(rep.forcing,'format',function()
                            local v=rt.Format
                            return (v~=nil) and tostring(type(v)) or 'unexposed'
                        end)
                        -- Widget-side opacity candidate, plus a presentation panel bound
                        -- to this target through the production brush path.
                        local panel,perr=buildDiagPanel(rt,'opaque-alpha probe | ci-diag target')
                        rep.panel=perr and ('error:'..perr) or 'ok'
                        if panel then
                            diagProbe(rep,'widgetAlpha',function()
                                panel.img.ColorAndOpacity={R=1,G=1,B=1,A=1}
                                local v=panel.img.ColorAndOpacity
                                return (v~=nil) and 'write-attempted' or 'write-not-reflected'
                            end)
                            rep.brushProbe=panel.probe
                        end
                        -- Re-render and re-export after the attempts: the harness reads
                        -- this export's alpha channel to see whether any surface moved it.
                        pcall(function() slot.capture:CaptureScene() end)
                        rep.export=exportRenderTarget(rt,'preview-rt-alpha')
                        -- Pipeline-level release: keeps the pipeline slot consistent so
                        -- later verbs can re-claim (host-side release left it 'ready'
                        -- and poisoned the next claim; run 50949984322).
                        P.release('ci-diag')
                        return rep
                    end)
                    report=ok and rep or {error=tostring(rep)}
                    local file=assert(io.open(ciOut..'/'..name,'wb'))
                    file:write(C.json(report));file:close()
                    note((ok and 'COMMAND_OK ' or 'COMMAND_ERROR ')..line)
                elseif sequence and verb=='testpattern' then
                    assert(type(licence)=='number','Test-pattern probe requires workshop')
                    lastCommand=line
                    local name='ui-preview-'..sequence..'.json'
                    local report
                    local ok,rep=pcall(function()
                        -- P0: a known opaque RGB resource through the SAME brush path as
                        -- the render-target probe. The game's item-show material samples
                        -- the native item target and needs no parameter writes (the FName
                        -- surface is absent); SetBrushFromMaterial carries it here. The
                        -- harness screensamples the panel: content in the image region
                        -- proves the brush path presents opaque resources, isolating the
                        -- zero-alpha raw-RT result from "UMG draws nothing".
                        rep={schema=1}
                        local mat=StaticFindObject('/Game/AGCMC/UIMisc/Material/MI_ItemShow_CodexMineral.MI_ItemShow_CodexMineral')
                        rep.materialResolves=C.valid(mat)
                        if not C.valid(mat) then
                            rep.reason='item-show material unresolved'
                            return rep
                        end
                        local panel,perr=buildDiagPanel(mat,'opaque test pattern | MI_ItemShow material brush',true)
                        rep.panel=perr and ('error:'..perr) or 'ok'
                        if panel then
                            rep.brushProbe=panel.probe
                        end
                        return rep
                    end)
                    report=ok and rep or {error=tostring(rep)}
                    local file=assert(io.open(ciOut..'/'..name,'wb'))
                    file:write(C.json(report));file:close()
                    note((ok and 'COMMAND_OK ' or 'COMMAND_ERROR ')..line)
                elseif sequence and verb=='cubeab' then
                    assert(type(licence)=='number','Cube A/B proof requires workshop')
                    lastCommand=line
                    local name='ui-preview-'..sequence..'.json'
                    local report
                    local phase=(tonumber(sequence)==790) and 'a' or 'b'
                    local ok,rep=pcall(function()
                        -- P1: prove cube visibility through controlled mesh-present vs
                        -- mesh-absent captures. Phase A renders WITHOUT this verb's
                        -- cubes and exports the baseline (verb 750's test mesh may
                        -- already sit in the scene; it cancels in the A/B delta);
                        -- phase B re-renders after the harness settle window with
                        -- cubes spawned around the anchor (rotation is opaque on this
                        -- build, so cardinal offsets cover every azimuth). The harness
                        -- diffs cube-absent.png against cube-present.png: a real delta
                        -- proves the cubes rendered; nothing here claims gemstone pixels.
                        teardownDiag()
                        local P=require('ale_preview').default()
                        assert(P.status().hostAttached,'cube A/B host not attached')
                        local H=P.host()
                        rep={schema=1,phase=phase}
                        if phase=='a' then
                            local minerals=(R.catalogue() or {}).minerals or {}
                            local first=minerals[1]
                            local gem=first and (first.MineralName or first.name or first.id)
                            assert(P.claim('ci-diag','ci://cube-ab',{gem=gem})==true,'cube A/B claim failed')
                            local c=P.render3d('ci-diag')
                            rep.rendered=c.hostRendered
                            local slot,derr=diagSlot(P,H,'ci-diag')
                            if not slot then rep.degraded=derr; return rep end
                            rep.baselineExport=exportRenderTarget(slot.renderTarget,'cube-absent')
                            -- Spawn the test cubes around the capture anchor. K2 placement
                            -- with read-back: spawn transforms are only loosely honoured.
                            rep.cubes=C.array()
                            cubeHandles={}
                            local w=nil
                            do
                                local pc0=C.try(function() return helper.GetPlayerController() end)
                                if C.valid(pc0) then w=C.try(function() return pc0:GetWorld() end) end
                                if not C.valid(w) then
                                    local helpers=UEHelpers
                                    if type(helpers)~='table' and type(require)=='function' then
                                        local h2=pcall(require,'UEHelpers'); if h2 and type(h2)=='table' then helpers=h2 end
                                    end
                                    if type(helpers)=='table' and type(helpers.GetWorld)=='function' then
                                        w=C.try(helpers.GetWorld)
                                    end
                                end
                            end
                            if not C.valid(w) then
                                rep.cubeError='no-world'
                            else
                                local cls=StaticFindObject('/Script/Engine.StaticMeshActor')
                                local mesh=StaticFindObject('/Game/AGCMC/OreAndGem/Meshes/Cuts/SM_Cut_RoundBrilliant.SM_Cut_RoundBrilliant')
                                rep.cubeClass=C.valid(cls) and 'valid' or 'unresolved'
                                rep.cubeAsset=C.valid(mesh) and 'valid' or 'unresolved'
                                if not C.valid(mesh) then
                                    rep.cubeError='mesh-unresolved'
                                    return rep
                                end
                                -- Fair-geometry placement. Two anchored designs already
                                -- failed on geometry, not on engine behaviour: cubes at
                                -- camera+/-64uu sit ~86 degrees off-axis (run 50955194235,
                                -- 1.27% delta = noise), and the display-actor read-back
                                -- returned the origin while the capture camera reads
                                -- ~(828,602,64) (run 50957916841, 1.2%), so the specimen
                                -- was never inside the frustum either way. The ring keeps
                                -- the camera OUTSIDE every test mesh (front faces render,
                                -- no back-face culling) and its angular coverage
                                -- guarantees one lands inside any forward-facing
                                -- 60-degree frustum whatever the yaw (nearest centre
                                -- <=15 degrees off-axis vs 30-degree half-FOV).
                                -- Run 50961136203: the engine Cube asset killed the game
                                -- on its first rendered frame in phase B (no engine log
                                -- captured; cause unrecorded). The gem cut mesh is cooked
                                -- game content proven resolvable+bindable by verb 730's
                                -- displaySpawn probe; ring radius 12uu keeps even a small
                                -- gem large enough in frame to clear the 2% floor.
                                local disp=slot.displayActors and slot.displayActors[1]
                                local dloc=disp and disp.actor and C.try(function() return disp.actor:K2_GetActorLocation() end)
                                rep.displayActorLoc=(dloc and dloc.X~=nil and dloc.Y~=nil and dloc.Z~=nil) and
                                    string.format('%.0f,%.0f,%.0f',dloc.X,dloc.Y,dloc.Z) or 'unreadable'
                                local loc=C.try(function() return slot.captureActor:K2_GetActorLocation() end)
                                if not (loc and loc.X~=nil and loc.Y~=nil and loc.Z~=nil) then
                                    rep.cubeError='no-camera-anchor'
                                    return rep
                                end
                                rep.anchor='capture-camera-ring'
                                local base={X=loc.X,Y=loc.Y,Z=loc.Z}
                                local offsets=C.array()
                                for deg=0,330,30 do
                                    local rad=math.rad(deg)
                                    offsets[#offsets+1]={math.floor(12*math.cos(rad)+0.5),math.floor(12*math.sin(rad)+0.5),0}
                                end
                                for _,off in ipairs(offsets) do
                                    local at={X=base.X+off[1],Y=base.Y+off[2],Z=base.Z+off[3]}
                                    local sok,actor=pcall(function() return w:SpawnActor(cls,at,{Pitch=0,Yaw=0,Roll=0}) end)
                                    local row={offset=off[1]..','..off[2]..','..off[3],
                                        spawned=(sok and C.valid(actor)) and 'ok' or ('failed:'..tostring(actor))}
                                    if sok and C.valid(actor) then
                                        cubeHandles[#cubeHandles+1]=actor
                                        local comp=actor.StaticMeshComponent
                                        row.component=C.valid(comp) and 'valid' or 'nil'
                                        if C.valid(comp) and C.valid(mesh) then
                                            pcall(function() comp:SetStaticMesh(mesh) end)
                                            if not C.try(function() return comp:GetStaticMesh() end) then
                                                pcall(function() comp.StaticMesh=mesh end)
                                            end
                                            row.meshReadback=(function()
                                                local m=C.try(function() return comp:GetStaticMesh() end)
                                                    or C.try(function() return comp.StaticMesh end)
                                                return (C.valid(m) and 'object') or 'nil'
                                            end)()
                                            pcall(function() actor:K2_SetActorLocation(at,false) end)
                                            local rb=C.try(function() return actor:K2_GetActorLocation() end)
                                            row.placement=(rb and math.abs((rb.X or 0)-at.X)<1) and 'k2-readback' or 'unplaced'
                                            row.loc=(rb and string.format('%.0f,%.0f,%.0f',rb.X or 0,rb.Y or 0,rb.Z or 0)) or 'nil'
                                        end
                                    end
                                    rep.cubes[#rep.cubes+1]=row
                                end
                            end
                            return rep
                        else
                            local slot,derr=diagSlot(P,H,'ci-diag')
                            if not slot then rep.degraded=derr; return rep end
                            -- The settle window elapsed between the two commands: freshly
                            -- spawned cube components have registered by now.
                            local c=P.render3d('ci-diag')
                            rep.rendered=c.hostRendered
                            rep.presentExport=exportRenderTarget(slot.renderTarget,'cube-present')
                            -- Hide the cubes again: they stay destroy-inert in the world,
                            -- but must not pollute later verbs' captures. Best effort,
                            -- recorded per actor with its read-back.
                            rep.cubeHide=C.array()
                            for _,actor in ipairs(cubeHandles or {}) do
                                local row={}
                                diagProbe(row,'setHidden',function()
                                    actor:SetActorHiddenInGame(true)
                                    return 'called'
                                end)
                                diagProbe(row,'readback',function()
                                    local v=actor.bHidden
                                    return (v~=nil) and tostring(v) or 'unexposed'
                                end)
                                rep.cubeHide[#rep.cubeHide+1]=row
                            end
                            P.release('ci-diag')
                            return rep
                        end
                    end)
                    report=ok and rep or {error=tostring(rep)}
                    local file=assert(io.open(ciOut..'/'..name,'wb'))
                    file:write(C.json(report));file:close()
                    note((ok and 'COMMAND_OK ' or 'COMMAND_ERROR ')..line)
                elseif sequence and verb=='capturesource' then
                    assert(type(licence)=='number','Capture-source probe requires workshop')
                    lastCommand=line
                    local name='ui-preview-'..sequence..'.json'
                    local report
                    local ok,rep=pcall(function()
                        -- P0: alternative capture-source resolution routes on a fresh
                        -- claim, plus alpha interpretation of the game's OWN native
                        -- producer target (exported read-only; never bound into any
                        -- display path). The harness measures both targets' alpha
                        -- channels: if the native target also exports uniform zero
                        -- alpha yet displays in-game through its material path, the
                        -- zero-alpha RT alone cannot explain the flat brush region.
                        teardownDiag()
                        local P=require('ale_preview').default()
                        assert(P.status().hostAttached,'capture-source host not attached')
                        local H=P.host()
                        local minerals=(R.catalogue() or {}).minerals or {}
                        local first=minerals[1]
                        local gem=first and (first.MineralName or first.name or first.id)
                        assert(P.claim('ci-diag','ci://capture-source',{gem=gem})==true,'capture-source claim failed')
                        local c=P.render3d('ci-diag')
                        rep={schema=1,gem=gem,rendered=c.hostRendered}
                        local slot,derr=diagSlot(P,H,'ci-diag')
                        if not slot then rep.degraded=derr; return rep end
                        rep.routes={}
                        diagProbe(rep.routes,'ownedProperty',function()
                            local v=slot.captureActor.SceneCaptureComponent2D
                            return C.valid(v) and 'valid' or 'nil'
                        end)
                        diagProbe(rep.routes,'getComponentByClass',function()
                            local cls=StaticFindObject('/Script/Engine.SceneCaptureComponent2D')
                            local v=slot.captureActor:GetComponentByClass(cls)
                            return C.valid(v) and 'valid' or 'nil'
                        end)
                        diagProbe(rep.routes,'staticFindObjectName',function()
                            local nm=slot.capture and slot.capture:GetFullName()
                            local v=nm and StaticFindObject(nm)
                            return C.valid(v) and 'valid' or 'invalid'
                        end)
                        -- Proof that a resolved route actually captures: render through
                        -- the owned component and export what it saw.
                        diagProbe(rep,'proofExport',function()
                            slot.capture:CaptureScene()
                            return exportRenderTarget(slot.renderTarget,'capture-source-proof')
                        end)
                        -- The game's native producer target: identity + read-only export.
                        local rt=StaticFindObject('/Game/AGCMC/UIMisc/Material/RT_ShowItem.RT_ShowItem')
                        if C.valid(rt) then
                            rep.nativeTarget={}
                            diagProbe(rep.nativeTarget,'name',function() return rt:GetFullName() end)
                            diagProbe(rep.nativeTarget,'size',function()
                                return (rt:Blueprint_GetSizeX() or 0)..'x'..(rt:Blueprint_GetSizeY() or 0)
                            end)
                            diagProbe(rep.nativeTarget,'export',function()
                                return exportRenderTarget(rt,'rt-showitem')
                            end)
                        else
                            rep.nativeTarget='unresolved'
                        end
                        P.release('ci-diag')
                        return rep
                    end)
                    report=ok and rep or {error=tostring(rep)}
                    local file=assert(io.open(ciOut..'/'..name,'wb'))
                    file:write(C.json(report));file:close()
                    note((ok and 'COMMAND_OK ' or 'COMMAND_ERROR ')..line)
                elseif sequence and verb=='componentiso' then
                    assert(type(licence)=='number','Component isolation probe requires workshop')
                    lastCommand=line
                    local name='ui-preview-'..sequence..'.json'
                    local report
                    local ok,rep=pcall(function()
                        -- P1: component-level scene-isolation candidates. Hide every
                        -- display actor of the rig, re-render and export (a delta vs the
                        -- visible export proves the surface reaches the capture); probe
                        -- the component visibility surfaces with read-backs; restore
                        -- visibility. A world-wide hide sweep is deliberately not
                        -- attempted: an interrupted sweep would leave level geometry
                        -- hidden for every later gate.
                        teardownDiag()
                        local P=require('ale_preview').default()
                        assert(P.status().hostAttached,'component-isolation host not attached')
                        local H=P.host()
                        local minerals=(R.catalogue() or {}).minerals or {}
                        local first=minerals[1]
                        local gem=first and (first.MineralName or first.name or first.id)
                        assert(P.claim('ci-diag','ci://component-iso',{gem=gem})==true,'component-iso claim failed')
                        local c=P.render3d('ci-diag')
                        rep={schema=1,gem=gem,rendered=c.hostRendered}
                        local slot,derr=diagSlot(P,H,'ci-diag')
                        if not slot then rep.degraded=derr; return rep end
                        rep.baselineExport=exportRenderTarget(slot.renderTarget,'component-iso-visible')
                        local actors=slot.displayActors or {}
                        rep.displayCount=#actors
                        rep.surfaces=C.array()
                        local hidden=0
                        for _,entry in ipairs(actors) do
                            local row={name=C.try(function() return entry.actor:GetFullName() end) or 'nil'}
                            diagProbe(row,'setActorHiddenInGame',function()
                                entry.actor:SetActorHiddenInGame(true)
                                return 'called'
                            end)
                            diagProbe(row,'bHiddenReadback',function()
                                local v=entry.actor.bHidden
                                return (v~=nil) and tostring(v) or 'unexposed'
                            end)
                            if row.bHiddenReadback=='true' then hidden=hidden+1 end
                            diagProbe(row,'componentSetVisibility',function()
                                local comp=entry.component
                                if not comp then return 'nil-component' end
                                comp:SetVisibility(false)
                                return 'called'
                            end)
                            diagProbe(row,'componentVisibleReadback',function()
                                local comp=entry.component
                                if not comp then return 'nil-component' end
                                local fn=C.try(function() return comp:IsVisibleComponent() end)
                                if fn~=nil then return 'IsVisibleComponent:'..tostring(fn) end
                                local prop=C.try(function() return comp.bVisible end)
                                return (prop~=nil) and ('bVisible:'..tostring(prop)) or 'unexposed'
                            end)
                            rep.surfaces[#rep.surfaces+1]=row
                        end
                        pcall(function() slot.capture:CaptureScene() end)
                        rep.hiddenExport=exportRenderTarget(slot.renderTarget,'component-iso-hidden')
                        -- Restore visibility so later verbs see the rig as shipped.
                        for _,entry in ipairs(actors) do
                            pcall(function() entry.actor:SetActorHiddenInGame(false) end)
                            pcall(function() if entry.component then entry.component:SetVisibility(true) end end)
                        end
                        rep.hiddenCount=hidden
                        P.release('ci-diag')
                        return rep
                    end)
                    report=ok and rep or {error=tostring(rep)}
                    local file=assert(io.open(ciOut..'/'..name,'wb'))
                    file:write(C.json(report));file:close()
                    note((ok and 'COMMAND_OK ' or 'COMMAND_ERROR ')..line)
                elseif sequence and verb=='cyclebound' then
                    assert(type(licence)=='number','Cycle-bound proof requires workshop')
                    lastCommand=line
                    local name='ui-preview-'..sequence..'.json'
                    local report
                    local ok,rep=pcall(function()
                        -- P1: 100 consecutive claim/render/release cycles under pooling
                        -- on. Per-cycle spawn cost and cumulative world growth are
                        -- recorded SEPARATELY: engine destroy is inert on this build, so
                        -- a bounded per-cycle spawn does not imply bounded cumulative
                        -- actor usage; the transient delta curve is the evidence.
                        teardownDiag()
                        local minerals=(R.catalogue() or {}).minerals or {}
                        local P0=require('ale_preview').default()
                        local pool0=((P0.host() and P0.host().stats()) or {}).pooled or 0
                        local transientAtStart=transientModActors()
                        local cycles=C.array()
                        local lastH=nil
                        for i=1,100 do
                            local P=require('ale_preview').default()
                            assert(P.status().hostAttached,'cycle-bound host attach failed cycle '..i)
                            local H=P.host()
                            local sp0=H.stats().rigSpawns
                            local t0=transientModActors()
                            local row=minerals[((i-1)%math.max(#minerals,1))+1]
                            local gem=row and (row.MineralName or row.name or row.id)
                            assert(P.claim('ci-bound','ci://cycle-bound-'..i,{gem=gem})==true,'cycle '..i..' claim failed')
                            local c=P.render3d('ci-bound')
                            -- Stats come from the host instance captured before reset():
                            -- reset detaches the default() host (same pattern as 760).
                            local rel=P.reset()
                            local st=H.stats()
                            lastH=H
                            cycles[i]={spawnDelta=(st.rigSpawns or 0)-sp0,
                                transientDelta=transientModActors()-t0,
                                pooledFinal=st.pooled,liveFinal=st.live,
                                rendered=c.hostRendered,releaseErrors=(rel and rel.errors) or {}}
                        end
                        return {schema=1,cycles=cycles,poolAtStart=pool0,
                            transientAtStart=transientAtStart,
                            transientAfter=transientModActors(),
                            liveFinal=(lastH and lastH.stats() or {}).live}
                    end)
                    report=ok and rep or {error=tostring(rep)}
                    local file=assert(io.open(ciOut..'/'..name,'wb'))
                    file:write(C.json(report));file:close()
                    note((ok and 'COMMAND_OK ' or 'COMMAND_ERROR ')..line)
                elseif sequence and verb=='previewaudit' then
                    assert(type(licence)=='number','Native preview audit requires workshop')
                    lastCommand=line
                    local name='ui-preview-'..sequence..'.json'
                    -- Read-only investigation of the game's OWN item-preview system
                    -- (RT_ShowItem + MI_ItemShow_* + SetBrushFromMaterial): who feeds
                    -- the shared target, whether a material brush draws on this build,
                    -- and what pixel evidence the shared target holds. No gate; the
                    -- report decides whether native reuse can carry the preview.
                    local ok,report=pcall(function()
                        local rep={schema=1}
                        local function probe(n,fn)
                            local pok,v,e=pcall(fn)
                            if not pok then rep[n]='error:'..tostring(v) elseif v~=nil then rep[n]=v else rep[n]='nil' end
                        end
                        local rt=StaticFindObject('/Game/AGCMC/UIMisc/Material/RT_ShowItem.RT_ShowItem')
                        probe('rtShowItem',function()
                            if not C.valid(rt) then return nil,'unresolved' end
                            return {name=C.try(function() return rt:GetFullName() end),
                                    width=C.try(function() return rt:Blueprint_GetSizeX() end),
                                    height=C.try(function() return rt:Blueprint_GetSizeY() end)}
                        end)
                        probe('rtExport',function()
                            if not C.valid(rt) then return 'unresolved' end
                            return exportRenderTarget(rt,'preview-rt-native-'..(tonumber(sequence)==740 and 'a' or 'b'))
                        end)
                        -- Bounded scan: components/images whose TextureTarget or brush
                        -- resource IS the shared target, so the producer is named.
                        probe('owners',function()
                            local hits=C.array()
                            local each=ForEachUObject
                            if type(each)~='function' then return nil,'ForEachUObject absent' end
                            local rtName=C.try(function() return rt:GetFullName() end)
                            each(function(o)
                                if #hits>=20 then return end
                                local nm=C.try(function() return o:GetFullName() end)
                                if type(nm)~='string' then return end
                                if not (nm:find('SceneCaptureComponent',1,true) or nm:find(':WidgetTree.Image',1,true)) then return end
                                local tt=C.try(function() return o.TextureTarget end)
                                if C.valid(tt) and C.try(function() return tt:GetFullName() end)==rtName then
                                    hits[#hits+1]={kind='textureTarget',name=nm}
                                end
                                local br=C.try(function() return o.Brush and o.Brush.ResourceObject end)
                                if C.valid(br) and C.try(function() return br:GetFullName() end)==rtName then
                                    hits[#hits+1]={kind='brushResource',name=nm}
                                end
                            end)
                            return hits
                        end)
                        -- Item-show material surfaces: parent asset and the FName gate
                        -- that blocks texture-parameter writes on this engine.
                        probe('itemShowMaterials',function()
                            local out=C.array()
                            for _,base in ipairs({'MI_ItemShow_Plain','MI_ItemShow_CodexMineral','MI_ItemShow_Sketch'}) do
                                local path='/Game/AGCMC/UIMisc/Material/'..base..'.'..base
                                local m=StaticFindObject(path)
                                local e={path=path,exists=C.valid(m)}
                                if C.valid(m) then
                                    e.parent=(function()
                                        local okp,p=pcall(function() return m.Parent end)
                                        if not okp or not C.valid(p) then return 'nil' end
                                        return C.try(function() return p:GetFullName() end) or 'nil'
                                    end)()
                                    e.fName=(type(FName)=='function') and 'present' or 'absent'
                                end
                                out[#out+1]=e
                            end
                            return out
                        end)
                        -- Display surface: does SetBrushFromMaterial exist, and does a
                        -- material brush read back on the image? Throwaway widget only.
                        probe('brushMaterialSurface',function()
                            local V=require('ale_widgets')
                            local lib=V.find('Default__WidgetBlueprintLibrary')
                            local pc2=helper.GetPlayerController()
                            local root=lib:Create(pc2,V.find('UserWidget'),pc2)
                            if not C.valid(root) then return nil,'widget root unavailable' end
                            local s={root=root,tree=StaticConstructObject(V.find('WidgetTree'),root)}
                            root.WidgetTree=s.tree
                            local img=V.create(s,'Image')
                            local mat=StaticFindObject('/Game/AGCMC/UIMisc/Material/MI_ItemShow_CodexMineral.MI_ItemShow_CodexMineral')
                            local rep2={materialResolves=C.valid(mat)}
                            if C.valid(mat) then
                                local okb,e=pcall(function() return img:SetBrushFromMaterial(mat) end)
                                rep2.setBrushFromMaterial=okb and 'ok' or ('error:'..tostring(e):sub(1,80))
                                rep2.brushReadback=(function()
                                    local okr,v=pcall(function()
                                        local b=img.Brush
                                        local r=b and (b.Material or b.ResourceObject)
                                        return (C.valid(r) and r:GetFullName()) or 'nil'
                                    end)
                                    return okr and tostring(v) or ('error:'..tostring(v))
                                end)()
                            end
                            pcall(function() root:RemoveFromParent() end)
                            return rep2
                        end)
                        return rep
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
