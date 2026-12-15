-- Enum labels from the reflected 5.7 game schema. No matching semantics inferred.
local M={}
local types={'None','Ore_MineralIs','Ore_MinWeight','Ore_MaxDamage','Ore_MinPurity','Ore_MinQuality','Ore_WrappedRelicRequired','Ore_MysticEventRequired','Ore_UseProvidedOre','Gem_FacetTechniqueIs','Gem_MineralIs','Gem_MinWeight','Gem_MinQuality','Jewelry_MainMetalIs','Jewelry_BalanceIsSkewed','Jewelry_IsComplex','JewelryMainStone_FacetTechniqueIs','JewelryMainStone_MineralIs','JewelryMainStone_MinWeight','JewelryMainStone_MinQuality','Mineral_AnyOf','Mineral_MinWeight','Mineral_MinQuality','Mineral_Color','Mineral_MinGemRank','Facet_MinTier','Facet_Shape','Mineral_Type','Item_MinValue','Ore_MinCorruption','Jewelry_TypeIs','Ore_MajorMineralActivated'}
local function label(values,v)
    if type(v)=='number' then return values[v+1] or ('Unknown ('..v..')') end
    if type(v)=='string' then return v:match('::(.+)$') or v end
    return 'Unknown'
end
function M.condition(v) return label(types,v) end
function M.request(v) return label({'Ore','Gem','Jewelry','Relic'},v) end
function M.origin(v) return label({'Unknown','DailyGenerated','Configured'},v) end
function M.colour(v) return label({'Red','Orange','Yellow','Green','Cyan','Blue','Purple','Black','White','Gray'},v) end
function M.family(v) return label({'Rock','Organic','BaseMetal','NobleMetal','Crystal','NobleCrystal','JadeLike','Corundum','Diamond'},v) end
function M.shape(v) return label({'Round','Square','Other'},v) end
return M
