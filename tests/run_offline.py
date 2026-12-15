"""Run pure Lua tests and mock the UE4SS data table interface using FModel exports.
Requires Lua 5.4 executable, or liblua5.4 (Linux). Does not launch the game.
"""
import ctypes,ctypes.util,json,os,shutil,subprocess,sys,tempfile
from pathlib import Path
root=Path(__file__).resolve().parents[1]
if len(sys.argv)!=3: raise SystemExit('Usage: python tests/run_offline.py DT_MineralMaterial.json DT_MineralModifiers.json')
mineral,modifier=[Path(x).resolve() for x in sys.argv[1:]]
def lua(v):
    if v is None:return 'nil'
    if isinstance(v,bool):return str(v).lower()
    if isinstance(v,(int,float)):return repr(v)
    if isinstance(v,str):return '"'+''.join('\\%03d'%b if b<32 or b>=127 else '\\'+chr(b) if b in (34,92) else chr(b) for b in v.encode())+'"'
    if isinstance(v,list):return '{'+','.join(lua(x) for x in v)+'}'
    return '{'+','.join('['+lua(k)+']='+lua(x) for k,x in v.items() if x is not None)+'}'
def run(path):
    exe=shutil.which('lua5.4') or shutil.which('lua')
    if exe: subprocess.run([exe,str(path)],check=True);return
    name=ctypes.util.find_library('lua5.4')
    if not name: raise SystemExit('Install Lua 5.4 to run offline tests')
    lib=ctypes.CDLL(name); lib.luaL_newstate.restype=ctypes.c_void_p
    for f in ['luaL_openlibs','lua_close']: getattr(lib,f).argtypes=[ctypes.c_void_p]
    lib.luaL_loadfilex.argtypes=[ctypes.c_void_p,ctypes.c_char_p,ctypes.c_char_p];lib.luaL_loadfilex.restype=ctypes.c_int
    lib.lua_pcallk.argtypes=[ctypes.c_void_p,ctypes.c_int,ctypes.c_int,ctypes.c_int,ctypes.c_longlong,ctypes.c_void_p];lib.lua_pcallk.restype=ctypes.c_int
    lib.lua_tolstring.argtypes=[ctypes.c_void_p,ctypes.c_int,ctypes.c_void_p];lib.lua_tolstring.restype=ctypes.c_char_p
    L=lib.luaL_newstate(); lib.luaL_openlibs(L)
    try:
        if lib.luaL_loadfilex(L,os.fsencode(path),None) or lib.lua_pcallk(L,0,0,0,0,None):raise RuntimeError(lib.lua_tolstring(L,-1,None).decode(errors='replace'))
    finally:lib.lua_close(L)
with tempfile.TemporaryDirectory() as td:
    td=Path(td); out=td/'runtime.json'; test=td/'test.lua'
    scripts=root/'AbyssalEnhanced/Scripts'
    text='package.path='+lua(str(scripts/'?.lua')+';')+'..package.path\n'
    text+='dofile('+lua(str(root/'tests/test_core.lua'))+')\n'
    # Compile all modules, then mock the startup and console paths without Unreal.
    text+='for _,f in ipairs({"main.lua","ale_ui.lua","ale_runtime.lua","ale_core.lua"}) do assert(loadfile('+lua(str(scripts)+'/')+'..f)) end\n'
    for name,path in [('minerals',mineral),('modifiers',modifier)]: text+='local '+name+'='+lua(json.loads(path.read_text(encoding='utf-8-sig'))[0]['Rows'])+'\n'
    text+='''
local function dt(rows)
    local n=0; for _ in pairs(rows) do n=n+1 end
    return setmetatable({IsValid=function() return true end,ForEachRow=function(_,cb) for k,v in pairs(rows) do cb(k,v) end end},{__len=function() return n end})
end
function StaticFindObject(path) if path:find('DT_MineralMaterial',1,true) then return dt(minerals) elseif path:find('DT_MineralModifiers',1,true) then return dt(modifiers) end end
local C=require('ale_core'); local R=require('ale_runtime'); local data=R.catalogue()
assert(#data.minerals==163 and #data.modifiers==86 and data.diagnostics.visible==156 and data.diagnostics.gems==106)
assert(#data.diagnostics.rowErrors==0 and #data.diagnostics.modifierErrors==0 and #data.diagnostics.missingRequiredFields==0)
local commands={}; function RegisterConsoleCommandHandler(name,fn) commands[name]=fn end
Key={F6=117,F7=118,F8=119,F9=120}; ModifierKey={CONTROL=17}; function RegisterKeyBind(...) end
function ExecuteInGameThread(fn) fn() end
function RegisterLoadMapPreHook(fn) end
'''
    text+='local f=assert(io.open('+lua(str(out))+',"wb")); f:write(C.json(data)); f:close()\n'
    text+='dofile('+lua(str(scripts/'main.lua'))+')\n'
    text+='''assert(commands.ale_status and commands.ale_find and commands.ale_info and commands.ale_ui)
local output={}; local device={Log=function(_,s) output[#output+1]=s end}
assert(commands.ale_find('',{'Amethyst'},device)); assert(output[#output]:find('Amethyst',1,true))
assert(commands.ale_info('',{'Amethyst'},device)); assert(output[#output]:find('Citrine',1,true))
print('Mock UE4SS catalogue and command tests passed')
'''
    test.write_text(text,encoding='utf-8');run(test)
    subprocess.run([sys.executable,str(root/'tools/validate_export.py'),str(out),str(mineral),str(modifier)],check=True)
