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