-- Trusted discovery-state reader: schema, provenance and budget validation,
-- truncation honesty, relay-only-recorded-fields contract and JSON refusal on
-- untrusted reports. Synthetic schema-2 fixtures; no game runtime.
local C=require('ale_core')
local T=require('ale_trusted')

local GROUPS={'requests','merchant','inventory','player','processing','ui'}
local BUCKETS={'classes','instances','assets','structs','enums'}

local function newReport()
    local r={schema=2,source='loaded metadata only; no gameplay property values',visited=42,
        groups={},classes=C.array(),instances=C.array(),assets=C.array(),structs=C.array(),enums=C.array(),
        limitsPerGroup={classes=160,instances=240,assets=240,structs=160,enums=100},
        samplesPerInstanceClass=8,possiblyTruncated=false}
    for _,g in ipairs(GROUPS) do r.groups[g]={seen={},recorded={},dropped={}} end
    return r
end

-- Append an item and bump the per-group counters exactly as discovery does.
local function put(r,bucket,g,item)
    r[bucket][#r[bucket]+1]=item
    local st=r.groups[g]
    st.seen[bucket]=(st.seen[bucket] or 0)+1
    st.recorded[bucket]=(st.recorded[bucket] or 0)+1
end

-- Drop n entries: seen and dropped move, recorded does not.
local function drop(r,g,bucket,n)
    local st=r.groups[g]
    st.seen[bucket]=(st.seen[bucket] or 0)+n
    st.dropped[bucket]=(st.dropped[bucket] or 0)+n
    r.possiblyTruncated=true
end

local function goodReport()
    local r=newReport()
    put(r,'classes','requests',{name='Class /Script/GCMC.RequestManager',group='requests',properties=C.array(),functions=C.array(),signatures=C.array()})
    put(r,'structs','processing',{name='UserDefinedStruct /Script/GCMC.FMineralRow',group='processing',properties=C.array(),functions=C.array()})
    put(r,'enums','processing',{name='Enum /Script/GCMC.HeatType',group='processing'})
    put(r,'instances','merchant',{name='StaticMeshActor /Game/AGCMC/Workshop PersistentLevel.Mesh01',class='/Script/GCMC.StaticMeshActor',context='level',group='merchant'})
    put(r,'assets','inventory',{name='Texture2D /Game/AGCMC/Items/T_Amethyst',class='/Script/GCMC.Texture2D',context='asset',group='inventory'})
    return r
end

-- A good report is trusted and serializes to real JSON arrays.
local v=T.read(goodReport())
assert(v.ok and v.verdict=='trusted')
assert(#v.items==5 and #v.rejected==0 and #v.reasons==0 and v.counts.truncated==0 and v.possiblyTruncated==false)
local s=T.json(goodReport())
assert(s and s:find('"classes":%[') and s:find('"instances":%[') and s:find('"possiblyTruncated":false'))

-- Structural violations refuse everything.
local r1=goodReport(); r1.schema=1
local v1=T.read(r1)
assert(not v1.ok and v1.verdict=='untrusted' and #v1.reasons>=1 and #v1.items==0)
assert(T.json(r1)==nil)
local _,je=T.json(r1); assert(je:find('untrusted'))
local r2=goodReport(); r2.groups.ui=nil
local v2=T.read(r2)
assert(not v2.ok and v2.verdict=='untrusted' and #v2.reasons>=1)
local v3=T.read(nil)
assert(not v3.ok and v3.verdict=='untrusted' and v3.reasons[1]=='missing report')
assert(T.items(nil)==nil)
local _,tie=T.items(nil); assert(tie=='untrusted')

-- Unprovenanced items are rejected with a reason, never relayed.
local r4=goodReport()
put(r4,'classes','requests',{name='Class /Script/EvilMod.Journalist',group='requests',properties=C.array(),functions=C.array()})
local v4=T.read(r4)
assert(v4.ok and v4.verdict=='partial' and #v4.rejected==1 and v4.rejected[1].reason=='unprovenanced')
local relayed=false
for _,it in ipairs(v4.items) do if it.name=='Class /Script/EvilMod.Journalist' then relayed=true end end
assert(not relayed and #v4.items==5)

-- Budget lies refuse everything.
local r5=goodReport(); r5.groups.requests.recorded.classes=5
local v5=T.read(r5)
assert(not v5.ok and v5.verdict=='untrusted')
local r6=goodReport(); r6.groups.merchant.seen.instances=9
local v6=T.read(r6)
assert(not v6.ok and v6.verdict=='untrusted')
local r7=goodReport(); r7.limitsPerGroup.classes=0
local v7=T.read(r7)
assert(not v7.ok and v7.verdict=='untrusted')

-- Truncation honesty: dropped entries with an honest flag degrade to partial.
local r8=goodReport(); drop(r8,'merchant','instances',3)
local v8=T.read(r8)
assert(v8.ok and v8.verdict=='partial' and v8.possiblyTruncated==true)
-- A dropped counter with possiblyTruncated=false is a lie: refuse.
local r9=goodReport(); r9.groups.merchant.dropped.instances=2; r9.groups.merchant.seen.instances=3
local v9=T.read(r9)
assert(not v9.ok and v9.verdict=='untrusted')

-- Item shape lies are rejected per item, not report-wide.
local r10=goodReport()
for _,it in ipairs(r10.instances) do it.context='asset' end
local v10=T.read(r10)
assert(v10.ok and v10.verdict=='partial' and #v10.rejected==1 and v10.rejected[1].reason=='context_mismatch')
local r11=goodReport()
r11.classes[1].name='Enum /Script/GCMC.Wrong'
local v11=T.read(r11)
assert(v11.ok and v11.verdict=='partial' and #v11.rejected==1 and v11.rejected[1].reason=='bucket_mismatch')

-- Truncation flags on recorded items are relayed and degrade the verdict.
local r12=goodReport(); r12.classes[1].propertyTruncated=true
local v12=T.read(r12)
assert(v12.counts.truncated==1 and v12.verdict=='partial')
local found=false
for _,it in ipairs(v12.items) do if it.name=='Class /Script/GCMC.RequestManager' and it.truncated==true then found=true end end
assert(found)

-- Plain tables (decoded snapshot shape) validate and normalize to real arrays.
local plain={schema=2,source='loaded metadata only; no gameplay property values',visited=1,
    groups={requests={seen={classes=1},recorded={classes=1},dropped={}},merchant={seen={},recorded={},dropped={}},inventory={seen={},recorded={},dropped={}},player={seen={},recorded={},dropped={}},processing={seen={},recorded={},dropped={}},ui={seen={},recorded={},dropped={}}},
    classes={{name='Class /Script/GCMC.RequestManager',group='requests'}},
    instances={},assets={},structs={},enums={},
    limitsPerGroup={classes=160,instances=240,assets=240,structs=160,enums=100},
    samplesPerInstanceClass=8,possiblyTruncated=false}
local v13=T.read(plain)
assert(v13.ok and v13.verdict=='trusted' and #v13.items==1)
local sj=T.json(plain)
assert(sj and sj:find('"classes":%[{'))

-- Reading never mutates the report and never synthesizes fields.
local r14=goodReport()
local before=#r14.classes
local v14=T.read(r14)
assert(#r14.classes==before and v14.items~=r14.classes)
local it=v14.items[1]
assert(it.name and it.group and it.price==nil and it.probability==nil and it.eligible==nil)
local instFound=false
for _,x in ipairs(v14.items) do if x.context=='level' and x.class=='/Script/GCMC.StaticMeshActor' then instFound=true end end
assert(instFound)

print('Trusted discovery reader provenance, budget and refusal tests passed')