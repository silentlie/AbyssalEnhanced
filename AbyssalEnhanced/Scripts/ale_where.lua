-- Pure Lua: join observed positive-weight mineral pools to supply definitions.
-- No assumed spawn formula, live stock, reputation or purchase actions.
local C=require('ale_core')
local M={}
local function short(s)
    if type(s)~='string' then return '?' end
    return s:match('([^/]+)%.[^%.]+$') or s
end
local function index(report,requested)
    local out={}
    for _,ore in ipairs(report.ores or {}) do
        local found={}
        local function pool(rows,label)
            for _,r in ipairs(rows or {}) do
                local id=r.MineralName
                if requested[id] and type(r.Weight)=='number' and r.Weight>0 then
                    local labels=found[id] or {}; found[id]=labels; labels[label]=true
                end
            end
        end
        local c=ore.composition or {}
        for k,v in pairs(c.pools or {}) do pool(v,k) end
        for _,s in ipairs(c.SDFGemConfigs or {}) do
            for _,k in ipairs({'localConfig','externalConfig'}) do
                local cfg=s[k]
                if cfg and (cfg.SpawnChance==nil or cfg.SpawnChance>0) then
                    pool(cfg.MineralPool,k=='localConfig' and 'SDF local' or 'SDF external')
                end
            end
        end
        out[ore.asset]={ore=ore,found=found}
    end
    return out
end
function M.find(report,minerals,licence,all)
    local requested={}
    for _,r in ipairs(minerals) do requested[r.id]=C.name(r) end
    local ores=index(report,requested)
    local results={}
    local seen={}
    local function add(owner,line,level,entry,kind)
        local x=entry.Ore and ores[entry.Ore]
        if not x or type(entry.SpawnWeight)~='number' or entry.SpawnWeight<=0 then return end
        local eligible=type(licence)=='number' and type(level)=='number' and level<=licence
        if not all and (kind~='line' or not eligible) then return end
        for id,labels in pairs(x.found) do
            local key=table.concat({id,owner or '',line.asset or '',tostring(entry.index),entry.Ore,kind},'|')
            if not seen[key] then
                seen[key]=true
                local tags={}; for label in pairs(labels) do tags[#tags+1]=label end; table.sort(tags)
                results[#results+1]={id=id,mineral=requested[id],ore=x.ore.Name,oreAsset=entry.Ore,
                    owner=owner,line=line.LineName,lineAsset=line.asset,level=level,kind=kind,
                    eligible=eligible,licenceKnown=type(licence)=='number',weight=entry.SpawnWeight,baseCost=x.ore.CostPerVoxel,
                    pool=table.concat(tags,', '),repLow=entry.SumReputationLow,repHigh=entry.SumReputationHigh}
            end
        end
    end
    for _,line in ipairs(report.lines or {}) do
        for _,e in ipairs(line.entries or {}) do add(line.OwnerMerchant,line,line.OpenLicenseLevel,e,'line') end
    end
    if all then
        for _,m in ipairs(report.merchants or {}) do
            -- OB/recording definitions are not normal merchant routes.
            if not (m.asset or ''):find('/OB_',1,true) and not (m.asset or ''):find('/OB/',1,true) then
                for _,e in ipairs(m.entries or {}) do add(m.asset,m,nil,e,'direct') end
            end
        end
    end
    table.sort(results,function(a,b)
        if a.eligible~=b.eligible then return a.eligible end
        if (a.level or math.huge)~=(b.level or math.huge) then return (a.level or math.huge)<(b.level or math.huge) end
        if a.mineral~=b.mineral then return a.mineral<b.mineral end
        local ak=table.concat({a.owner or '',a.lineAsset or '',a.oreAsset,a.pool},'|')
        local bk=table.concat({b.owner or '',b.lineAsset or '',b.oreAsset,b.pool},'|')
        return ak<bk
    end)
    return results
end
function M.line(r)
    local gate=r.kind=='direct' and 'Direct / licence unknown' or
        ('L'..tostring(r.level or '?')..(r.eligible and ' within licence' or ' not verified'))
    local ore=r.ore
    if not ore or ore=='' or ore=='Gem name placeholder' then ore=short(r.oreAsset) end
    return string.format('%s | %s | %s\n%s / %s | %s\nPool: %s',r.mineral,ore,gate,short(r.owner),r.line or 'Direct',short(r.oreAsset),r.pool)
end
-- Display-only translations; retain raw asset IDs in the underlying result/export.
local merchants={
    ['OreMerchant_水晶商人']='Crystal Merchant',
    ['OreMerchant_考古学者']='Archaeologist',
    ['OreMerchant_集市商人']='Market Merchant',
    ['OreMerchant_矿工代表']='Miners Representative',
    ['OreMerchant_玉石与颜料商人']='Jade & Pigment Merchant',
    ['OreMerchant_神秘商人']='Mystery Merchant',
    ['OreMerchant_赌石商人']='Gambling Stone Merchant',
    ['OreMerchant_宝石饲育者']='Gem Breeder',
    ['OreMerchant_矿权继承人']='Mining Rights Heir',
    ['OreMerchant_特许供货代表']='Licensed Supply Representative',
    ['OreMerchant_信鼠训练师']='Rat Trainer',
    ['OreMerchant_侵入体清除工头']='Intrusion Removal Foreman',
    ['OreMerchant_清垢工']='Scale Cleaner',
    ['OreMerchant_俱乐部供货人']='Club Supplier',
    ['OreMerchant_通气管样本中间人']='Vent Sample Broker'
}
local oreKinds={
    ['晶洞']='Geode',['晶洞_考古']='Archaeology Geode',
    ['小粒']='Small Gem Ore',['小粒_考古']='Archaeology Small Gem Ore',
    ['小粒_神秘']='Mystery Small Gem Ore',
    ['贵金属']='Precious Metal Ore',['类玉']='Jade-like Ore',
    ['类玉_考古']='Archaeology Jade-like Ore',['绿碧玺']='Verdelite Ore',
    ['绿碧玺_考古']='Archaeology Verdelite Ore',['榴石']='Garnet Ore',
    ['颜料矿石']='Pigment Ore',['赌石']='Gambling Stone',
    ['侵入体拆除料']='Intrusion Demolition Ore',['地基拆除料']='Foundation Demolition Ore',['侵入体硬壳料']='Intrusion Shell Ore'
}
function M.oreLabel(r)
    local asset=short(r.oreAsset)
    local rank,kind=asset:match('^Ore_R(%d+)_(.+)$')
    if rank and oreKinds[kind] then return 'R'..rank..' '..oreKinds[kind] end
    if r.ore and r.ore~='' and r.ore~='Gem name placeholder' and not r.ore:find('[\128-\255]') then
        return r.ore..(rank and (' (R'..rank..')') or '')
    end
    return asset
end
function M.merchantLabel(asset)
    local owner=short(asset)
    return merchants[owner] or owner
end
function M.compact(r)
    local owner=short(r.owner)
    local gate=r.kind=='direct' and 'Direct / licence ?' or
        (r.eligible and ('L'..tostring(r.level)..' OK') or (r.licenceKnown and type(r.level)=='number' and ('Requires licence '..r.level) or ('L'..tostring(r.level or '?')..' / eligibility unknown')))
    local line=(r.line or 'Direct'):gsub('Supply Line ','Supply ')
    return string.format('%s | %s | %s\n  %s / %s',r.mineral,M.oreLabel(r),gate,merchants[owner] or owner,line)
end
function M.sourceDetail(r)
    local function raw(v) return v==nil and '?' or tostring(v) end
    return M.compact(r)..'\n  Pool: '..raw(r.pool)..'\n  Raw entry weight: '..raw(r.weight)..
        ' | cost/voxel: '..raw(r.baseCost)..'\n  Reputation range: '..raw(r.repLow)..' to '..raw(r.repHigh)
end
return M
