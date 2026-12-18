-- Native CI bridge. Installed only into a temporary, dedicated CI mod copy.
-- Normal production main.lua never loads this module.
local C=require('ale_core')
local M={}
local function workshop()
    assert(type(FindAllOf)=='function','UE4SS FindAllOf is unavailable')
    local managers=FindAllOf('BP_MineralHunterMgr_C') or {}
    local count=0
    for _,obj in pairs(managers) do
        if C.valid(obj) then
            local name=C.try(function() return obj:GetFullName() end)
            if type(name)=='string' and name:find('/Map_Game.Map_Game:PersistentLevel.',1,true)
                and not name:find('Default__',1,true) and not name:find('REINST_',1,true) then
                count=count+1
            end
        end
    end
    return count==1
end

local function publish(dir,kind,token,data)
    local path=dir..'/'..kind..'-'..token..'.json'
    local tmp=path..'.tmp'
    local file=assert(io.open(tmp,'wb'))
    local ok,err=file:write(C.json(data)..'\n')
    local closed,ce=file:close()
    assert(ok and closed,err or ce or 'write failed')
    assert(os.rename(tmp,path)) -- runner only sees complete JSON
end

-- Dependency injection keeps the readiness and one-shot logic testable offline.
function M.start(o)
    assert(type(o.token)=='string' and o.token:match('^[%w%-]+$'),'CI run token required')
    local attempts,ready,done=0,0,false
    local function fail(message)
        done=true
        o.publish('ci-error',{ciRunId=o.token,error=tostring(message)})
    end
    local tick
    tick=function()
        if done then return end
        attempts=attempts+1
        local ok,isReady=pcall(o.workshop)
        if not ok then fail(isReady); return end
        ready=isReady and ready+1 or 0
        if ready>=2 then
            done=true
            local good,report=pcall(o.scan)
            if not good then fail(report); return end
            report.ciRunId=o.token
            report.ciWorkshopVerified=true
            o.publish('runtime-ui-audit',report)
        elseif attempts>=o.maxAttempts then
            fail('Workshop not ready before deadline; configure the dedicated test save loader')
        else
            o.schedule(o.intervalMs,tick)
        end
    end
    o.schedule(o.intervalMs,tick)
end

function M.run()
    local token=assert(os.getenv('ALE_CI_RUN_ID'),'missing CI run token')
    local dir=assert(os.getenv('ALE_CI_OUTPUT_DIR'),'missing CI output directory')
    assert(type(ExecuteInGameThreadWithDelay)=='function','UE4SS game-thread delayed actions unavailable')
    print('[ALE native CI] waiting for dedicated workshop fixture\n')
    M.start({
        token=token, maxAttempts=120, intervalMs=2500,
        schedule=ExecuteInGameThreadWithDelay, workshop=workshop,
        scan=function() return require('ale_ui_audit').scan() end,
        publish=function(kind,data)
            publish(dir,kind,token,data)
            print('[ALE native CI] '..kind..' completed\n')
        end
    })
end
return M
