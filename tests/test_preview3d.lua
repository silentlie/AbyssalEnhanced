-- Private 3D preview: dedicated camera + render target, gemstone rendering,
-- selection changes, discovery connection and cleanup. Pure Lua; no game runtime.
local C=require('ale_core')
local P=require('ale_preview')

-- Dedicated camera and render target are allocated per slot and mod-owned.
local p=P.new({maxSlots=4})
assert(p.claim('gem-a','/Game/AGCMC/Items/SM_Amethyst',{gem='Amethyst'})==true)
local cam=p.camera('gem-a')
local rt=p.renderTarget('gem-a')
assert(cam and cam.owner=='mod' and rt and rt.owner=='mod')
assert(cam.position and cam.target and cam.fov and rt.width and rt.height)
-- A second slot gets its own dedicated resources (never shared).
assert(p.claim('gem-b','/Game/AGCMC/Items/SM_Ruby',{gem='Ruby'})==true)
assert(p.camera('gem-b')~=cam and p.renderTarget('gem-b')~=rt)
-- Accessors on unknown slots are nil, never a crash.
assert(p.camera('nope')==nil and p.renderTarget('nope')==nil)

-- aim updates the dedicated camera target; bad input is refused honestly.
assert(p.aim('gem-a',{x=1,y=2,z=3})==true)
assert(p.camera('gem-a').target.x==1 and p.camera('gem-a').target.z==3)
local _,ae=p.aim('gem-a',{x=1}); assert(ae=='bad_target')
local _,am=p.aim('nope',{x=1,y=2,z=3}); assert(am=='missing_slot')

-- render3d: a ready slot draws through its dedicated camera + target.
local r3=p.render3d('gem-a')
assert(r3.command=='draw3d' and r3.state=='ready')
assert(r3.camera==cam and r3.renderTarget==rt)
assert(r3.specimen and r3.specimen.gem=='Amethyst')
assert(r3.hostRendered==false and r3.hostReason=='capability missing')
-- Missing and locked slots degrade to explicit placeholders.
local rm=p.render3d('nope')
assert(rm.command=='placeholder' and rm.reason=='missing_slot' and rm.text~='')
assert(p.lock('gem-b')==true)
local rl=p.render3d('gem-b')
assert(rl.command=='placeholder' and rl.reason=='locked')

-- Host render3d capability: success, failure and absence are all honest.
local host=P.new({maxSlots=2})
local seen={}
assert(host.attach({create_preview=function() return true end,
                    render3d=function(cmd) seen[#seen+1]=cmd.slot; return true end})==true)
assert(host.claim('h1','src',{gem='Topaz'})==true)
local rh=host.render3d('h1')
assert(rh.hostRendered==true and seen[1]=='h1' and rh.hostError==nil)
-- A failing host capability is caught, not propagated; the command still returns.
local bad=P.new({maxSlots=2})
bad.attach({create_preview=function() return true end,
            render3d=function() error('render boom') end})
bad.claim('b1','src',{gem='Garnet'})
local rb=bad.render3d('b1')
assert(rb.command=='draw3d' and rb.hostRendered==false and rb.hostError:find('render boom'))

-- Selection change: a re-claim swaps the specimen but keeps the dedicated resources.
local sel=P.new({maxSlots=2})
assert(sel.claim('s1','/Game/A',{gem='Amethyst'})==true)
local camBefore=sel.camera('s1'); local rtBefore=sel.renderTarget('s1')
assert(sel.claim('s1','/Game/B',{gem='Ruby'})==true)
local rs=sel.render3d('s1')
assert(rs.specimen.gem=='Ruby' and rs.source=='/Game/B')
assert(sel.camera('s1')==camBefore and sel.renderTarget('s1')==rtBefore)
-- render3d accepts an explicit specimen override without mutating the slot.
local ro=sel.render3d('s1',{gem='Override'})
assert(ro.specimen.gem=='Override')
assert(sel.render3d('s1').specimen.gem=='Ruby')

-- Discovery connection: genuine mineral discovery state with honest counters.
local connPipe=P.new({maxSlots=8})
local report={
    instances={
        {name='StaticMeshActor /Game/AGCMC/Items/SM_Amethyst',class='StaticMeshActor',context='level',group='inventory'},
        {name='StaticMeshActor /Game/AGCMC/Items/SM_Ruby',class='StaticMeshActor',context='level',group='inventory'},
        {name='Actor /Game/Unrelated/Thing',class='Actor',context='level',group='inventory'},
    },
    assets={
        {name='Texture2D /Game/AGCMC/Icons/T_Amethyst',class='Texture2D',context='asset',group='inventory'},
    },
}
local catalogue={{MineralName='Amethyst',GemRank=1},{MineralName='Ruby',GemRank=4}}
local conn=connPipe.connect(report,catalogue)
assert(conn.matched==3 and #conn.claimed==3 and conn.skipped==1 and conn.dropped==0)
-- Matched slots carry specimen provenance and render through dedicated resources.
local c1=connPipe.render3d(conn.claimed[1])
assert(c1.command=='draw3d' and c1.specimen and c1.specimen.gem=='amethyst')
assert(c1.camera and c1.camera.owner=='mod' and c1.renderTarget.owner=='mod')
-- The input report is never mutated.
assert(#report.instances==3 and #report.assets==1)

-- Budget: discovery matches beyond the slot cap are dropped honestly.
local budget=P.new({maxSlots=2})
local many={instances={{name='StaticMeshActor /Game/A/SM_Amethyst',context='level'},
                       {name='StaticMeshActor /Game/B/SM_Ruby',context='level'},
                       {name='StaticMeshActor /Game/C/SM_Emerald',context='level'}}}
local bconn=budget.connect(many,{{MineralName='Amethyst'},{MineralName='Ruby'},{MineralName='Emerald'}})
assert(bconn.matched==2 and bconn.dropped==1)

-- Cleanup: reset removes every slot; renders degrade to explicit placeholders.
connPipe.reset()
assert(connPipe.status().slots==0)
assert(connPipe.render3d('gem-amethyst').reason=='missing_slot')
assert(connPipe.camera('gem-amethyst')==nil and connPipe.renderTarget('gem-amethyst')==nil)

-- JSON safety: 3D commands serialise cleanly.
assert(C.json(p.render3d('gem-a')):find('draw3d'))
assert(C.json(p.render3d('nope')):find('missing_slot'))

print('Private 3D preview rendering, discovery connection and cleanup tests passed')