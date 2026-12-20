-- Private preview pipeline: slot lifecycle, isolation, budgets, native-host
-- capability detection and honest degradation. Pure Lua; no game runtime.
local C=require('ale_core')
local P=require('ale_preview')

-- Lifecycle: claim, lock, unlock, release, invalidate; explicit placeholders.
local p=P.new({maxSlots=4})
assert(p.claim('slot-a','/Game/AGCMC/Items/Amethyst')==true)
local r=p.render('slot-a')
assert(r.state=='ready' and r.command=='draw' and r.source=='/Game/AGCMC/Items/Amethyst' and r.texture==nil)
assert(p.lock('slot-a')==true)
local rl=p.render('slot-a')
assert(rl.command=='placeholder' and rl.reason=='locked' and rl.text~='' and rl.texture==nil)
assert(p.unlock('slot-a')==true)
assert(p.render('slot-a').command=='draw')
assert(p.release('slot-a')==true)
local re=p.render('slot-a')
assert(re.command=='placeholder' and re.reason=='empty')
assert(p.claim('slot-a','/Game/AGCMC/Items/Amethyst')==true)
assert(p.render('slot-a').command=='draw')
assert(p.invalidate('slot-a','selection no longer loaded')==true)
local ri=p.render('slot-a')
assert(ri.command=='placeholder' and ri.reason=='unmatched' and ri.detail=='selection no longer loaded')

-- Locked slots refuse re-claim; unknown slots never crash.
assert(p.claim('slot-b','src')==true)
assert(p.lock('slot-b')==true)
local blocked,le=p.claim('slot-b','other')
assert(blocked==nil and le=='locked')
local rm=p.render('never-claimed')
assert(rm.command=='placeholder' and rm.reason=='missing_slot' and rm.text~='')
assert(p.lock('never-claimed')==nil)
local _,ke=p.lock('never-claimed'); assert(ke=='missing_slot')

-- Input guards.
local gs,be=p.claim('bad id','src'); assert(gs==nil and be=='bad_slot')
local es,se=p.claim('ok-slot',''); assert(es==nil and se=='bad_source')
local ns,se2=p.claim('ok-slot',123); assert(ns==nil and se2=='bad_source')
local iv,ie=p.invalidate('slot-a',''); assert(iv==nil and ie=='bad_reason')

-- Budget: honest drops, capped slot count.
local b=P.new({maxSlots=2})
assert(b.claim('one','s1')==true and b.claim('two','s2')==true)
local third,pe=b.claim('three','s3')
assert(third==nil and pe=='budget')
assert(b.status().slots==2 and b.status().dropped==1)

-- Isolation: one slot never affects another.
local iso=P.new({maxSlots=3})
assert(iso.claim('a','sa')==true and iso.claim('b','sb')==true)
assert(iso.lock('a')==true)
assert(iso.render('a').command=='placeholder' and iso.render('b').command=='draw')
assert(iso.status().locked==1 and iso.status().ready==1)

-- Native host: private textures, capability detection, honest degradation.
local full=P.new({maxSlots=2})
local created={}
assert(full.attach({create_preview=function(id) created[#created+1]=id; return true end})==true)
assert(full.claim('n1','src')==true)
assert(#created==1 and created[1]=='n1')
local rn=full.render('n1')
assert(rn.command=='draw' and rn.texture=='private:n1')
-- Re-claim does not recreate the native preview.
assert(full.claim('n1','src2')==true and #created==1)
-- Partial host: missing capability degrades to unavailable; pipeline keeps working.
local partial=P.new({maxSlots=2})
partial.attach({draw=function() return true end})
assert(partial.claim('p1','src')==true)
local rp=partial.render('p1')
assert(rp.command=='placeholder' and rp.reason=='unavailable' and rp.detail=='capability missing')
assert(partial.status().unavailable==1)
-- Failing capability is caught, not propagated.
local errhost=P.new({maxSlots=2})
errhost.attach({create_preview=function() error('boom') end})
assert(errhost.claim('e1','src')==true)
local rend=errhost.render('e1')
assert(rend.reason=='unavailable' and rend.detail:find('boom'))
-- Unavailable slots retry the native capability on re-claim.
local retry=P.new({maxSlots=2})
local attempts=0
retry.attach({create_preview=function() attempts=attempts+1; error('flaky') end})
retry.claim('r1','src')
assert(retry.render('r1').reason=='unavailable')
retry.attach({create_preview=function() return true end})
retry.claim('r1','src')
assert(retry.render('r1').command=='draw' and retry.status().unavailable==0)

-- renderAll: order preserved, budgeted, honestly truncated.
local ra=P.new({maxSlots=5})
for i=1,3 do assert(ra.claim('s'..i,'src'..i)==true) end
ra.lock('s2')
local all=ra.renderAll()
assert(#all.commands==3 and all.rendered==2 and all.possiblyTruncated==false)
assert(all.commands[2].command=='placeholder' and all.commands[2].reason=='locked')
local limited=ra.renderAll(2)
assert(#limited.commands==2 and limited.possiblyTruncated==true)

-- Reset and singleton.
ra.reset()
assert(ra.status().slots==0 and ra.status().dropped==0 and ra.status().hostAttached==false)
assert(P.default()==P.default())
assert(C.json(P.default().status()):find('"slots":'))
assert(C.json(P.default().render('x')):find('missing_slot'))

-- Native cleanup contract: release frees the host's slot resources, a re-claim
-- recreates them, and reset releases every slot before detaching the host.
local live={}
local released=C.array()
local cl=P.new({maxSlots=2})
assert(cl.attach({create_preview=function(id) live[id]=true; return true end,
                  release=function(id) live[id]=nil; released[#released+1]=id end,
                  stats=function() local n=0 for _ in pairs(live) do n=n+1 end return {live=n} end})==true)
assert(cl.claim('c1','src')==true and live['c1'])
assert(cl.status().nativeLive==1)
assert(cl.release('c1')==true and released[1]=='c1' and not live['c1'])
assert(cl.render('c1').reason=='empty')
assert(cl.claim('c1','src2')==true and live['c1'], 're-claim did not recreate native resources')
assert(cl.status().nativeLive==1)
local rr=P.new({maxSlots=3})
local rel=C.array()
local rl={a=true,b=true}
assert(rr.attach({create_preview=function(id) rl[id]=true; return true end,
                  release=function(id) rl[id]=nil; rel[#rel+1]=id end})==true)
assert(rr.claim('r1','x')==true and rr.claim('r2','y')==true)
local rret=rr.reset()
assert(#rret.errors==0)
assert(#rel==2 and rel[1]=='r1' and rel[2]=='r2' and rr.status().hostAttached==false)
assert(rr.status().nativeLive==nil)
-- Release failures returned by the host surface through reset, not swallowed.
local rs=P.new({maxSlots=2})
assert(rs.attach({create_preview=function() return true end,
                  release=function() return 'boom survived' end})==true)
assert(rs.claim('s1','x')==true)
assert(rs.reset().errors[1]=='boom survived')
-- A raising host release is recorded on the slot, never swallowed.
local rb2=P.new({maxSlots=2})
assert(rb2.attach({create_preview=function() return true end,
                   release=function() error('release boom') end})==true)
assert(rb2.claim('z1','src')==true)
assert(rb2.release('z1')==true)
assert(rb2.render('z1').detail:find('release boom'), 'release failure not recorded: '..tostring(rb2.render('z1').detail))

print('Private preview pipeline isolation, budget and degradation tests passed')