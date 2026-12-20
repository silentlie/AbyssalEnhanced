-- Exercise real production modules with a strict, synthetic Unreal boundary.
local C=require('ale_core')
local commands,keys,logs={},{},{}
local realPrint=print
function print(s)
    logs[#logs+1]=tostring(s)
    realPrint(s)
end
local function checkErrors()
    for _,s in ipairs(logs) do
        assert(not s:find('[AbyssalEnhanced] ERROR:',1,true),s)
    end
end
function RegisterConsoleCommandHandler(name,fn)
    assert(type(name)=='string' and type(fn)=='function' and not commands[name])
    commands[name]=fn
end
Key={F1=112,F2=113,F3=114,F4=115,F5=116,F6=117,F7=118,F8=119,F9=120}
ModifierKey={CONTROL=17}
function RegisterKeyBind(k,mods,fn)
    assert(type(k)=='number','invalid key')
    local label=tostring(k)
    if fn then
        assert(#mods==1 and mods[1]==ModifierKey.CONTROL)
        label='Ctrl+'..label
    else fn=mods end
    assert(type(fn)=='function' and not keys[label],'invalid or duplicate key '..label)
    keys[label]=fn
end
function ExecuteInGameThread(fn) fn() end
local preMap
function RegisterLoadMapPreHook(fn) preMap=fn end
local reads=0
local function mineral(name,rank,hidden)
    return {MaterialIndex=rank,MineralName=name,GemRank=rank,bHideInCodex=hidden,
        Hardness=4,Toughness=1,Price=0.1,OreAsMaterial='/Game/Material_Crystal.0',
        PhysicalMultiplier=1,AcidMultiplier=0.5,HeatStages={},CrystalHabits={}}
end
local rows={Amethyst=mineral('Amethyst',1,false),Citrine=mineral('Citrine',2,false),
    Hidden=mineral('Hidden',3,true)}
local function dt(t)
    local n=0; for _ in pairs(t) do n=n+1 end
    return setmetatable({IsValid=function() return true end,
        ForEachRow=function(_,cb) for id,row in pairs(t) do cb(id,row) end end},
        {__len=function() return n end})
end
local function obj(name,fields)
    fields=fields or {}
    fields.IsValid=function() return true end
    fields.GetFullName=function() return name end
    return fields
end
local pc=obj('Mock player controller')
local screen,lastText
local widget=obj('Mock UserWidget',{
    IsInViewport=function() return screen==true end,
    AddToViewport=function() screen=true end,
    RemoveFromParent=function() screen=false end,
    SetVisibility=function() end
})
local slot=obj('Mock Canvas slot',{SetAnchors=function() end,SetPosition=function() end,SetSize=function() end})
local classes={}
for _,n in ipairs({'UserWidget','WidgetTree','CanvasPanel','Border','TextBlock'}) do
    classes['/Script/UMG.'..n]=obj(n)
end
local lib=obj('Mock WidgetBlueprintLibrary',{Create=function() return widget end})
function StaticFindObject(path)
    reads=reads+1
    if path:find('DT_MineralMaterial',1,true) then return dt(rows) end
    if path:find('DT_MineralModifiers',1,true) then return dt({}) end
    if path=='/Script/UMG.Default__WidgetBlueprintLibrary' then return lib end
    return classes[path]
end
function StaticConstructObject(class)
    local n=class:GetFullName()
    if n=='WidgetTree' then return obj(n) end
    if n=='CanvasPanel' then return obj(n,{AddChildToCanvas=function() return slot end}) end
    if n=='Border' then return obj(n,{SetBrushColor=function() end,SetPadding=function() end,
        SetContent=function() end,SetClipping=function() end}) end
    if n=='TextBlock' then return obj(n,{Font={Size=24},SetText=function(_,s) lastText=s end,
        SetAutoWrapText=function() end,SetFont=function() end,SetColorAndOpacity=function() end}) end
    error('Unexpected widget class '..n)
end
function FText(s) assert(type(s)=='string'); return s end
package.preload.UEHelpers=function() return {GetPlayerController=function() return pc end} end

local ore=obj('BPPDA_Ore_C /Game/AGCMC/Mock.Ore',{Name='Mock ore',OreIndex=1,CostPerVoxel=1,
    InitialCondition=0,GemPool={{MineralName='Amethyst',Weight=1}}})
local merchantName='PDA_IntEnt_OreMerchant_C /Game/AGCMC/Mock.Merchant'
local entry={Ore_19_039FDD7E4570C21605420C9888E2309D=ore,SpawnWeight_18_5EBE0E544271E118FDDAD286E86A483A=1}
local objects={obj('PDA_IntEnt_OreMerchant_C /Game/AGCMC/Mock.Merchant',{SOreEntry={},SupplyLines={}}),
    obj('PDA_OreSupplyLine_C /Game/AGCMC/Mock.Line',{LineName='Supply I',OwnerMerchant=merchantName,OpenLicenseLevel=1,SOreEntry={entry}}),
    obj('PDA_OreSupplyLine_C /Game/AGCMC/Mock.Locked',{LineName='Supply II',OwnerMerchant=merchantName,OpenLicenseLevel=5,SOreEntry={entry}}),
    obj('BP_MineralHunterMgr_C /Game/AGCMC/Maps/Map_Game.Map_Game:PersistentLevel.Manager',{ReadLicenseLevel=function() return 3 end})}
function ForEachUObject(cb) for _,o in ipairs(objects) do cb(o) end end
-- Mock filesystem writes only; retain real runtime conversion and source readers.
local R=require('ale_runtime')
local exports={}
R.write=function(prefix,data) exports[prefix]=data; return prefix..'.json' end
dofile('AbyssalEnhanced/Scripts/main.lua')
assert(reads==0,'game accessed during startup')
assert(preMap,'missing map cleanup hook')
for _,name in ipairs({'help','status','export','discover','sources','player','where','where_all',
    'sources_refresh','find','gems','family','info','next','prev','ui','ui_audit','close','ui_off','modmenu'}) do
    assert(commands['ale_'..name],'missing command ale_'..name)
end
local output={}
local device={Log=function(_,s) output[#output+1]=s end}
local function cmd(name,...)
    assert(commands['ale_'..name]('',{...},device)==true)
    checkErrors()
end
local function press(k,ctrl)
    local name=(ctrl and 'Ctrl+' or '')..tostring(Key[k])
    assert(keys[name],'missing key '..name)
    keys[name]()
    checkErrors()
end
local function contains(s,needle) assert(s and s:find(needle,1,true),tostring(s)..' missing '..needle) end
cmd('help')
cmd('export')
assert(#exports['runtime-minerals'].minerals==3)
assert(exports['runtime-minerals'].diagnostics.visible==2)
assert(#exports['runtime-minerals'].diagnostics.missingRequiredFields==0)
cmd('sources')
assert(#exports['runtime-sources'].lines==2)
cmd('ui_audit')
contains(output[#output],'runtime-ui-audit')
assert(exports['runtime-ui-audit'].metadataOnly and exports['runtime-ui-audit'].mutations==0)
assert(exports['runtime-ui-audit'].summary.widgetBlueprints==0)
cmd('player')
assert(exports['runtime-player'].licenseLevel==3)
cmd('find','Amethyst'); contains(output[#output],'Amethyst')
cmd('info','Amethyst'); contains(output[#output],'Details')
cmd('gems','')
press('F8'); assert(screen); contains(lastText,'> Amethyst')
press('F5'); contains(lastText,'> Citrine')
press('F4'); contains(lastText,'> Amethyst')
press('F3'); contains(lastText,'1 matches'); contains(lastText,'L1 OK')
press('F7'); contains(lastText,'1/1')
press('F2'); press('F3',true); contains(lastText,'2 matches')
press('F2'); press('F4',true); contains(lastText,'Details')
press('F2'); press('F6'); contains(lastText,'page 1/1')
press('F8'); assert(not screen)
cmd('ui'); assert(screen)
local before=reads
preMap(); assert(not screen)
press('F8'); assert(screen and reads>before,'map reset failed to invalidate catalogue')
cmd('close'); assert(not screen)
checkErrors()
realPrint('Startup, command, keyboard, mocked UMG and map lifecycle tests passed')
