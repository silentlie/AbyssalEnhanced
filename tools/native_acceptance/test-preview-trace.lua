local C=require('ale_core')
local function obj(name,fields)
    fields=fields or {}
    fields.GetFullName=function() return name end
    fields.IsValid=function() return true end
    return setmetatable({}, {__index=fields,__newindex=function() error('Game-owned object mutated') end})
end
local rt=obj('TextureRenderTarget2D /Game/AGCMC/UIMisc/Material/RT_ShowItem.RT_ShowItem')
local wrong=obj('TextureRenderTarget2D /Game/Other/RT_ShowItem.RT_ShowItem')
local material=obj('Material /Game/AGCMC/UIMisc/Material/M_ItemShow.M_ItemShow')
local plain=obj('MaterialInstanceConstant /Game/AGCMC/UIMisc/Material/MI_ItemShow_Plain.MI_ItemShow_Plain',
    {Parent=material,TextureParameterValues={{ParameterInfo={Name='Preview'},ParameterValue=rt}}})
local actor=obj('BP_ItemShow_C /Game/Map.Map:PersistentLevel.BP_ItemShow_C_0')
local capture=obj('SceneCaptureComponent2D /Game/Map.Map:PersistentLevel.BP_ItemShow_C_0.Capture',
    {TextureTarget=rt,GetOuter=function() return actor end})
local unrelated=obj('SceneCaptureComponent2D /Game/Map.Map:PersistentLevel.Unrelated.Capture',{TextureTarget=wrong})
local consumer=obj('Image /Game/Map.Map:WidgetTree.Image_ItemShow',{Brush={ResourceObject=plain}})
local unrelatedImage=obj('Image /Game/Map.Map:WidgetTree.Image_Random',{Brush={ResourceObject=plain}})
local function enumerate(cb)
    for _,v in ipairs({rt,wrong,material,plain,actor,capture,unrelated,consumer,unrelatedImage}) do cb(v) end
end
local ok,Trace=pcall(require,'ale_ci_preview_trace')
assert(ok,'Missing preview trace module: '..tostring(Trace))
local report,refs=Trace.scan(enumerate)
assert(report.visited==9 and report.metadataOnly==true)
assert(#report.producers==1,'Unrelated capture must not be a producer')
assert(report.producers[1].target==rt:GetFullName() and report.producers[1].owner==actor:GetFullName())
assert(#report.consumers==1 and report.consumers[1].brushResource==plain:GetFullName())
assert(report.assets.plain.parent==material:GetFullName())
assert(report.assets.plain.textureParameters[1].resource==rt:GetFullName())
assert(refs.target==rt and refs.plain==plain)
assert(report.assets.target.name==rt:GetFullName())
assert(report.assets.codex==nil,'Absent asset cannot be invented')
assert(C.json(report):find('"producers":%['),'Report must be serializable')
-- Missing resources are explicit, not a successful producer/consumer link.
local empty=Trace.scan(function(cb) cb(wrong); cb(unrelated) end)
assert(#empty.producers==0 and #empty.consumers==0 and empty.assets.target==nil)
local mid=obj('MaterialInstanceDynamic /Engine/Transient.MID',{Parent=plain})
local function image(visible)
    return obj('Image /Engine/Transient.WBP_CharacterPage_Inventory_1.WidgetTree.Image_ItemShow',
        {Brush={ResourceObject=mid},IsVisible=function() return visible end})
end
local live,links=Trace.scan(function(cb) cb(image(true)) end)
assert(links.dynamic==mid and live.assets.dynamic.parent==plain:GetFullName())
local hidden,unused=Trace.scan(function(cb) cb(image(false)) end)
assert(not unused.dynamic and not hidden.assets.dynamic)
print('PASS native preview trace exact links, absent resources, and read-only behavior')
