local R=require('ale_runtime')
local function object(name,cn)
    return {GetFullName=function() return name end,IsValid=function() return true end,
        GetClass=function() return {GetFullName=function() return cn end,IsValid=function() return true end} end,
        ForEachProperty=function(_,cb) cb({GetFullName=function() return 'IntProperty example:Value' end}) end,
        ForEachFunction=function(_,cb) cb({GetFullName=function() return 'Function example:Read' end,
            ForEachProperty=function(_,cb2) cb2({GetFullName=function() return 'IntProperty example:ReturnValue' end}) end,
            GetFunctionFlags=function() return 0 end}) end}
end
function ForEachUObject(cb)
    for i=1,2500 do cb(object('Function /Script/GCMC.RequestThing:F'..i)) end
    cb(object('Class /Script/GCMC.RequestManager'))
    for i=1,20 do cb(object('RequestManager /Game/AGCMC/Maps/Workshop.Workshop:PersistentLevel.RequestManager_'..i,'Class /Script/GCMC.RequestManager')) end
    cb(object('InventoryManager /Engine/Transient.GameInstance.InventoryManager','Class /Script/GCMC.InventoryManager'))
    cb(object('PDA_MineralHunterConfig /Game/AGCMC/DA_MineralHunterConfig.DA_MineralHunterConfig','Class /Script/GCMC.PDA_MineralHunterConfig'))
    cb(object('RequestManager /Script/GCMC.Default__RequestManager','Class /Script/GCMC.RequestManager'))
end
local d=R.discover()
assert(d.visited==2524 and #d.classes==1 and #d.instances==9 and #d.assets==1)
assert(d.groups.requests.dropped.instances==12 and d.possiblyTruncated)
assert(#d.classes[1].signatures==1 and #d.classes[1].signatures[1].parameters==1)
print('Discovery crowd-out and signature tests passed')
