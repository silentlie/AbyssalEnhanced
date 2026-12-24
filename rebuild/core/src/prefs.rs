//! Session preferences (#41): two remembered preferences, explicit save, atomic write
//! with backup, invalid file → defaults, never crash. Strict schema (≤4 KB, exact key
//! set) per the legacy rule, re-expressed with serde instead of regex + rename dance.

use std::path::Path;

use serde::{Deserialize, Serialize};

/// Hard size cap for a preferences file (#41 strict schema: ≤4 KB).
pub const PREFS_MAX_BYTES: usize = 4 * 1024;

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize, Default)]
#[serde(deny_unknown_fields)]
pub struct SessionPrefs {
    /// rememberFilters — keep the last filter algebra across sessions.
    pub remember_filters: bool,
    /// defaultLicenceOnly — availability filter defaults to eligible-only.
    pub default_licence_only: bool,
}

#[derive(Debug)]
pub enum PrefsError {
    TooLarge { len: usize },
    Malformed(String),
    Io(std::io::Error),
}

impl From<std::io::Error> for PrefsError {
    fn from(e: std::io::Error) -> Self {
        PrefsError::Io(e)
    }
}

impl std::fmt::Display for PrefsError {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        match self {
            PrefsError::TooLarge { len } => write!(f, "preferences file too large ({len} B)"),
            PrefsError::Malformed(m) => write!(f, "malformed preferences: {m}"),
            PrefsError::Io(e) => write!(f, "io error: {e}"),
        }
    }
}

fn decode(text: &str) -> Result<SessionPrefs, PrefsError> {
    if text.len() > PREFS_MAX_BYTES {
        return Err(PrefsError::TooLarge { len: text.len() });
    }
    serde_json::from_str(text).map_err(|e| PrefsError::Malformed(e.to_string()))
}

impl SessionPrefs {
    /// Load with the #41 guarantee: ANY problem (missing, oversized, malformed,
    /// unknown key, wrong type) yields defaults. Never panics, never propagates.
    pub fn load(path: &Path) -> Self {
        std::fs::read_to_string(path)
            .ok()
            .and_then(|text| decode(&text).ok())
            .unwrap_or_default()
    }

    /// Strict load for tests/UI that want to distinguish "defaults" from "file error".
    pub fn load_strict(path: &Path) -> Result<Self, PrefsError> {
        let text = std::fs::read_to_string(path)?;
        decode(&text)
    }

    /// Explicit save (#41): atomic write (temp + rename) with a `.bak` backup of the
    /// previous file. Returns the error rather than swallowing it — callers decide.
    pub fn save(&self, path: &Path) -> Result<(), PrefsError> {
        let text = serde_json::to_string(self).map_err(|e| PrefsError::Malformed(e.to_string()))?;
        if text.len() > PREFS_MAX_BYTES {
            return Err(PrefsError::TooLarge { len: text.len() });
        }
        if path.exists() {
            let backup = path.with_extension("json.bak");
            let _ = std::fs::copy(path, backup);
        }
        let tmp = path.with_extension("json.tmp");
        std::fs::write(&tmp, &text)?;
        std::fs::rename(&tmp, path)?;
        Ok(())
    }
}
#[cfg(test)]
mod prefs_tests {
    use super::*;
    use std::path::PathBuf;

    fn tmp_path(tag: &str) -> PathBuf {
        let mut p = std::env::temp_dir();
        p.push(format!("ale_prefs_{tag}_{}.json", std::process::id()));
        p
    }

    #[test]
    fn missing_or_invalid_files_yield_defaults_never_crash() {
        let missing = tmp_path("missing");
        assert_eq!(SessionPrefs::load(&missing), SessionPrefs::default());
        let bad = tmp_path("bad");
        std::fs::write(&bad, "{not json").unwrap();
        assert_eq!(SessionPrefs::load(&bad), SessionPrefs::default());
        let wrong_type = tmp_path("wrongtype");
        std::fs::write(
            &wrong_type,
            r#"{"remember_filters": 1, "default_licence_only": true}"#,
        )
        .unwrap();
        assert_eq!(SessionPrefs::load(&wrong_type), SessionPrefs::default());
        let unknown_key = tmp_path("unknownkey");
        std::fs::write(
            &unknown_key,
            r#"{"remember_filters": true, "default_licence_only": false, "extra": 1}"#,
        )
        .unwrap();
        assert_eq!(SessionPrefs::load(&unknown_key), SessionPrefs::default());
        let oversized = tmp_path("oversized");
        std::fs::write(&oversized, "x".repeat(PREFS_MAX_BYTES + 1)).unwrap();
        assert_eq!(SessionPrefs::load(&oversized), SessionPrefs::default());
        let _ = std::fs::remove_file(&bad);
        let _ = std::fs::remove_file(&wrong_type);
        let _ = std::fs::remove_file(&unknown_key);
        let _ = std::fs::remove_file(&oversized);
    }

    #[test]
    fn strict_load_reports_errors_the_lenient_load_hides() {
        let bad = tmp_path("strictbad");
        std::fs::write(&bad, "{not json").unwrap();
        assert!(SessionPrefs::load_strict(&bad).is_err());
        let _ = std::fs::remove_file(&bad);
    }

    #[test]
    fn explicit_save_round_trips_with_backup_and_no_temp_left() {
        let p = tmp_path("roundtrip");
        let prefs = SessionPrefs {
            remember_filters: true,
            default_licence_only: true,
        };
        prefs.save(&p).unwrap();
        assert_eq!(SessionPrefs::load(&p), prefs);
        // second save creates a backup of the previous file
        let prefs2 = SessionPrefs {
            remember_filters: false,
            default_licence_only: true,
        };
        prefs2.save(&p).unwrap();
        assert_eq!(SessionPrefs::load(&p), prefs2);
        let bak = p.with_extension("json.bak");
        assert!(bak.exists());
        let tmp = p.with_extension("json.tmp");
        assert!(!tmp.exists(), "atomic write must not leave temp files");
        let _ = std::fs::remove_file(&p);
        let _ = std::fs::remove_file(&bak);
    }
}
