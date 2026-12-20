-- Unlock-restriction audit: validate that the catalogue's licence-gated
-- 'available' set is consistent with the GENUINE supply report. A mineral is
-- only genuinely available when it has at least one observed supply line whose
-- OpenLicenseLevel does not exceed the player's licence (the same eligibility
-- gate ale_where uses: level <= licence). This auditor never invents unlocks and
-- never mutates the catalogue or report; it is read-only and reports honest
-- counters. Used by the native CI to prove the catalogue does not fabricate
-- availability beyond genuine game state.
local C = require('ale_core')
local W = require('ale_where')
local Catalogue = require('ale_catalogue')
local M = {}

-- The genuinely eligible mineral ids at a licence, computed independently from
-- the supply report (not from the catalogue's cached filter).
function M.eligibleIds(report, minerals, licence)
    local ids = {}
    if type(report) ~= 'table' then return ids end
    for _, x in ipairs(W.find(report, minerals, licence, false)) do
        if x.eligible then ids[x.id] = true end
    end
    return ids
end

-- Restrictions beyond the licence gate, classified from the genuine supply
-- report through W.find(all=true): eligible routes carrying a reputation
-- requirement (unverifiable without the player's reputation, so advisory), and
-- available minerals whose supply is direct-only (no supply line at all, which
-- fails the audit). OB-excluded merchants never enter availability in the first
-- place (W.find skips them), so there is nothing further to validate here.
function M.beyondLicence(report, minerals, licence, availableIds)
    local routes = W.find(report, minerals, licence, true)
    local repGated, directOnly = C.array(), C.array()
    local gatedMinerals, seenLine, directRoutes = {}, {}, 0
    for _, r in ipairs(routes) do
        if r.kind == 'line' then
            seenLine[r.id] = true
            if r.eligible and (r.repLow ~= nil or r.repHigh ~= nil) then
                repGated[#repGated + 1] = { id = r.id, owner = r.owner, low = r.repLow, high = r.repHigh }
                gatedMinerals[r.id] = true
            end
        else
            directRoutes = directRoutes + 1
        end
    end
    for id in pairs(availableIds or {}) do
        if not seenLine[id] then directOnly[#directOnly + 1] = id end
    end
    table.sort(directOnly)
    local gated = 0
    for _ in pairs(gatedMinerals) do gated = gated + 1 end
    return { repGatedEligibleRoutes = #repGated, repGatedMinerals = gated,
             directRoutes = directRoutes, directOnlyAvailable = directOnly,
             routes = repGated, ok = #directOnly == 0 }
end

-- Audit the catalogue's available filter against the genuine supply report.
-- Returns { ok, licence, available, eligible, fabricated, missing, counts,
-- beyondLicence }. beyondLicence carries the restriction classes beyond the
-- licence gate (reputation-gated routes, direct-only availability).
--   ok         — true only when no fabricated unlock exists.
--   available  — mineral ids the catalogue marks available.
--   eligible   — mineral ids with genuine eligible supply at the licence.
--   fabricated — available ids with NO genuine eligible supply (must be empty).
--   missing    — eligible ids the catalogue does not mark available (advisory).
function M.audit(rows, licence, report)
    if type(rows) ~= 'table' then return { ok = false, error = 'rows required' } end
    local s = Catalogue.new(rows, {}, licence, function() return report end)
    s.available = true
    local filtered = Catalogue.filter(s)
    local available = {}
    for _, r in ipairs(filtered) do available[r.id] = true end
    local minerals = C.search(rows, '', { gems = true })
    local eligible = M.eligibleIds(report, minerals, licence)
    local fabricated, missing = C.array(), C.array()
    for id in pairs(available) do
        if not eligible[id] then fabricated[#fabricated + 1] = id end
    end
    for id in pairs(eligible) do
        if not available[id] then missing[#missing + 1] = id end
    end
    table.sort(fabricated); table.sort(missing)
    local beyond = M.beyondLicence(report, minerals, licence, available)
    return {
        ok = #fabricated == 0 and beyond.ok,
        licence = licence,
        available = available,
        eligible = eligible,
        fabricated = fabricated,
        missing = missing,
        counts = { available = (function() local n = 0; for _ in pairs(available) do n = n + 1 end; return n end)(),
                   eligible = (function() local n = 0; for _ in pairs(eligible) do n = n + 1 end; return n end)(),
                   fabricated = #fabricated, missing = #missing },
        beyondLicence = beyond
    }
end

return M