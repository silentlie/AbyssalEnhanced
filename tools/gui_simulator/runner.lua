-- Line protocol used solely by the local Python simulator.
local C=require('ale_core')
local mock=require('sim_umg')
local fixtures=require('sim_fixtures')
fixtures.install()
local UI=require('ale_interactive')
local function open()
    local ok,e=UI.open(fixtures.rows,fixtures.mods,3,fixtures.sources)
    assert(ok,e)
end
open()
for line in io.lines() do
    local ok,e=pcall(function()
        if line=='snapshot' then return
        elseif line=='open' then open()
        elseif line=='close' then assert(UI.close())
        else
            local action,id,value=line:match('^(%a+) (%d+) ?(.*)$')
            assert(action and id,'invalid command')
            if action=='text' then
                assert(#value%2==0 and not value:find('[^%x]'),'invalid text encoding')
                value=value:gsub('%x%x',function(h) return string.char(tonumber(h,16)) end)
            end
            mock.event(action,tonumber(id),value)
        end
    end)
    local state=mock.snapshot()
    state.ok=ok; if not ok then state.message=tostring(e) end
    io.write(C.json(state),'\n'); io.flush()
end
