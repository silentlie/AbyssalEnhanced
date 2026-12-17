-- Read-only inventory of loaded game UI assets and widget blueprint metadata.
-- Does not load assets, instantiate widgets, invoke game functions, or mutate objects.
local C=require('ale_core')
local M={}

local tracked={
    Texture2D=true, Material=true, MaterialInstanceConstant=true,
    StaticMesh=true, SkeletalMesh=true, Font=true, FontFace=true,
    WidgetBlueprintGeneratedClass=true, TextureRenderTarget2D=true
}
local roots={
    '/Game/AGCMC/OreAndGem/',
    '/Game/AGCMC/CharacterAndItem/Codex/',
    '/Game/AGCMC/Merchant/UI/',
    '/Game/AGCMC/WorkPawns/DisplayCabinetNew/UI/',
    '/Game/AGCMC/UIMisc/',
    '/Game/Hyper/UI/',
    '/Game/InventorySystem/GUI/'
}
local PROPERTY_LIMIT=128
local FUNCTION_LIMIT=96
local PARAMETER_LIMIT=32
local CANDIDATE_LIMIT=2000

local function full(o)
    return C.try(function() return o:GetFullName() end)
end
local function parse(fullName)
    if type(fullName)~='string' then return nil,nil end
    return fullName:match('^(%S+)%s+(.+)$')
end
local function inGamePackage(path)
    return type(path)=='string'
        and path:find('/Game/',1,true)~=nil
        and path:find(':',1,true)==nil
        and path:find('Default__',1,true)==nil
end
local function relevant(path)
    for _,root in ipairs(roots) do
        if path:find(root,1,true) then return true end
    end
    return false
end
local function group(path)
    local p=(path or ''):lower()
    if p:find('/oreandgem/adornment/',1,true) then return 'Adornment' end
    if p:find('/oreandgem/facetable/',1,true) then return 'Faceting' end
    if p:find('/oreandgem/workbench/tool/',1,true) then return 'Workbench tools' end
    if p:find('/merchant/ui/',1,true) then return 'Merchant UI' end
    if p:find('/displaycabinetnew/ui/',1,true) then return 'Display cabinet' end
    if p:find('/characteranditem/codex/',1,true) then return 'Codex' end
    if p:find('/uimisc/',1,true) then return 'Shared UI' end
    if p:find('/hyper/ui/',1,true) then return 'Interaction UI' end
    if p:find('/inventorysystem/gui/',1,true) then return 'Inventory UI' end
    if p:find('/oreandgem/',1,true) then return 'Ore and gem' end
    return 'Other'
end
local function assetName(path)
    return path:match('/([^/]+)%.') or path:match('/([^/]+)$') or path
end
local function propertyInfo(p)
    local info={name=full(p)}
    local kind=C.try(function()
        local c=p:GetClass()
        if C.valid(c) then return c:GetFullName() end
    end)
    if kind then info.type=kind end
    return info
end
local function inspectWidget(obj,path)
    local item={
        kind='WidgetBlueprintGeneratedClass',
        name=assetName(path),
        path=path,
        group=group(path),
        properties=C.array(),
        functions=C.array()
    }
    local parent=C.try(function()
        local s=obj:GetSuperStruct()
        if C.valid(s) then return s:GetFullName() end
    end)
    if parent then item.super=parent end

    local propertyCount=0
    local ok,err=pcall(function()
        obj:ForEachProperty(function(p)
            propertyCount=propertyCount+1
            if #item.properties<PROPERTY_LIMIT then
                item.properties[#item.properties+1]=propertyInfo(p)
            else
                item.propertiesTruncated=true
            end
        end)
    end)
    item.propertyCount=propertyCount
    if not ok then item.propertyError=tostring(err) end

    local functionCount=0
    ok,err=pcall(function()
        obj:ForEachFunction(function(f)
            functionCount=functionCount+1
            if #item.functions>=FUNCTION_LIMIT then
                item.functionsTruncated=true
                return
            end
            local fn={name=full(f),parameters=C.array()}
            local flags=C.try(function() return f:GetFunctionFlags() end)
            if flags~=nil then fn.flags=flags end
            local parameterCount=0
            local good=pcall(function()
                f:ForEachProperty(function(p)
                    parameterCount=parameterCount+1
                    if #fn.parameters<PARAMETER_LIMIT then
                        fn.parameters[#fn.parameters+1]=propertyInfo(p)
                    else
                        fn.parametersTruncated=true
                    end
                end)
            end)
            if not good then fn.parametersUnavailable=true end
            fn.parameterCount=parameterCount
            item.functions[#item.functions+1]=fn
        end)
    end)
    item.functionCount=functionCount
    if not ok then item.functionError=tostring(err) end
    return item
end

function M.scan()
    assert(type(ForEachUObject)=='function','ForEachUObject is unavailable in this UE4SS session')
    local report={
        schema=1,
        source='UE4SS loaded-object scan; metadata only',
        metadataOnly=true,
        mutations=0,
        widgetInstantiation=0,
        visited=0,
        counts={},
        candidateCounts={},
        candidates=C.array(),
        widgets=C.array(),
        widgetGroups={},
        widgetTreeNodes=C.array(),
        widgetTrees=C.array(),
        widgetTreeNodeCounts={},
        errors=C.array(),
        limits={
            widgetProperties=PROPERTY_LIMIT,
            widgetFunctions=FUNCTION_LIMIT,
            functionParameters=PARAMETER_LIMIT,
            candidateAssets=CANDIDATE_LIMIT
        },
        limitations={
            'Only objects currently loaded in this game session are visible; this is not a complete cooked-asset registry.',
            'Widget metadata does not expose the full visual tree, animation graph, bindings, or runtime dependencies.',
            'No widget blueprint is instantiated and no game function is invoked.'
        }
    }
    local seen={}
    local widgetTrees={}
    local candidateOverflow=0
    local ok,err=pcall(function()
        ForEachUObject(function(obj)
            report.visited=report.visited+1
            local fullName=full(obj)
            if type(fullName)~='string' or seen[fullName] then return end
            seen[fullName]=true
            local kind,path=parse(fullName)
            if not kind or type(path)~='string' then return end

            -- WidgetTree children are UObject instances whose outer path contains
            -- ':WidgetTree.<MemberName>'. Record composition without constructing them.
            local owner,member=path:match('^(.-):WidgetTree%.(.+)
            if kind=='WidgetBlueprintGeneratedClass' then
                local item
                local good,e=pcall(function() item=inspectWidget(obj,path) end)
                if good and item then
                    report.widgets[#report.widgets+1]=item
                    report.widgetGroups[item.group]=(report.widgetGroups[item.group] or 0)+1
                else
                    report.errors[#report.errors+1]={path=path,stage='widget metadata',error=tostring(e)}
                end
            elseif relevant(path) then
                report.candidateCounts[kind]=(report.candidateCounts[kind] or 0)+1
                if #report.candidates<CANDIDATE_LIMIT then
                    report.candidates[#report.candidates+1]={
                        kind=kind,name=assetName(path),path=path,group=group(path)
                    }
                else
                    candidateOverflow=candidateOverflow+1
                end
            end
        end)
    end)
    if not ok then report.scanError=tostring(err) end

    for _,tree in pairs(widgetTrees) do
        table.sort(tree.nodes,function(a,b) return a.name<b.name end)
        report.widgetTrees[#report.widgetTrees+1]=tree
    end
    table.sort(report.widgetTrees,function(a,b) return a.owner<b.owner end)
    table.sort(report.widgetTreeNodes,function(a,b)
        if a.owner~=b.owner then return a.owner<b.owner end
        return a.name<b.name
    end)
    table.sort(report.widgets,function(a,b) return a.path<b.path end)
    table.sort(report.candidates,function(a,b)
        if a.kind~=b.kind then return a.kind<b.kind end
        return a.path<b.path
    end)
    report.summary={
        widgetBlueprints=#report.widgets,
        widgetTreeOwners=#report.widgetTrees,
        widgetTreeNodes=#report.widgetTreeNodes,
        widgetTreeNodeTypes=report.widgetTreeNodeCounts,
        candidateAssets=#report.candidates,
        candidateAssetsOmitted=candidateOverflow,
        objectTypes=report.counts,
        candidateTypes=report.candidateCounts,
        widgetGroups=report.widgetGroups
    }
    report.possiblyTruncated=candidateOverflow>0
    return report
end

return M
)
            if owner and inGamePackage(owner) then
                local node={type=kind,name=member,owner=owner,path=path}
                report.widgetTreeNodes[#report.widgetTreeNodes+1]=node
                report.widgetTreeNodeCounts[kind]=(report.widgetTreeNodeCounts[kind] or 0)+1
                local tree=widgetTrees[owner]
                if not tree then tree={owner=owner,nodes=C.array()};widgetTrees[owner]=tree end
                tree.nodes[#tree.nodes+1]=node
                return
            end
            if not inGamePackage(path) or not tracked[kind] then return end

            report.counts[kind]=(report.counts[kind] or 0)+1
            if kind=='WidgetBlueprintGeneratedClass' then
                local item
                local good,e=pcall(function() item=inspectWidget(obj,path) end)
                if good and item then
                    report.widgets[#report.widgets+1]=item
                    report.widgetGroups[item.group]=(report.widgetGroups[item.group] or 0)+1
                else
                    report.errors[#report.errors+1]={path=path,stage='widget metadata',error=tostring(e)}
                end
            elseif relevant(path) then
                report.candidateCounts[kind]=(report.candidateCounts[kind] or 0)+1
                if #report.candidates<CANDIDATE_LIMIT then
                    report.candidates[#report.candidates+1]={
                        kind=kind,name=assetName(path),path=path,group=group(path)
                    }
                else
                    candidateOverflow=candidateOverflow+1
                end
            end
        end)
    end)
    if not ok then report.scanError=tostring(err) end

    table.sort(report.widgets,function(a,b) return a.path<b.path end)
    table.sort(report.candidates,function(a,b)
        if a.kind~=b.kind then return a.kind<b.kind end
        return a.path<b.path
    end)
    report.summary={
        widgetBlueprints=#report.widgets,
        candidateAssets=#report.candidates,
        candidateAssetsOmitted=candidateOverflow,
        objectTypes=report.counts,
        candidateTypes=report.candidateCounts,
        widgetGroups=report.widgetGroups
    }
    report.possiblyTruncated=candidateOverflow>0
    return report
end

return M
