local P=require('ale_ci_specimen')
local current,clears=nil,0
local p=P.new(function(frame) current=frame;if not frame then clears=clears+1 end end)
local function request(id,known)
 return p:select(id,{id=id,discovered=known,cut='RoundBrilliant'})
end
local function frame(ticket)
 return {generation=ticket.generation,id=ticket.id,cut=ticket.cut,target='private',owner=ticket}
end
assert(not request('Amethyst',false) and not request('Amethyst',nil))
assert(not p:select('Citrine',{id='Amethyst',discovered=true,cut='RoundBrilliant'}))
local a=request('Amethyst',true)
assert(a and p:publish(frame(a)) and current)
local b=request('Citrine',true)
assert(not current and not p:publish(frame(a)))
local bad=frame(b);bad.target='RT_ShowItem'
assert(not p:publish(bad))
assert(p:publish(frame(b)) and current)
assert(not request('Citrine',false) and not current and not p:publish(frame(b)))
assert(not p:select(nil,nil) and clears>=7)
assert(not request('../Other',true))
print('PASS specimen identity, lock, replacement, empty selection and stale frame rejection')
