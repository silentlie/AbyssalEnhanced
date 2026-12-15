local Trial=require('ale_modmenu_trial')
assert(not Trial.active())
local rows={{id='Amethyst',MineralName='Amethyst',GemRank=1,bHideInCodex=false,OreAsMaterial='Material_Crystal'},
{id='Ruby',MineralName='Ruby',GemRank=4,bHideInCodex=false,OreAsMaterial='Material_Corundum'}}
local function sources() return {ores={},lines={}} end
local ok,e=Trial.open(rows,{},3,sources)
assert(not ok and e:find('runtime missing',1,true))
local opts,section,opened,labels,values,choices=nil,nil,false,{},{},{}
local lib={}
function lib.Init(o) opts=o end
function lib.Register(s) section=s end
function lib.Get(_,id) return values[id] end
function lib.Set(_,id,v) values[id]=v end
function lib.SetLabel(_,id,v) labels[id]=v end
function lib.SetOptions(_,id,a,v) choices[id]=a; values[id]=v end
function lib.Open() assert(opts.canOpen()); opened=true end
function lib.IsOpen() return opened end
function lib.Close() opened=false end
package.preload['ModMenu.ModMenu']=function() return lib end
Key={F11=122}
assert(Trial.open(rows,{},3,sources)); assert(Trial.active() and opts.theme=='dark' and #choices.gem==2)
local controls={}; for _,item in ipairs(section.items) do if item.id then controls[item.id]=item end end
controls.query.onChange('ruby')
assert(#choices.gem==1 and choices.gem[1].value=='Ruby' and values.gem=='Ruby')
assert(labels.details:find('Ruby',1,true))
controls.rank.onChange('1'); assert(#choices.gem==0 and values.gem==false)
Trial.close(); assert(not Trial.active() and not opts.canOpen())
controls.query.onChange('amethyst') -- stale callback must be inert
assert(#choices.gem==0)
assert(Trial.open(rows,{},3,sources)); assert(#choices.gem==2 and values.query=='')
Trial.close()
local ok2=Trial.open(rows,{},3,sources,function() return true end)
assert(not ok2 and not Trial.active())
print('Optional ModMenu absent/present, filters, reopen, blocked open and cleanup tests passed')
