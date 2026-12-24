//! Export contract (#31): timestamped, review-before-sharing JSON as a Rust
//! serialization contract with an explicit schema version.

use serde::{Deserialize, Serialize};

use crate::{commissions::CommissionReadReport, CatalogRecord};

/// Current export schema version. Bumping is a deliberate contract change; old
/// bundles fail loudly on load instead of silently misreading fields.
pub const EXPORT_SCHEMA_VERSION: u32 = 1;

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct ExportBundle {
    pub schema_version: u32,
    /// Caller-supplied unix ms timestamp (core stays deterministic; the clock is
    /// injected by the caller — review-before-sharing needs a real timestamp).
    pub generated_unix_ms: u64,
    pub catalogue: Vec<CatalogRecord>,
    pub commissions: CommissionReadReport,
    pub notes: Vec<String>,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum ExportError {
    UnsupportedVersion { found: u32 },
    Malformed(String),
}

impl ExportBundle {
    pub fn new(
        generated_unix_ms: u64,
        catalogue: Vec<CatalogRecord>,
        commissions: CommissionReadReport,
        notes: Vec<String>,
    ) -> Self {
        Self {
            schema_version: EXPORT_SCHEMA_VERSION,
            generated_unix_ms,
            catalogue,
            commissions,
            notes,
        }
    }

    pub fn to_json(&self) -> Result<String, ExportError> {
        serde_json::to_string_pretty(self).map_err(|e| ExportError::Malformed(e.to_string()))
    }

    /// Round-trip loader. Version mismatch is an ERROR, never a silent reinterpretation.
    pub fn from_json(text: &str) -> Result<Self, ExportError> {
        let bundle: Self =
            serde_json::from_str(text).map_err(|e| ExportError::Malformed(e.to_string()))?;
        if bundle.schema_version != EXPORT_SCHEMA_VERSION {
            return Err(ExportError::UnsupportedVersion {
                found: bundle.schema_version,
            });
        }
        Ok(bundle)
    }
}

/// Review-before-sharing gate (#31): the UI must obtain explicit confirmation before
/// writing an export; this helper models that gate so the rule lives in code.
pub fn export_review_gate(confirmed: bool) -> Result<(), &'static str> {
    if confirmed {
        Ok(())
    } else {
        Err("export requires explicit user confirmation (review-before-sharing)")
    }
}
#[cfg(test)]
mod export_tests {
    use super::*;
    use crate::fixtures;

    #[test]
    fn bundle_round_trips_with_schema_version() {
        let bundle = ExportBundle::new(
            1_700_000_000_000,
            fixtures::representative_catalogue(),
            Default::default(),
            vec!["note".into()],
        );
        let json = bundle.to_json().unwrap();
        let back = ExportBundle::from_json(&json).unwrap();
        assert_eq!(back, bundle);
        assert_eq!(back.schema_version, EXPORT_SCHEMA_VERSION);
    }

    #[test]
    fn version_mismatch_is_an_error_not_a_silent_read() {
        let mut bundle = ExportBundle::new(
            1,
            fixtures::representative_catalogue(),
            Default::default(),
            vec![],
        );
        bundle.schema_version = EXPORT_SCHEMA_VERSION + 1;
        let json = serde_json::to_string(&bundle).unwrap();
        assert!(matches!(
            ExportBundle::from_json(&json),
            Err(ExportError::UnsupportedVersion { .. })
        ));
    }

    #[test]
    fn review_gate_blocks_unconfirmed_exports() {
        assert!(export_review_gate(false).is_err());
        assert!(export_review_gate(true).is_ok());
    }
}
