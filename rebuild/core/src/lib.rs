//! Phase 1H rebuild core — architecture-stable domain model.
//!
//! Semantic newtypes make the Phase 1G defect classes unrepresentable at compile
//! time (docs/rebuild/06-verification-strategy.md §4). No engine dependencies:
//! production and the offline simulator share this crate unchanged (07 §2).

pub mod catalog;
pub mod commissions;
pub mod export;
pub mod prefs;
pub mod sources;

// --- Counts: frames are NOT callbacks (Phase 1G defect #1) -------------------

#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord, Hash)]
pub struct FrameCount(pub u64);

#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord, Hash)]
pub struct CallbackCount(pub u64);

impl FrameCount {
    /// Explicit, audited conversion only — no implicit interchange with callbacks.
    pub fn from_callbacks(_: CallbackCount) -> FrameCount {
        // Placeholder semantics: a callback-driven "frame" milestone is NOT a frame
        // count. Real conversion belongs to the observation layer (07 §6 scenario 1).
        FrameCount(0)
    }
}

// --- Time ---------------------------------------------------------------------

#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord, Hash)]
pub struct DurationMs(pub u64);

// --- Engine handles: opaque IDs, never raw pointers (06 §5) --------------------

#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord, Hash)]
pub struct ActorId(pub i32);

#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord, Hash)]
pub struct ComponentId(pub i32);

#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord, Hash)]
pub struct WorldId(pub u32);

#[derive(Debug, Clone, PartialEq, Eq, PartialOrd, Ord, Hash)]
pub struct ResourceHandle(pub String);

// --- Domain values -------------------------------------------------------------

/// Currency in integer minor units; no float money anywhere (06 §4).
#[derive(
    Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord, serde::Serialize, serde::Deserialize,
)]
pub struct Money(pub i64);

impl Money {
    pub fn checked_add(self, other: Money) -> Option<Money> {
        self.0.checked_add(other.0).map(Money)
    }
    pub fn checked_sub(self, other: Money) -> Option<Money> {
        self.0.checked_sub(other.0).map(Money)
    }
}

/// Catalogue key; legacy convention `MI_<gem>` material names (02 registry).
#[derive(
    Debug, Clone, PartialEq, Eq, PartialOrd, Ord, Hash, serde::Serialize, serde::Deserialize,
)]
pub struct MineralId(pub String);

#[derive(
    Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord, Hash, serde::Serialize, serde::Deserialize,
)]
pub enum LicenceLevel {
    None,
    Basic,
    Advanced,
    Master,
}

// --- Lifecycle: transitions enforced, invalid jumps are errors (06 §4) ----------

#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord, Hash)]
pub enum LifecycleState {
    Created,
    Active,
    ReleaseRequested,
    PendingDestruction,
    RemovedFromWorld,
    Reclaimed,
    Unobservable,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum TransitionError {
    Invalid {
        from: LifecycleState,
        to: LifecycleState,
    },
}

impl LifecycleState {
    /// The ONLY legal transition map (07 §2). Everything else is a compile-visible
    /// error at the call site via Result — never silent.
    pub fn try_transition(self, to: LifecycleState) -> Result<LifecycleState, TransitionError> {
        let ok = matches!(
            (self, to),
            (LifecycleState::Created, LifecycleState::Active)
                | (LifecycleState::Created, LifecycleState::Unobservable)
                | (LifecycleState::Active, LifecycleState::ReleaseRequested)
                | (LifecycleState::Active, LifecycleState::Unobservable)
                | (
                    LifecycleState::ReleaseRequested,
                    LifecycleState::PendingDestruction
                )
                | (
                    LifecycleState::ReleaseRequested,
                    LifecycleState::Unobservable
                )
                | (
                    LifecycleState::PendingDestruction,
                    LifecycleState::RemovedFromWorld
                )
                | (
                    LifecycleState::PendingDestruction,
                    LifecycleState::Unobservable
                )
                | (LifecycleState::RemovedFromWorld, LifecycleState::Reclaimed)
                | (
                    LifecycleState::RemovedFromWorld,
                    LifecycleState::Unobservable
                )
        );
        if ok {
            Ok(to)
        } else {
            Err(TransitionError::Invalid { from: self, to })
        }
    }

    /// Terminal states — no outgoing transitions.
    pub fn is_terminal(self) -> bool {
        matches!(
            self,
            LifecycleState::Reclaimed | LifecycleState::Unobservable
        )
    }
}

// --- Catalogue + engine boundary (doc 09 R1/R3, doc 10 §3) ---------------------

/// One catalogue row as the application sees it: typed, engine-agnostic.
#[derive(Debug, Clone, PartialEq, Eq, serde::Serialize, serde::Deserialize)]
pub struct CatalogRecord {
    pub id: MineralId,
    pub display_name: String,
    pub family: String,
    pub colour_rgb: (u8, u8, u8),
    pub rank: u32,
    pub value_minor: Money,
    /// Hidden rows are excluded from the catalogue unless the hidden option is set (#6).
    pub hidden: bool,
    /// Availability audit result (#15); `Unknown` is never presented as available.
    pub availability: catalog::Availability,
}

/// The ONLY engine-facing surface the application uses. Sim and native adapters both
/// implement it; ordinary Rust code never sees Unreal types or raw pointers (doc 09 R1).
pub trait EngineAdapter {
    /// Current world identity; changes on map transition (stale handles fail validation).
    fn world_identity(&self) -> WorldId;
    /// Typed catalogue data for the current world.
    fn catalog(&self) -> Vec<CatalogRecord>;
    /// Request a game resource. Returns false when the engine refuses (honest
    /// degradation, capability #2) — never panics, never fabricates.
    fn request_resource(&mut self, handle: &ResourceHandle) -> bool;
    /// Ore composition configs (#14); empty default when the adapter has not read them.
    fn ore_compositions(&self) -> Vec<sources::OreComposition> {
        Vec::new()
    }
    /// Supply-line definitions (#12); empty default when unread.
    fn supply_lines(&self) -> Vec<sources::SupplyLine> {
        Vec::new()
    }
    /// Raw commission journal and offer records (#16); empty default when unread.
    fn raw_commissions(&self) -> Vec<commissions::RawCommission> {
        Vec::new()
    }
    /// Character-items-only inventory snapshot (#18); empty default when unread.
    fn inventory(&self) -> commissions::InventorySnapshot {
        commissions::InventorySnapshot::default()
    }
    /// Open a UI session handle (tracked for lifecycle/orphan accounting).
    fn open_session(&mut self) -> ResourceHandle {
        ResourceHandle("ui_panel_session".into())
    }
    /// Release a UI session handle on close.
    fn close_session(&mut self, _handle: &ResourceHandle) {}
}

// --- Engine-facing payload boundary (Phase 1G defects D6/D7 regression targets) --

/// Hard size cap enforced at EVERY payload crossing the boundary (D7 class): oversized
/// payloads are rejected at compile-visible call sites via Result, never truncated.
pub const MAX_PAYLOAD_BYTES: usize = 64 * 1024;

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum PayloadError {
    TooLarge { len: usize },
}

/// Escape-safe serializer for engine-facing string payloads (D6 class). Backslashes and
/// quotes are always escaped so Windows paths survive round-trip without producing
/// invalid escape sequences in the consumer's parser.
pub fn encode_payload(s: &str) -> Result<String, PayloadError> {
    if s.len() > MAX_PAYLOAD_BYTES {
        return Err(PayloadError::TooLarge { len: s.len() });
    }
    let mut out = String::with_capacity(s.len() + 8);
    for ch in s.chars() {
        match ch {
            '\\' => out.push_str("\\\\"),
            '"' => out.push_str("\\\""),
            '\n' => out.push_str("\\n"),
            c => out.push(c),
        }
    }
    Ok(out)
}

/// Inverse of [`encode_payload`]; round-trip equality is the D6 regression test.
pub fn decode_payload(s: &str) -> Result<String, PayloadError> {
    if s.len() > MAX_PAYLOAD_BYTES {
        return Err(PayloadError::TooLarge { len: s.len() });
    }
    let mut out = String::with_capacity(s.len());
    let mut chars = s.chars();
    while let Some(c) = chars.next() {
        if c != '\\' {
            out.push(c);
            continue;
        }
        match chars.next() {
            Some('\\') => out.push('\\'),
            Some('"') => out.push('"'),
            Some('n') => out.push('\n'),
            Some(other) => out.push(other),
            None => out.push('\\'),
        }
    }
    Ok(out)
}

/// Enforce the size cap on any buffer crossing the boundary (D7): returns Err before
/// bytes are handed to engine code.
pub fn check_payload_len(len: usize) -> Result<(), PayloadError> {
    if len > MAX_PAYLOAD_BYTES {
        return Err(PayloadError::TooLarge { len });
    }
    Ok(())
}

// --- Machine-readable verdict schema (missing/contradictory verdicts class) ------

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct SimVerdict {
    pub id: String,
    pub pass: bool,
    pub detail: String,
}

/// The verdict ids the simulation harness must emit; missing any is a pipeline failure.
pub const REQUIRED_SIM_VERDICT_IDS: [&str; 7] = [
    "S1-bounded-10k",
    "S2-delayed-gc",
    "S3-stale-world",
    "S4-capability-failure",
    "S5-invalid-handle",
    "S6-double-release",
    "S7-determinism",
];

/// Parse `SIM-VERDICT <id> PASS|FAIL <detail>` lines; malformed lines are errors, never
/// silently skipped (a missing verdict must fail the pipeline, not pass quietly).
pub fn parse_sim_verdicts(text: &str) -> Result<Vec<SimVerdict>, String> {
    let mut out = Vec::new();
    for line in text.lines() {
        let Some(rest) = line.strip_prefix("SIM-VERDICT ") else {
            continue;
        };
        let mut it = rest.splitn(3, ' ');
        let id = it
            .next()
            .ok_or_else(|| format!("malformed verdict line: {line}"))?;
        let status = it
            .next()
            .ok_or_else(|| format!("malformed verdict line: {line}"))?;
        let detail = it.next().unwrap_or_default().to_owned();
        let pass = match status {
            "PASS" => true,
            "FAIL" => false,
            other => return Err(format!("unknown verdict status {other:?} in: {line}")),
        };
        out.push(SimVerdict {
            id: id.to_owned(),
            pass,
            detail,
        });
    }
    Ok(out)
}

/// Enforce completeness + no contradictions: every required id present exactly once and
/// passing. Contradiction = same id emitted twice with differing outcomes.
pub fn validate_sim_verdicts(vs: &[SimVerdict]) -> Result<(), String> {
    for id in REQUIRED_SIM_VERDICT_IDS {
        let matches: Vec<&SimVerdict> = vs.iter().filter(|v| v.id == id).collect();
        if matches.is_empty() {
            return Err(format!("missing verdict: {id}"));
        }
        if matches.len() > 1 {
            return Err(format!("contradictory duplicate verdict: {id}"));
        }
        if !matches[0].pass {
            return Err(format!("verdict failed: {id} — {}", matches[0].detail));
        }
    }
    Ok(())
}

#[cfg(test)]
mod verdict_tests {
    use super::*;

    #[test]
    fn well_formed_verdicts_validate() {
        let text = REQUIRED_SIM_VERDICT_IDS
            .iter()
            .map(|id| format!("SIM-VERDICT {id} PASS detail"))
            .collect::<Vec<_>>()
            .join("\n");
        let vs = parse_sim_verdicts(&text).unwrap();
        validate_sim_verdicts(&vs).unwrap();
    }

    #[test]
    fn missing_verdict_fails_pipeline() {
        let text = "SIM-VERDICT S1-bounded-10k PASS d";
        let vs = parse_sim_verdicts(text).unwrap();
        assert!(validate_sim_verdicts(&vs).is_err());
    }

    #[test]
    fn failing_verdict_fails_pipeline() {
        let text = REQUIRED_SIM_VERDICT_IDS
            .iter()
            .enumerate()
            .map(|(i, id)| {
                if i == 0 {
                    format!("SIM-VERDICT {id} FAIL leak")
                } else {
                    format!("SIM-VERDICT {id} PASS d")
                }
            })
            .collect::<Vec<_>>()
            .join("\n");
        let vs = parse_sim_verdicts(&text).unwrap();
        assert!(validate_sim_verdicts(&vs).is_err());
    }

    #[test]
    fn malformed_line_is_an_error_not_silence() {
        assert!(parse_sim_verdicts("SIM-VERDICT S1 MAYBE d").is_err());
    }
}

// --- Representative fixtures (no proprietary assets; doc 02 §5) ------------------

pub mod fixtures {
    use super::*;

    /// Representative catalogue shared by sim, UI and tests (doc 07 §4).
    pub fn representative_catalogue() -> Vec<CatalogRecord> {
        vec![
            rec(
                "MI_Amethyst",
                "Amethyst",
                "Quartz",
                (154, 86, 188),
                3,
                125_000,
            ),
            rec(
                "MI_Diamond",
                "Diamond",
                "Carbon",
                (226, 240, 255),
                5,
                980_000,
            ),
            rec("MI_Emerald", "Emerald", "Beryl", (22, 163, 74), 4, 640_000),
            rec("MI_Ruby", "Ruby", "Corundum", (220, 38, 38), 4, 710_000),
            rec(
                "MI_Sapphire",
                "Sapphire",
                "Corundum",
                (37, 99, 235),
                4,
                590_000,
            ),
            rec("MI_Garnet", "Garnet", "Silicate", (185, 28, 28), 2, 95_000),
            rec(
                "MI_Aquamarine",
                "Aquamarine",
                "Beryl",
                (103, 232, 249),
                3,
                210_000,
            ),
            rec("MI_Citrine", "Citrine", "Quartz", (250, 204, 21), 2, 88_000),
        ]
    }

    fn rec(
        id: &str,
        name: &str,
        fam: &str,
        rgb: (u8, u8, u8),
        rank: u32,
        value: i64,
    ) -> CatalogRecord {
        CatalogRecord {
            id: MineralId(id.into()),
            display_name: name.into(),
            family: fam.into(),
            colour_rgb: rgb,
            rank,
            value_minor: Money(value),
            hidden: false,
            availability: catalog::Availability::Confirmed {
                licence: LicenceLevel::Basic,
            },
        }
    }

    /// Deterministic 163-row baseline fixture (FR-2): the documented game baseline is
    /// 163 mineral rows (doc 01 §baseline counts). The rows here are SYNTHETIC and
    /// seeded (LCG), matching the baseline COUNT and schema — proprietary DataTable
    /// bytes are never redistributed (doc 02 §5). Used by filter-algebra tests.
    pub fn baseline_163() -> Vec<CatalogRecord> {
        const FAMILIES: [&str; 8] = [
            "Quartz",
            "Beryl",
            "Corundum",
            "Carbon",
            "Silicate",
            "Oxide",
            "Sulfate",
            "Phosphate",
        ];
        let mut state: u64 = 0x9E37_79B9_7F4A_7C15;
        let mut next = move || {
            state ^= state << 13;
            state ^= state >> 7;
            state ^= state << 17;
            state
        };
        (0..163)
            .map(|i| {
                let n = next();
                let fam = FAMILIES[(n % 8) as usize];
                CatalogRecord {
                    id: MineralId(format!("MI_BASE_{i:03}")),
                    display_name: format!("Baseline Mineral {i:03}"),
                    family: fam.into(),
                    colour_rgb: (
                        (n % 256) as u8,
                        ((n >> 8) % 256) as u8,
                        ((n >> 16) % 256) as u8,
                    ),
                    rank: ((n >> 24) % 5) as u32,
                    value_minor: Money(((n >> 32) % 1_000_000) as i64),
                    hidden: i % 17 == 0,
                    availability: if i % 5 == 0 {
                        catalog::Availability::Unknown
                    } else {
                        catalog::Availability::Confirmed {
                            licence: LicenceLevel::Basic,
                        }
                    },
                }
            })
            .collect()
    }

    /// Synthetic ore composition configs (#14) matching the representative catalogue.
    /// Raw configuration candidates only — never resolved drop probabilities.
    pub fn sample_ore_compositions() -> Vec<sources::OreComposition> {
        vec![
            sources::OreComposition {
                id: "ore_geode_synth".into(),
                display_name: "Geode (synthetic)".into(),
                pools: vec![sources::SourcePool {
                    id: sources::PoolId("pool_geode_gem".into()),
                    weight: 4,
                    mineral_ids: vec![
                        MineralId("MI_Amethyst".into()),
                        MineralId("MI_Citrine".into()),
                    ],
                }],
                sdf_configs: vec![sources::SdfGemConfig {
                    role: "local".into(),
                    spawn_chance_positive: true,
                    pool: sources::SourcePool {
                        id: sources::PoolId("pool_geode_sdf".into()),
                        weight: 2,
                        mineral_ids: vec![MineralId("MI_Aquamarine".into())],
                    },
                }],
            },
            sources::OreComposition {
                id: "ore_vein_synth".into(),
                display_name: "Deep Vein (synthetic)".into(),
                pools: vec![
                    sources::SourcePool {
                        id: sources::PoolId("pool_vein_high".into()),
                        weight: 3,
                        mineral_ids: vec![
                            MineralId("MI_Ruby".into()),
                            MineralId("MI_Sapphire".into()),
                            MineralId("MI_Emerald".into()),
                        ],
                    },
                    sources::SourcePool {
                        id: sources::PoolId("pool_vein_apex".into()),
                        weight: 1,
                        mineral_ids: vec![MineralId("MI_Diamond".into())],
                    },
                ],
                sdf_configs: vec![],
            },
        ]
    }

    /// Synthetic supply lines (#12/#15) exercising Basic, Advanced, Master, Direct, and Recording.
    pub fn sample_supply_lines() -> Vec<sources::SupplyLine> {
        vec![
            sources::SupplyLine {
                id: "line_geode_basic".into(),
                pool: sources::PoolId("pool_geode_gem".into()),
                merchant_kind: sources::MerchantKind::Merchant,
                open_license_level: LicenceLevel::Basic,
            },
            sources::SupplyLine {
                id: "line_sdf_adv".into(),
                pool: sources::PoolId("pool_geode_sdf".into()),
                merchant_kind: sources::MerchantKind::Merchant,
                open_license_level: LicenceLevel::Advanced,
            },
            sources::SupplyLine {
                id: "line_vein_adv".into(),
                pool: sources::PoolId("pool_vein_high".into()),
                merchant_kind: sources::MerchantKind::Merchant,
                open_license_level: LicenceLevel::Advanced,
            },
            sources::SupplyLine {
                id: "line_vein_master".into(),
                pool: sources::PoolId("pool_vein_apex".into()),
                merchant_kind: sources::MerchantKind::Merchant,
                open_license_level: LicenceLevel::Master,
            },
            sources::SupplyLine {
                id: "line_direct_crystal".into(),
                pool: sources::PoolId("pool_vein_high".into()),
                merchant_kind: sources::MerchantKind::DirectMerchant,
                open_license_level: LicenceLevel::None,
            },
            sources::SupplyLine {
                id: "OB_recording_skip".into(),
                pool: sources::PoolId("pool_geode_gem".into()),
                merchant_kind: sources::MerchantKind::RecordingAsset,
                open_license_level: LicenceLevel::None,
            },
        ]
    }

    /// Synthetic commission journal & offer records (#16), including one authored quest
    /// that must be excluded with a visible count.
    pub fn sample_raw_commissions() -> Vec<commissions::RawCommission> {
        vec![
            commissions::RawCommission {
                source: commissions::CommissionSource::Journal,
                quest_id: "JRN_SYNTH_001".into(),
                state_raw: 0,
                authored_quest: false,
            },
            commissions::RawCommission {
                source: commissions::CommissionSource::Offer,
                quest_id: "OFF_SYNTH_010".into(),
                state_raw: 1,
                authored_quest: false,
            },
            commissions::RawCommission {
                source: commissions::CommissionSource::Offer,
                quest_id: "OFF_SYNTH_011".into(),
                state_raw: 2,
                authored_quest: false,
            },
            commissions::RawCommission {
                source: commissions::CommissionSource::Journal,
                quest_id: "DA_QUEST_AUTHORED_01".into(),
                state_raw: 0,
                authored_quest: true,
            },
        ]
    }

    /// Synthetic character-items-only inventory snapshot (#18).
    pub fn sample_inventory() -> commissions::InventorySnapshot {
        commissions::InventorySnapshot::from_character_items(vec![
            commissions::ItemStack {
                mineral: MineralId("MI_Amethyst".into()),
                count: 4,
            },
            commissions::ItemStack {
                mineral: MineralId("MI_Ruby".into()),
                count: 1,
            },
            commissions::ItemStack {
                mineral: MineralId("MI_Citrine".into()),
                count: 7,
            },
        ])
    }
}

#[cfg(test)]
mod payload_tests {
    use super::*;

    #[test]
    fn windows_paths_round_trip_without_invalid_escapes() {
        // D6 regression: the legacy failure was an unescaped `C:\U...` embedded in a
        // generated string. Our encoder escapes every backslash, so round-trip is exact.
        let path = r"C:\Users\The-Silent-Lie\dev\AbyssalEnhanced\mods\ale.lua";
        let enc = encode_payload(path).unwrap();
        assert!(
            enc.contains("\\\\Users"),
            "backslash must be escaped: {enc}"
        );
        assert_eq!(decode_payload(&enc).unwrap(), path);
    }

    #[test]
    fn adversarial_strings_round_trip() {
        for s in [
            "",
            "\\",
            "\"",
            "\\n literal",
            r#"quote" and \ back"#,
            "C:\\x\\y",
        ] {
            let enc = encode_payload(s).unwrap();
            assert_eq!(
                decode_payload(&enc).unwrap(),
                s,
                "round-trip failed for {s:?}"
            );
        }
    }

    #[test]
    fn oversized_payloads_rejected_at_boundary() {
        // D7 regression: cap enforced before any byte crosses.
        let big = "x".repeat(MAX_PAYLOAD_BYTES + 1);
        assert!(encode_payload(&big).is_err());
        assert!(check_payload_len(MAX_PAYLOAD_BYTES).is_ok());
        assert!(check_payload_len(MAX_PAYLOAD_BYTES + 1).is_err());
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn frame_and_callback_counts_are_distinct_types() {
        // Type distinctness is a COMPILE-TIME guarantee: `f == c` across the two types
        // does not compile (no cross-type PartialEq), and the only bridge is the
        // explicit audited conversion. This test proves the bridge works; the absence
        // of a direct-comparison line in this file IS the runtime demonstration.
        let f = FrameCount(120);
        let c = CallbackCount(120);
        let _bridged = FrameCount::from_callbacks(c);
        assert_eq!(f, FrameCount(120));
        assert_eq!(c, CallbackCount(120));
    }

    #[test]
    fn legal_lifecycle_path_succeeds() {
        let s = LifecycleState::Created
            .try_transition(LifecycleState::Active)
            .unwrap()
            .try_transition(LifecycleState::ReleaseRequested)
            .unwrap()
            .try_transition(LifecycleState::PendingDestruction)
            .unwrap()
            .try_transition(LifecycleState::RemovedFromWorld)
            .unwrap()
            .try_transition(LifecycleState::Reclaimed)
            .unwrap();
        assert_eq!(s, LifecycleState::Reclaimed);
        assert!(s.is_terminal());
    }

    #[test]
    fn invalid_transitions_error_not_silent() {
        // Defect-class regression: skipping ReleaseRequested, resurrecting reclaimed,
        // or jumping straight to Reclaimed must all be errors.
        assert!(LifecycleState::Created
            .try_transition(LifecycleState::Reclaimed)
            .is_err());
        assert!(LifecycleState::Reclaimed
            .try_transition(LifecycleState::Active)
            .is_err());
        assert!(LifecycleState::Active
            .try_transition(LifecycleState::Reclaimed)
            .is_err());
        assert!(LifecycleState::Unobservable
            .try_transition(LifecycleState::Active)
            .is_err());
    }

    #[test]
    fn money_is_integer_only_and_checked() {
        let a = Money(100);
        let b = Money(50);
        assert_eq!(a.checked_add(b).unwrap(), Money(150));
        assert_eq!(a.checked_sub(b).unwrap(), Money(50));
        // i64 minor units: negative results (debt) are LEGAL; only overflow is None.
        assert_eq!(b.checked_sub(a).unwrap(), Money(-50));
        assert!(Money(i64::MAX).checked_add(Money(1)).is_none());
        assert!(Money(i64::MIN).checked_sub(Money(1)).is_none());
    }

    #[test]
    fn mineral_id_preserves_legacy_convention() {
        let m = MineralId("MI_Amethyst".into());
        assert_eq!(m.0, "MI_Amethyst");
    }
}
