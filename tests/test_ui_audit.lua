local Audit=require('ale_ui_audit')
local C=require('ale_core')

local function named(name)
    return {IsValid=function() return true end,GetFullName=function() return name end}
end
local parent=named('Class /Script/UMG.UserWidget')
local propertyClass=named('Class /Script/CoreUObject.ObjectProperty')
local function property(name,fieldClass)
    return {GetFullName=function() return (fieldClass and 'StructProperty ' or 'ObjectProperty ')..name end,
        GetClass=function() return fieldClass and {} or propertyClass end}
end
local function fn(name)
    return {GetFullName=function() return 'Function '..name end,
        GetFunctionFlags=function() return 64 end,
        ForEachProperty=function(_,cb) cb(property(name..':Target',true)) end}
end
local function widget(path,props,functions)
    return {
        GetFullName=function() return 'WidgetBlueprintGeneratedClass '..path end,
        GetSuperStruct=function() return parent end,
        ForEachProperty=function(_,cb) for _,p in ipairs(props or {}) do cb(p) end end,
        ForEachFunction=function(_,cb) for _,f in ipairs(functions or {}) do cb(f) end end
    }
end
local objects={
    widget('/Game/AGCMC/OreAndGem/Adornment/Widgets/WBP_CompMaterialButton.WBP_CompMaterialButton_C',
        {property('WBP_CompMaterialButton:Icon'),property('WBP_CompMaterialButton:Label',true)},
        {fn('WBP_CompMaterialButton:OnClicked')}),
    widget('/Game/AGCMC/OreAndGem/FacetTable/WBP_Faceting.WBP_Faceting_C',{},{}),
    named('Texture2D /Game/AGCMC/CharacterAndItem/Codex/Assets/T_Codex_ItemSelected_Background.T_Codex_ItemSelected_Background'),
    named('StaticMesh /Game/AGCMC/OreAndGem/Meshes/Cuts/SM_Cut_RoundBrilliant.SM_Cut_RoundBrilliant'),
    named('Image /Game/AGCMC/OreAndGem/Adornment/Widgets/WBP_CompMaterialButton.WBP_CompMaterialButton_C:WidgetTree.Image_Icon'),
    named('NamedSlot /Game/AGCMC/UIMisc/WBPs/WBP_MineralCatalogRowBase.WBP_MineralCatalogRowBase_C:WidgetTree.Slot_BeforeColor'),
    named('Material /Game/Other/Unrelated.M_Unrelated')
}
function ForEachUObject(cb) for _,o in ipairs(objects) do cb(o) end end

local d=Audit.scan()
assert(d.metadataOnly and d.mutations==0 and d.widgetInstantiation==0)
assert(d.visited==#objects)
assert(d.counts.WidgetBlueprintGeneratedClass==2)
assert(d.counts.Texture2D==1 and d.counts.StaticMesh==1 and d.counts.Material==1)
assert(#d.widgets==2 and d.summary.widgetBlueprints==2)
assert(#d.widgetTreeNodes==2 and #d.widgetTrees==2)
assert(d.summary.widgetTreeNodes==2 and d.widgetTreeNodeCounts.Image==1 and d.widgetTreeNodeCounts.NamedSlot==1)
assert(d.widgetTrees[1].owner:find('WBP_CompMaterialButton',1,true) or d.widgetTrees[2].owner:find('WBP_CompMaterialButton',1,true))
assert(d.widgetGroups.Adornment==1 and d.widgetGroups.Faceting==1)
assert(d.widgets[1].name=='WBP_CompMaterialButton')
assert(d.widgets[1].super=='Class /Script/UMG.UserWidget')
assert(d.widgets[1].propertyCount==2 and #d.widgets[1].properties==2)
assert(d.widgets[1].properties[1].type=='Class /Script/CoreUObject.ObjectProperty')
assert(d.widgets[1].properties[1].typeSource=='GetClass')
assert(d.widgets[1].properties[2].type=='StructProperty')
assert(d.widgets[1].properties[2].typeSource=='fullNamePrefix')
assert(d.widgets[1].functionCount==1 and #d.widgets[1].functions==1)
assert(d.widgets[1].functions[1].parameterCount==1)
assert(d.widgets[1].functions[1].parameters[1].type=='StructProperty')
assert(d.widgets[1].functions[1].parameters[1].typeSource=='fullNamePrefix')
assert(d.widgets[1].functions[1].flags==64)
assert(d.candidateCounts.Texture2D==1 and d.candidateCounts.StaticMesh==1)
assert(#d.candidates==2)
assert(d.candidates[1].group=='Codex' or d.candidates[2].group=='Codex')
assert(not d.scanError)
-- Exercise actual JSON serialization, not only the in-memory report or mocked R.write.
local encoded=C.json(d)
assert(encoded:find('"limitations":["Only objects currently loaded',1,true),'limitations must serialize as a JSON array')
assert(encoded:find('"widgetBlueprints":2',1,true),'summary missing from serialized report')
print('Native UI asset and widget metadata audit tests passed')
