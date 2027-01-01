//! Source-finder join (#12/#14/#15): pools × supply lines × licence gate, with the
//! explicit non-claims surviving as TYPE-LEVEL honesty, not comments (doc 01 #12).

use serde::{Deserialize, Serialize};

use crate::{catalog::Availability, LicenceLevel, MineralId};

#[derive(Debug, Clone, PartialEq, Eq, PartialOrd, Ord, Hash, Serialize, Deserialize)]
pub struct PoolId(pub String);

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
pub enum MerchantKind {
    /// Ordinary merchant supply line — enters availability.
    Merchant,
    /// Direct merchants never enter availability (#15 / `ale_where.lua:35-68`).
    DirectMerchant,
    /// `/OB_` recording assets excluded from availability (#15).
    RecordingAsset,
}

/// A positive-weight pool containing mineral names (raw candidates, not probabilities,
/// #14: "raw candidates, not probabilities" framing preserved).
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct SourcePool {
    pub id: PoolId,
    pub weight: u32,
    pub mineral_ids: Vec<MineralId>,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct SupplyLine {
    pub id: String,
    pub pool: PoolId,
    pub merchant_kind: MerchantKind,
    pub open_license_level: LicenceLevel,
}

/// The explicit non-claims of the source finder. Every field is `false` by
/// construction and can ONLY be false: the join produces this via a const constructor,
/// so "no stock, no probability, no reputation check" is unrepresentable as claimed.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
pub struct NonClaimSet {
    pub stock_claimed: bool,
    pub probability_claimed: bool,
    pub reputation_claimed: bool,
}

impl NonClaimSet {
    /// The ONLY constructor. All non-claims are negative by construction.
    pub const fn unverified() -> Self {
        Self {
            stock_claimed: false,
            probability_claimed: false,
            reputation_claimed: false,
        }
    }

    pub fn is_empty(self) -> bool {
        !self.stock_claimed && !self.probability_claimed && !self.reputation_claimed
    }
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct SourceJoinRow {
    pub mineral: MineralId,
    pub pool: PoolId,
    pub line: String,
    pub pool_weight: u32,
    pub non_claims: NonClaimSet,
}

/// Eligibility per #15: `OpenLicenseLevel <= licence`, direct merchants and recording
/// assets never enter availability, zero-weight pools carry no candidates.
fn eligible(line: &SupplyLine, player_licence: LicenceLevel) -> bool {
    line.merchant_kind == MerchantKind::Merchant && line.open_license_level <= player_licence
}

pub fn join_sources(
    pools: &[SourcePool],
    lines: &[SupplyLine],
    player_licence: LicenceLevel,
) -> Vec<SourceJoinRow> {
    let mut out = Vec::new();
    for pool in pools {
        if pool.weight == 0 {
            continue;
        }
        for line in lines
            .iter()
            .filter(|l| l.pool == pool.id && eligible(l, player_licence))
        {
            for mineral in &pool.mineral_ids {
                out.push(SourceJoinRow {
                    mineral: mineral.clone(),
                    pool: pool.id.clone(),
                    line: line.id.clone(),
                    pool_weight: pool.weight,
                    non_claims: NonClaimSet::unverified(),
                });
            }
        }
    }
    out
}

/// Availability derived from the join (#15): ≥1 eligible candidate ⇒ Confirmed at the
/// audit licence; otherwise Honest Unknown. Direct merchants can never confirm.
pub fn availability_from_join(
    pools: &[SourcePool],
    lines: &[SupplyLine],
    player_licence: LicenceLevel,
    mineral: &MineralId,
) -> Availability {
    let rows = join_sources(pools, lines, player_licence);
    if rows.iter().any(|r| &r.mineral == mineral) {
        Availability::Confirmed {
            licence: player_licence,
        }
    } else {
        Availability::Unknown
    }
}

// --- Ore composition & SDF gem configs (#14) --------------------------------------

/// SDF gem spawn config nested inside an ore composition asset (#14).
/// `spawn_chance_positive` models the `SpawnChance == nil or > 0` gate without
/// claiming a resolved drop probability.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct SdfGemConfig {
    pub role: String,
    pub spawn_chance_positive: bool,
    pub pool: SourcePool,
}

/// Ore composition config combining raw mineral pools and SDF gem configs (#14).
/// Pools remain raw configuration candidates, never resolved probabilities.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct OreComposition {
    pub id: String,
    pub display_name: String,
    pub pools: Vec<SourcePool>,
    pub sdf_configs: Vec<SdfGemConfig>,
}

impl OreComposition {
    /// Flatten positive-weight raw pools and positive-chance SDF pools.
    pub fn flatten_pools(&self) -> Vec<SourcePool> {
        let mut out = Vec::new();
        for p in &self.pools {
            if p.weight > 0 {
                out.push(p.clone());
            }
        }
        for sdf in &self.sdf_configs {
            if sdf.spawn_chance_positive && sdf.pool.weight > 0 {
                out.push(sdf.pool.clone());
            }
        }
        out
    }
}

/// Full source-finder route row for UI/export (#12/#15), preserving whether the route
/// is licence-eligible and keeping non-claims negative by construction.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct SourceRouteRow {
    pub mineral: MineralId,
    pub pool: PoolId,
    pub line: String,
    pub merchant_kind: MerchantKind,
    pub open_license_level: LicenceLevel,
    pub pool_weight: u32,
    pub eligible: bool,
    pub non_claims: NonClaimSet,
}

/// Source finder joining positive-weight pools to supply lines (#12/#15).
///
/// - Zero-weight pools never yield candidates.
/// - `RecordingAsset` (`/OB_`) entries are always excluded.
/// - When `include_all` is `false`, only licence-eligible `Merchant` lines are returned.
/// - When `include_all` is `true`, ineligible `Merchant` lines and `DirectMerchant`
///   candidates are included with `eligible: false` (never promoting availability).
/// - Output is deduplicated by `(mineral, pool, line)` and sorted eligible-first,
///   then licence level, pool id, line id, and mineral id.
pub fn find_source_routes(
    pools: &[SourcePool],
    lines: &[SupplyLine],
    player_licence: LicenceLevel,
    include_all: bool,
) -> Vec<SourceRouteRow> {
    let mut seen = std::collections::BTreeSet::new();
    let mut out = Vec::new();
    for pool in pools {
        if pool.weight == 0 {
            continue;
        }
        for line in lines.iter().filter(|l| l.pool == pool.id) {
            if line.merchant_kind == MerchantKind::RecordingAsset {
                continue;
            }
            let is_eligible = eligible(line, player_licence);
            if !include_all && !is_eligible {
                continue;
            }
            for mineral in &pool.mineral_ids {
                let key = (mineral.clone(), pool.id.clone(), line.id.clone());
                if !seen.insert(key) {
                    continue;
                }
                out.push(SourceRouteRow {
                    mineral: mineral.clone(),
                    pool: pool.id.clone(),
                    line: line.id.clone(),
                    merchant_kind: line.merchant_kind,
                    open_license_level: line.open_license_level,
                    pool_weight: pool.weight,
                    eligible: is_eligible,
                    non_claims: NonClaimSet::unverified(),
                });
            }
        }
    }
    out.sort_by(|a, b| {
        b.eligible
            .cmp(&a.eligible)
            .then_with(|| a.open_license_level.cmp(&b.open_license_level))
            .then_with(|| a.pool.cmp(&b.pool))
            .then_with(|| a.line.cmp(&b.line))
            .then_with(|| a.mineral.cmp(&b.mineral))
    });
    out
}
#[cfg(test)]
mod source_tests {
    use super::*;
    use crate::{LicenceLevel, MineralId};

    fn pools() -> Vec<SourcePool> {
        vec![
            SourcePool {
                id: PoolId("pool_a".into()),
                weight: 3,
                mineral_ids: vec![MineralId("MI_Ruby".into())],
            },
            SourcePool {
                id: PoolId("pool_zero".into()),
                weight: 0,
                mineral_ids: vec![MineralId("MI_Ruby".into())],
            },
        ]
    }

    fn lines() -> Vec<SupplyLine> {
        vec![
            SupplyLine {
                id: "line_basic".into(),
                pool: PoolId("pool_a".into()),
                merchant_kind: MerchantKind::Merchant,
                open_license_level: LicenceLevel::Basic,
            },
            SupplyLine {
                id: "line_master".into(),
                pool: PoolId("pool_a".into()),
                merchant_kind: MerchantKind::Merchant,
                open_license_level: LicenceLevel::Master,
            },
            SupplyLine {
                id: "line_direct".into(),
                pool: PoolId("pool_a".into()),
                merchant_kind: MerchantKind::DirectMerchant,
                open_license_level: LicenceLevel::None,
            },
            SupplyLine {
                id: "line_rec".into(),
                pool: PoolId("pool_a".into()),
                merchant_kind: MerchantKind::RecordingAsset,
                open_license_level: LicenceLevel::None,
            },
        ]
    }

    #[test]
    fn join_respects_licence_gate_and_exclusions() {
        let rows = join_sources(&pools(), &lines(), LicenceLevel::Basic);
        assert!(rows.iter().all(|r| r.line == "line_basic"));
        assert_eq!(rows.len(), 1);
        let master = join_sources(&pools(), &lines(), LicenceLevel::Master);
        assert!(master.iter().any(|r| r.line == "line_master"));
        // Advanced player: the Master-gated line stays out (licence gate is strict).
        let adv = join_sources(&pools(), &lines(), LicenceLevel::Advanced);
        assert!(adv.iter().all(|r| r.line == "line_basic"));
    }

    #[test]
    fn zero_weight_pools_carry_no_candidates() {
        let rows = join_sources(&pools(), &lines(), LicenceLevel::Master);
        assert!(rows.iter().all(|r| r.pool != PoolId("pool_zero".into())));
    }

    #[test]
    fn non_claims_are_type_level_negative() {
        let rows = join_sources(&pools(), &lines(), LicenceLevel::Master);
        assert!(!rows.is_empty());
        assert!(rows.iter().all(|r| r.non_claims.is_empty()));
        // The only constructor is const-negative: no code path can claim stock,
        // probability or reputation through the join.
        assert!(NonClaimSet::unverified().is_empty());
    }

    #[test]
    fn availability_from_join_is_honest() {
        let ruby = MineralId("MI_Ruby".into());
        assert!(
            availability_from_join(&pools(), &lines(), LicenceLevel::Basic, &ruby).is_available()
        );
        let absent = MineralId("MI_Nope".into());
        assert!(
            !availability_from_join(&pools(), &lines(), LicenceLevel::Basic, &absent)
                .is_available()
        );
    }

    #[test]
    fn ore_composition_flattens_positive_pools_and_sdf_only() {
        let comp = OreComposition {
            id: "ore_geode".into(),
            display_name: "Geode".into(),
            pools: vec![
                SourcePool {
                    id: PoolId("mother".into()),
                    weight: 2,
                    mineral_ids: vec![MineralId("MI_Amethyst".into())],
                },
                SourcePool {
                    id: PoolId("empty".into()),
                    weight: 0,
                    mineral_ids: vec![MineralId("MI_Diamond".into())],
                },
            ],
            sdf_configs: vec![
                SdfGemConfig {
                    role: "local".into(),
                    spawn_chance_positive: true,
                    pool: SourcePool {
                        id: PoolId("sdf_on".into()),
                        weight: 1,
                        mineral_ids: vec![MineralId("MI_Citrine".into())],
                    },
                },
                SdfGemConfig {
                    role: "external".into(),
                    spawn_chance_positive: false,
                    pool: SourcePool {
                        id: PoolId("sdf_off".into()),
                        weight: 5,
                        mineral_ids: vec![MineralId("MI_Emerald".into())],
                    },
                },
            ],
        };
        let flat = comp.flatten_pools();
        let ids: Vec<&str> = flat.iter().map(|p| p.id.0.as_str()).collect();
        assert_eq!(ids, vec!["mother", "sdf_on"]);
    }

    #[test]
    fn find_source_routes_handles_all_routes_dedup_and_recording_exclusion() {
        let mut p = pools();
        // Duplicate mineral inside the same pool must deduplicate.
        p[0].mineral_ids.push(MineralId("MI_Ruby".into()));
        let only_eligible = find_source_routes(&p, &lines(), LicenceLevel::Basic, false);
        assert_eq!(only_eligible.len(), 1);
        assert!(only_eligible[0].eligible);
        assert_eq!(only_eligible[0].line, "line_basic");
        assert!(only_eligible[0].non_claims.is_empty());

        let all = find_source_routes(&p, &lines(), LicenceLevel::Basic, true);
        // RecordingAsset is ALWAYS excluded even when include_all=true.
        assert!(all
            .iter()
            .all(|r| r.merchant_kind != MerchantKind::RecordingAsset));
        // Deduplicated: basic, direct, master = 3 rows.
        assert_eq!(all.len(), 3);
        assert!(all[0].eligible && all[0].line == "line_basic");
        assert!(all.iter().skip(1).all(|r| !r.eligible));
        assert!(all.iter().all(|r| r.non_claims.is_empty()));
    }
}
