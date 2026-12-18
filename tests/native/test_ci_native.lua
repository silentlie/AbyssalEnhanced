local Bridge=dofile('tools/native_ci/ale_ci_native.lua')
local function exercise(states,maxAttempts,shouldFail,scanFails)
    local queue,outputs={},{}
    local probes,scans=0,0
    Bridge.start({
        token='test-run',maxAttempts=maxAttempts,intervalMs=2500,
        schedule=function(delay,fn) assert(delay==2500); queue[#queue+1]=fn end,
        workshop=function() probes=probes+1; return states[probes] or false end,
        scan=function() scans=scans+1; if scanFails then error('scan failed') end; return {metadataOnly=true} end,
        publish=function(kind,data) outputs[#outputs+1]={kind=kind,data=data} end
    })
    assert(scans==0 and #outputs==0,'audit ran at startup')
    while #queue>0 do table.remove(queue,1)() end
    assert(#outputs==1 and outputs[1].data.ciRunId=='test-run')
    if shouldFail then
        assert(outputs[1].kind=='ci-error' and type(outputs[1].data.error)=='string')
        assert(scans==(scanFails and 1 or 0))
    else
        assert(scans==1 and outputs[1].kind=='runtime-ui-audit')
        assert(outputs[1].data.ciWorkshopVerified and outputs[1].data.metadataOnly)
    end
    return probes
end
assert(exercise({false,true,false,true,true},8,false)==5)
assert(exercise({false,false,false},3,true)==3)
assert(exercise({true,true},3,true,true)==2)
print('Native CI one-shot readiness tests passed')
