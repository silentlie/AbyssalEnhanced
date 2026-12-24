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

// --- Inventory scope (#18): character items only ----------------------------------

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
        // No constructor accepts foreign actors: the type has no such path.
    }
}
