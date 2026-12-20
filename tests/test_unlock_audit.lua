-- Unlock-restriction audit: the catalogue's licence-gated 'available' set must
-- match genuine supply-line eligibility (OpenLicenseLevel <= licence). Read-only;
-- no fabricated unlocks, no mutation of the catalogue or report.
package.path = 'AbyssalEnhanced/Scripts/?.lua;' .. package.path
local Audit = require('ale_unlock_audit')

-- Amethyst sits on a licence-1 line; Citrine only on a licence-5 line (separate
-- ores so the licence gate actually separates them). At licence 3, Amethyst is
-- genuinely eligible; Citrine is gated behind licence 5.
local oreA = { asset = 'Ore1', Name = 'OreA',
    composition = { pools = { PoolA = { { MineralName = 'Amethyst', Weight = 1 } } } } }
local oreC = { asset = 'Ore2', Name = 'OreC',
    composition = { pools = { PoolC = { { MineralName = 'Citrine', Weight = 1 } } } } }
local report = { ores = { oreA, oreC }, lines = {
    { asset = 'L1', OwnerMerchant = 'Merchant1', OpenLicenseLevel = 1, entries = { { Ore = 'Ore1', SpawnWeight = 1, index = 0 } } },
    { asset = 'L5', OwnerMerchant = 'Merchant1', OpenLicenseLevel = 5, entries = { { Ore = 'Ore2', SpawnWeight = 1, index = 0 } } } } }
local rows = {
    { id = 'Amethyst', MineralName = 'Amethyst', GemRank = 1, bHideInCodex = false },
    { id = 'Citrine', MineralName = 'Citrine', GemRank = 1, bHideInCodex = false } }

-- Licence 3: Amethyst eligible, Citrine gated behind licence 5.
local r3 = Audit.audit(rows, 3, report)
assert(r3.ok, 'fabricated unlock detected at licence 3')
assert(r3.available.Amethyst, 'Amethyst should be available at licence 3')
assert(not r3.available.Citrine, 'Citrine must NOT be available at licence 3')
assert(r3.eligible.Amethyst and not r3.eligible.Citrine, 'eligibility mismatch at licence 3')
assert(#r3.fabricated == 0, 'audit must not report fabricated unlocks')

-- Licence 5: both genuinely eligible.
local r5 = Audit.audit(rows, 5, report)
assert(r5.ok and r5.available.Amethyst and r5.available.Citrine, 'licence 5 availability mismatch')

-- No licence: nothing is genuinely eligible, nothing is available.
local rn = Audit.audit(rows, nil, report)
assert(rn.ok and not rn.available.Amethyst and not rn.available.Citrine, 'no-licence availability mismatch')

-- Read-only: the report and rows are not mutated by the audit.
assert(#report.lines == 2 and report.lines[1].OpenLicenseLevel == 1, 'report mutated')
assert(#rows == 2 and rows[1].id == 'Amethyst', 'rows mutated')

-- A mineral with no supply line at all is never available.
local orphan = Audit.audit({ { id = 'Ghost', MineralName = 'Ghost', GemRank = 1, bHideInCodex = false } }, 3, report)
assert(orphan.ok and not orphan.available.Ghost, 'orphan mineral must not be available')

-- Restrictions beyond the licence gate: a reputation requirement on an eligible
-- route is classified and reported (advisory, never failing); available minerals
-- whose supply is direct-only fail the audit.
local repReport = { ores = { oreA }, lines = {
    { asset = 'L1', OwnerMerchant = 'Merchant1', OpenLicenseLevel = 1,
      entries = { { Ore = 'Ore1', SpawnWeight = 1, index = 0, SumReputationLow = 10 } } } } }
local rr = Audit.audit(rows, 3, repReport)
assert(rr.ok, 'rep-gated advisory must not fail the audit')
assert(rr.beyondLicence.repGatedEligibleRoutes == 1 and rr.beyondLicence.repGatedMinerals == 1,
       'rep-gated route not classified: ' .. tostring(rr.beyondLicence))
local clean = Audit.audit(rows, 3, report)
assert(clean.beyondLicence and clean.beyondLicence.ok
       and clean.beyondLicence.repGatedEligibleRoutes == 0
       and #clean.beyondLicence.directOnlyAvailable == 0,
       'beyond-licence counters wrong on the clean report')
local guard = Audit.beyondLicence(report, { { id = 'Amethyst', MineralName = 'Amethyst' } }, 3, { Ghost = true })
assert(not guard.ok and #guard.directOnlyAvailable == 1 and guard.directOnlyAvailable[1] == 'Ghost',
       'direct-only availability not flagged')

print('Unlock restriction audit tests passed')