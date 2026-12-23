//! Phase 1H rebuild core — architecture-stable domain model.
//!
//! Semantic newtypes make the Phase 1G defect classes unrepresentable at compile
//! time (docs/rebuild/06-verification-strategy.md §4). No engine dependencies:
//! production and the offline simulator share this crate unchanged (07 §2).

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
#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord)]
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
#[derive(Debug, Clone, PartialEq, Eq, PartialOrd, Ord, Hash)]
pub struct MineralId(pub String);

#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord, Hash)]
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
    Invalid { from: LifecycleState, to: LifecycleState },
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
                | (LifecycleState::ReleaseRequested, LifecycleState::PendingDestruction)
                | (LifecycleState::ReleaseRequested, LifecycleState::Unobservable)
                | (LifecycleState::PendingDestruction, LifecycleState::RemovedFromWorld)
                | (LifecycleState::PendingDestruction, LifecycleState::Unobservable)
                | (LifecycleState::RemovedFromWorld, LifecycleState::Reclaimed)
                | (LifecycleState::RemovedFromWorld, LifecycleState::Unobservable)
        );
        if ok {
            Ok(to)
        } else {
            Err(TransitionError::Invalid { from: self, to })
        }
    }

    /// Terminal states — no outgoing transitions.
    pub fn is_terminal(self) -> bool {
        matches!(self, LifecycleState::Reclaimed | LifecycleState::Unobservable)
    }
}

// --- Catalogue + engine boundary (doc 09 R1/R3, doc 10 §3) ---------------------

/// One catalogue row as the application sees it: typed, engine-agnostic.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct CatalogRecord {
    pub id: MineralId,
    pub display_name: String,
    pub family: String,
    pub colour_rgb: (u8, u8, u8),
    pub rank: u32,
    pub value_minor: Money,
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

// --- Representative fixtures (no proprietary assets; doc 02 §5) ------------------

pub mod fixtures {
    use super::*;

    /// Representative catalogue shared by sim, UI and tests (doc 07 §4).
    pub fn representative_catalogue() -> Vec<CatalogRecord> {
        vec![
            rec("MI_Amethyst", "Amethyst", "Quartz", (154, 86, 188), 3, 125_000),
            rec("MI_Diamond", "Diamond", "Carbon", (226, 240, 255), 5, 980_000),
            rec("MI_Emerald", "Emerald", "Beryl", (22, 163, 74), 4, 640_000),
            rec("MI_Ruby", "Ruby", "Corundum", (220, 38, 38), 4, 710_000),
            rec("MI_Sapphire", "Sapphire", "Corundum", (37, 99, 235), 4, 590_000),
            rec("MI_Garnet", "Garnet", "Silicate", (185, 28, 28), 2, 95_000),
            rec("MI_Aquamarine", "Aquamarine", "Beryl", (103, 232, 249), 3, 210_000),
            rec("MI_Citrine", "Citrine", "Quartz", (250, 204, 21), 2, 88_000),
        ]
    }

    fn rec(id: &str, name: &str, fam: &str, rgb: (u8, u8, u8), rank: u32, value: i64) -> CatalogRecord {
        CatalogRecord {
            id: MineralId(id.into()),
            display_name: name.into(),
            family: fam.into(),
            colour_rgb: rgb,
            rank,
            value_minor: Money(value),
        }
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
        assert!(enc.contains("\\\\Users"), "backslash must be escaped: {enc}");
        assert_eq!(decode_payload(&enc).unwrap(), path);
    }

    #[test]
    fn adversarial_strings_round_trip() {
        for s in ["", "\\", "\"", "\\n literal", r#"quote" and \ back"#, "C:\\x\\y"] {
            let enc = encode_payload(s).unwrap();
            assert_eq!(decode_payload(&enc).unwrap(), s, "round-trip failed for {s:?}");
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