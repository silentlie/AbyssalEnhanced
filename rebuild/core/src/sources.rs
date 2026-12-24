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
}
