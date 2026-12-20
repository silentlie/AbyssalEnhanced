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

print('Private preview pipeline isolation, budget and degradation tests passed')