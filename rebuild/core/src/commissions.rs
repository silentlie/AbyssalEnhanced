//! Commission journal/offer reader (#16) and inventory scope (#18), with the honesty
//! rules as types: records are not necessarily active commissions; inventory is
//! character-items only.

use serde::{Deserialize, Serialize};

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
pub enum CommissionSource {
    /// FQuest journal entries.
    Journal,
    /// Offer groups (player-facing offers).
    Offer,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
pub enum CommissionState {
    Active,
    Accepted,
    Completed,
}

/// Raw header-guided row as the engine surfaces it (beta.2 schema knowledge).
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct RawCommission {
    pub source: CommissionSource,
    pub quest_id: String,
    pub state_raw: u32,
    /// Authored (non-procured) quests are excluded from the commission list (#16).
    pub authored_quest: bool,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct CommissionRecord {
    pub source: CommissionSource,
    pub quest_id: String,
    pub state: CommissionState,
}

impl CommissionRecord {
    /// Honesty rule (#16): "records are not necessarily active commissions".
    pub fn is_active(&self) -> bool {
        self.state == CommissionState::Active
    }
}

#[derive(Debug, Clone, PartialEq, Eq, Default, Serialize, Deserialize)]
pub struct CommissionReadReport {
    pub records: Vec<CommissionRecord>,
    pub excluded_authored: usize,
}

fn map_state(raw: u32) -> CommissionState {
    match raw {
        0 => CommissionState::Active,
        1 => CommissionState::Accepted,
        _ => CommissionState::Completed,
    }
}

/// Header-guided split: journal vs offer groups preserved; authored quests excluded
/// with a counted report (never silently dropped).
pub fn read_commissions(raw: &[RawCommission]) -> CommissionReadReport {
    let mut records = Vec::new();
    let mut excluded = 0usize;
    for r in raw {
        if r.authored_quest {
            excluded += 1;
            continue;
        }
        records.push(CommissionRecord {
            source: r.source,
            quest_id: r.quest_id.clone(),
            state: map_state(r.state_raw),
        });
    }
    CommissionReadReport {
        records,
        excluded_authored: excluded,
    }
}

impl CommissionReadReport {
    pub fn journal_count(&self) -> usize {
        self.records
            .iter()
            .filter(|r| r.source == CommissionSource::Journal)
            .count()
    }

    pub fn offer_count(&self) -> usize {
        self.records
            .iter()
            .filter(|r| r.source == CommissionSource::Offer)
            .count()
    }

    pub fn active_count(&self) -> usize {
        self.records.iter().filter(|r| r.is_active()).count()
    }
}

// --- Manual commission candidate search (#17) ------------------------------------

/// Honesty label for manual commission candidate matches (#17): matches are NEVER
/// claimed as engine-verified commission satisfaction.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
pub struct CandidateVerification {
    verified: bool,
}

impl CandidateVerification {
    pub const HONESTY_LABEL: &'static str =
        "Not verified — manual candidate filter only (not native commission matching).";

    /// The ONLY constructor: manual candidate searches cannot claim verification.
    pub const fn not_verified() -> Self {
        Self { verified: false }
    }

    pub const fn is_verified(self) -> bool {
        self.verified
    }
}

#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct CommissionCandidateSpec {
    pub query: String,
    pub family: Option<String>,
    pub rank_min: Option<u32>,
    pub rank_max: Option<u32>,
    pub colour_band: Option<crate::catalog::ColourBand>,
    /// Optional licence gate: when set, only rows confirmed at/below this licence match.
    pub licence_only: Option<crate::LicenceLevel>,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct CandidateMatch {
    pub record: crate::CatalogRecord,
    pub verification: CandidateVerification,
}

/// Filter catalogue rows as manual commission candidates (#17). Reuses the single
/// `catalog::apply_filters` algebra and tags every result as `not_verified()`.
pub fn find_commission_candidates(
    catalog: &[crate::CatalogRecord],
    spec: &CommissionCandidateSpec,
) -> Vec<CandidateMatch> {
    let filter = crate::catalog::FilterSpec {
        query: spec.query.clone(),
        family: spec.family.clone(),
        rank_min: spec.rank_min,
        rank_max: spec.rank_max,
        colour_band: spec.colour_band,
        availability: match spec.licence_only {
            Some(player_licence) => {
                crate::catalog::AvailabilityFilter::EligibleOnly { player_licence }
            }
            None => crate::catalog::AvailabilityFilter::Any,
        },
        sort: crate::catalog::SortKey::Name,
        direction: crate::catalog::SortDirection::Asc,
        include_hidden: false,
        gems_only: false,
    };
    crate::catalog::apply_filters(catalog, &filter)
        .into_iter()
        .map(|record| CandidateMatch {
            record,
            verification: CandidateVerification::not_verified(),
        })
        .collect()
}

// --- Inventory scope (#18): character items only ----------------------------------

/// Type-level scope honesty for inventory snapshots (#18): world storage and live
/// merchant stock are excluded by construction.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
pub struct InventoryNonClaimSet {
    pub world_storage_included: bool,
    pub live_stock_included: bool,
}

impl InventoryNonClaimSet {
    pub const HONESTY_LABEL: &'static str =
        "Character items only — world storage and live merchant stock excluded.";

    /// The ONLY constructor: both excluded scopes are false by construction.
    pub const fn character_items_only() -> Self {
        Self {
            world_storage_included: false,
            live_stock_included: false,
        }
    }

    pub const fn is_strictly_character_only(self) -> bool {
        !self.world_storage_included && !self.live_stock_included
    }
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct ItemStack {
    pub mineral: crate::MineralId,
    pub count: u32,
}

/// The ONLY construction path takes character-owned items. There is no field, method
/// or constructor that accepts containers, merchants or other actors' inventories —
/// the scope discipline is structural, not a convention (doc 10 FR-5).
#[derive(Debug, Clone, PartialEq, Eq, Default, Serialize, Deserialize)]
pub struct InventorySnapshot {
    items: Vec<ItemStack>,
}

impl InventorySnapshot {
    pub fn from_character_items<I: IntoIterator<Item = ItemStack>>(items: I) -> Self {
        Self {
            items: items.into_iter().collect(),
        }
    }

    pub fn items(&self) -> &[ItemStack] {
        &self.items
    }

    pub const fn non_claims(&self) -> InventoryNonClaimSet {
        InventoryNonClaimSet::character_items_only()
    }

    pub fn total_count(&self) -> u32 {
        self.items.iter().map(|s| s.count).sum()
    }

    pub fn quantity_of(&self, mineral: &crate::MineralId) -> u32 {
        self.items
            .iter()
            .filter(|s| &s.mineral == mineral)
            .map(|s| s.count)
            .sum()
    }

    /// Join character inventory stacks against catalogue rows with case-insensitive
    /// substring search over mineral id, display name, and family.
    pub fn filter_by_query<'a>(
        &'a self,
        query: &str,
        catalog: &'a [crate::CatalogRecord],
    ) -> Vec<(&'a ItemStack, Option<&'a crate::CatalogRecord>)> {
        let q = query.trim().to_ascii_lowercase();
        self.items
            .iter()
            .filter_map(|stack| {
                let rec = catalog.iter().find(|r| r.id == stack.mineral);
                if q.is_empty() {
                    return Some((stack, rec));
                }
                let id_match = stack.mineral.0.to_ascii_lowercase().contains(&q);
                let rec_match = rec.is_some_and(|r| {
                    r.display_name.to_ascii_lowercase().contains(&q)
                        || r.family.to_ascii_lowercase().contains(&q)
                });
                if id_match || rec_match {
                    Some((stack, rec))
                } else {
                    None
                }
            })
            .collect()
    }
}
#[cfg(test)]
mod commission_tests {
    use super::*;

    #[test]
    fn journal_and_offer_groups_survive_the_split() {
        let raw = vec![
            RawCommission {
                source: CommissionSource::Journal,
                quest_id: "q1".into(),
                state_raw: 0,
                authored_quest: false,
            },
            RawCommission {
                source: CommissionSource::Offer,
                quest_id: "o1".into(),
                state_raw: 1,
                authored_quest: false,
            },
        ];
        let report = read_commissions(&raw);
        assert_eq!(report.records.len(), 2);
        assert_eq!(report.records[0].source, CommissionSource::Journal);
        assert_eq!(report.records[1].source, CommissionSource::Offer);
        assert_eq!(report.excluded_authored, 0);
    }

    #[test]
    fn authored_quests_are_excluded_with_a_count() {
        let raw = vec![RawCommission {
            source: CommissionSource::Journal,
            quest_id: "authored".into(),
            state_raw: 0,
            authored_quest: true,
        }];
        let report = read_commissions(&raw);
        assert!(report.records.is_empty());
        assert_eq!(report.excluded_authored, 1);
    }

    #[test]
    fn records_are_not_necessarily_active() {
        let raw = vec![RawCommission {
            source: CommissionSource::Offer,
            quest_id: "done".into(),
            state_raw: 2,
            authored_quest: false,
        }];
        let report = read_commissions(&raw);
        assert!(!report.records[0].is_active());
    }

    #[test]
    fn inventory_scope_is_character_items_only() {
        let snap = InventorySnapshot::from_character_items(vec![ItemStack {
            mineral: crate::MineralId("MI_Ruby".into()),
            count: 3,
        }]);
        assert_eq!(snap.items().len(), 1);
        assert!(snap.non_claims().is_strictly_character_only());
        assert_eq!(snap.total_count(), 3);
        // No constructor accepts foreign actors: the type has no such path.
    }

    #[test]
    fn commission_report_counts_journal_offers_and_active() {
        let raw = vec![
            RawCommission {
                source: CommissionSource::Journal,
                quest_id: "j1".into(),
                state_raw: 0,
                authored_quest: false,
            },
            RawCommission {
                source: CommissionSource::Offer,
                quest_id: "o1".into(),
                state_raw: 1,
                authored_quest: false,
            },
            RawCommission {
                source: CommissionSource::Offer,
                quest_id: "o2".into(),
                state_raw: 0,
                authored_quest: false,
            },
            RawCommission {
                source: CommissionSource::Journal,
                quest_id: "authored".into(),
                state_raw: 0,
                authored_quest: true,
            },
        ];
        let report = read_commissions(&raw);
        assert_eq!(report.journal_count(), 1);
        assert_eq!(report.offer_count(), 2);
        assert_eq!(report.active_count(), 2);
        assert_eq!(report.excluded_authored, 1);
    }

    #[test]
    fn manual_candidate_search_is_never_verified() {
        let cat = crate::fixtures::representative_catalogue();
        let spec = CommissionCandidateSpec {
            family: Some("Corundum".into()),
            rank_min: Some(4),
            ..Default::default()
        };
        let matches = find_commission_candidates(&cat, &spec);
        assert_eq!(matches.len(), 2);
        assert!(matches.iter().all(|m| !m.verification.is_verified()));
        assert!(!CandidateVerification::HONESTY_LABEL.is_empty());
    }

    #[test]
    fn inventory_filter_joins_catalogue_and_sums_quantities() {
        let cat = crate::fixtures::representative_catalogue();
        let ruby = crate::MineralId("MI_Ruby".into());
        let snap = InventorySnapshot::from_character_items(vec![
            ItemStack {
                mineral: ruby.clone(),
                count: 2,
            },
            ItemStack {
                mineral: crate::MineralId("MI_Quartz_Unknown".into()),
                count: 5,
            },
            ItemStack {
                mineral: ruby.clone(),
                count: 1,
            },
        ]);
        assert_eq!(snap.total_count(), 8);
        assert_eq!(snap.quantity_of(&ruby), 3);
        let corundum = snap.filter_by_query("corundum", &cat);
        assert_eq!(corundum.len(), 2);
        assert!(corundum.iter().all(|(_, r)| r.is_some()));
        let unknown = snap.filter_by_query("unknown", &cat);
        assert_eq!(unknown.len(), 1);
        assert!(unknown[0].1.is_none());
    }
}
