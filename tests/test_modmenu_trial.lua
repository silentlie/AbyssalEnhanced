local Trial=require('ale_modmenu_trial')
local Config=require('ale_config')
assert(not Trial.active())
local ok,e=Trial.open()
assert(not ok and e:find('runtime missing',1,true))
local opts,section,opened,labels,values=nil,nil,false,{},{}
local lib={}
function lib.Init(o) opts=o end
function lib.Register(s) section=s end
function lib.Set(_,id,v) values[id]=v end
function lib.SetLabel(_,id,v) labels[id]=v end
function lib.Open() assert(opts.canOpen()); opened=true end
function lib.IsOpen() return opened end
function lib.Close() opened=false end
package.preload['ModMenu.ModMenu']=function() return lib end
Key={F11=122}
assert(Trial.open()); assert(Trial.active() and opts.theme=='dark' and section.id=='ALESettings')
local controls={}; for _,item in ipairs(section.items) do if item.id then controls[item.id]=item end end
controls.remember.onChange(false); assert(not Config.get().rememberFilters)
controls.licence.onChange(true); assert(Config.get().defaultLicenceOnly)
Config.save=function() return 'mock-config.json' end
controls.save.onClick(); assert(labels.status=='Saved: mock-config.json')
Trial.close(); assert(not Trial.active() and not opts.canOpen())
controls.remember.onChange(true); assert(not Config.get().rememberFilters)
assert(Trial.open()); assert(values.remember==false and values.licence==true)
Trial.close()
assert(not Trial.open(function() return true end))
print('Optional settings adapter absent/present, shared preferences, reopen and cleanup passed')
