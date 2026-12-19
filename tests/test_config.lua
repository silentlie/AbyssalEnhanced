local C=require('ale_core')
local Config=require('ale_config')
local p=Config.defaults()
assert(p.rememberFilters and not p.defaultLicenceOnly)
local decoded=assert(Config.decode(C.json(p)))
assert(decoded.rememberFilters and not decoded.defaultLicenceOnly)
assert(not Config.decode('{"schema":2}'))
assert(not Config.decode('{"defaultLicenceOnly":true,"rememberFilters":no,"schema":1}'))
-- Pick a writable scratch path without os.tmpname()'s drive-root trap on
-- Windows MinGW builds: prefer TMP/TEMP/TMPDIR, then os.tmpname(), then cwd.
-- Probe with 'wb' to match Config.saveTo's own write mode.
local function scratchPath()
    local candidates={}
    local dir=os.getenv('TMP') or os.getenv('TEMP') or os.getenv('TMPDIR')
    if type(dir)=='string' and dir~='' then
        if dir:sub(-1)~='/' and dir:sub(-1)~='\\' then dir=dir..'/' end
        candidates[#candidates+1]=dir..'ae-config-test-'..tostring(os.time())..'.tmp'
    end
    candidates[#candidates+1]=os.tmpname()
    candidates[#candidates+1]='ae-config-test-'..tostring(os.time())..'.tmp'
    for _,path in ipairs(candidates) do
        local f=io.open(path,'wb')
        if f then f:close(); os.remove(path); return path end
    end
    error('Config test: no writable scratch path')
end
local path=scratchPath()
os.remove(path)
assert(Config.saveTo(path,p))
p.defaultLicenceOnly=true
assert(Config.saveTo(path,p))
assert(Config.load(path).defaultLicenceOnly)
assert(not Config.load(path..'.bak').defaultLicenceOnly)
os.remove(path); os.remove(path..'.bak')
local Model=require('ale_catalogue')
local rows={{id='Amethyst',MineralName='Amethyst',GemRank=1,bHideInCodex=false,OreAsMaterial='Material_Crystal'}}
local function source() return {ores={},lines={}} end
local a=Model.new(rows,{},3,source)
a.query='ameth'; a.family='Crystal'; a.rank=1; a.selected='Amethyst'
local snapshot=Model.snapshot(a)
assert(snapshot.rows==nil and snapshot.report==nil and snapshot.licence==nil)
local b=Model.new(rows,{},4,source); Model.restore(b,snapshot)
assert(b.query=='ameth' and b.licence==4 and #Model.filter(b)==1)
Model.restore(b,{family='bad',rank=999,sort='bad'}); assert(b.family=='Crystal' and b.rank==1)
print('Config persistence, invalid schema rejection and primitive catalogue state passed')
