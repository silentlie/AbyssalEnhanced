-- Local UI preferences only. No save-game, asset, or game-state writes.
local C=require('ale_core')
local M={}
local roots={'Mods/AbyssalEnhanced/output/','ue4ss/Mods/AbyssalEnhanced/output/','GCMC/Binaries/Win64/ue4ss/Mods/AbyssalEnhanced/output/'}
local current,chosenPath
function M.defaults() return {schema=1,rememberFilters=true,defaultLicenceOnly=false} end
function M.decode(raw)
    if type(raw)~='string' or #raw>4096 then return nil,'Invalid preferences size' end
    -- Strict, generated schema; allow whitespace, reject unexpected fields and values.
    local a,b=raw:match('^%s*{%s*"defaultLicenceOnly"%s*:%s*(%a+)%s*,%s*"rememberFilters"%s*:%s*(%a+)%s*,%s*"schema"%s*:%s*1%s*}%s*$')
    if (a~='true' and a~='false') or (b~='true' and b~='false') then return nil,'Unsupported preferences schema' end
    return {schema=1,defaultLicenceOnly=a=='true',rememberFilters=b=='true'}
end
function M.load(path)
    local f=io.open(path,'rb')
    if not f then return nil,'Preferences file unavailable' end
    local raw=f:read(4097); f:close()
    return M.decode(raw)
end
function M.get()
    if current then return current end
    current=M.defaults()
    for _,root in ipairs(roots) do
        local path=root..'ui-config.json'
        local f=io.open(path,'rb')
        if f then
            f:close(); chosenPath=path
            local data,e=M.load(path)
            if data then current=data else print('[AbyssalEnhanced] Preferences: '..tostring(e)..'; using defaults\n') end
            break
        end
    end
    return current
end
function M.set(key,value)
    assert(key=='rememberFilters' or key=='defaultLicenceOnly','Unknown preference')
    assert(type(value)=='boolean','Expected boolean preference')
    M.get()[key]=value
end
function M.saveTo(path,data)
    local contents=C.json(data)..'\n'
    if not M.decode(contents) then return nil,'Invalid preferences' end
    local tmp=path..'.tmp'
    local f,e=io.open(tmp,'wb'); if not f then return nil,e end
    local ok,err=f:write(contents); local closed,ce=f:close()
    if not ok or not closed then os.remove(tmp); return nil,err or ce end
    -- Windows cannot always replace a destination with rename. Preserve the old
    -- file in a backup before installing the temporary file.
    local old=io.open(path,'rb')
    if old then
        old:close()
        os.remove(path..'.bak')
        local moved,why=os.rename(path,path..'.bak')
        if not moved then os.remove(tmp); return nil,why end
    end
    local moved,why=os.rename(tmp,path)
    if not moved then
        if old then os.rename(path..'.bak',path) end
        os.remove(tmp); return nil,why
    end
    return path
end
function M.save()
    local data=M.get()
    if chosenPath then return M.saveTo(chosenPath,data) end
    local err
    for _,root in ipairs(roots) do
        local path,e=M.saveTo(root..'ui-config.json',data)
        if path then chosenPath=path; return path end
        err=e
    end
    return nil,err or 'Output directory unavailable'
end
return M
