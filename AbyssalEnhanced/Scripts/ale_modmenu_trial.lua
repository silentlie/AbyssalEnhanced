-- Optional ModMenu settings adapter. Main application never requires the library.
local C=require('ale_core')
local Config=require('ale_config')
local M={}
local lib,initialised,armed,blocked
local section='ALESettings'
local function log(s) print('[AbyssalEnhanced] ModMenu: '..tostring(s)..'\n') end
local function requireAPI()
    if lib then return lib end
    local ok,m=pcall(require,'ModMenu.ModMenu')
    assert(ok and type(m)=='table','Optional ModMenu v1.4.0 runtime missing or failed to load: '..tostring(m))
    for _,k in ipairs({'Init','Register','Set','SetLabel','Open','Close','IsOpen'}) do
        assert(type(m[k])=='function','Unsupported ModMenu API: '..k)
    end
    lib=m; return m
end
function M.active() return lib~=nil and C.try(function() return lib.IsOpen() end)==true end
function M.close()
    armed=false
    if lib then
        local ok,e=pcall(lib.Close)
        if not ok then log('Close failed: '..tostring(e)); return false end
    end
    return true
end
local function safe(fn)
    return function(...)
        if not armed or not M.active() then return end
        local ok,e=pcall(fn,...); if not ok then log('Callback failed: '..tostring(e)) end
    end
end
function M.open(isBlocked)
    if M.active() then return M.close() end
    local ok,e=pcall(function()
        local m=requireAPI()
        blocked=isBlocked; armed=true
        if not initialised then
            m.Init({title='Abyssal Enhanced | Settings',instanceId='ALEModMenuTrial',key=Key.F11,keyHint='F11',
                dock='right',widthFrac=0.40,theme='dark',ignoreLook=true,canOpen=function()
                    return armed==true and not (blocked and blocked()),'Use ale_modmenu with game menus closed'
                end})
            initialised=true
        end
        local c=Config.get()
        m.Register({id=section,title='UI preferences',items={
            {type='checkbox',id='remember',label='Remember filters during session',default=c.rememberFilters,
                onChange=safe(function(v) Config.set('rememberFilters',v==true) end)},
            {type='checkbox',id='licence',label='Default to licence candidates',default=c.defaultLicenceOnly,
                onChange=safe(function(v) Config.set('defaultLicenceOnly',v==true) end)},
            {type='button',id='save',label='Save preferences',onClick=safe(function()
                local p,err=Config.save(); m.SetLabel(section,'status',p and ('Saved: '..p) or ('Save failed: '..tostring(err)))
            end)},
            {type='label',id='status',label='Preferences apply on next F1 open. No gameplay automation.'}
        }})
        m.Set(section,'remember',c.rememberFilters); m.Set(section,'licence',c.defaultLicenceOnly)
        m.Open()
    end)
    if not ok then M.close(); return false,e end
    log('Settings open requested; F11 toggles, F1/F8 return to primary UI')
    return true
end
return M
