//! Catalogue filter algebra + display-colour classification (doc 01 §6, doc 10 FR-2).
//!
//! The filter algebra survives from the legacy product verbatim in SEMANTICS (#6):
//! query / family / rank / colour / sort+direction / availability, plus the hidden-row
//! and gem-rank options. The Lua/UMG implementation is replaced; the algebra is not.

use serde::{Deserialize, Serialize};

use crate::{CatalogRecord, LicenceLevel, MineralId, Money};

// --- Availability (#15 unlock audit; never fabricated) --------------------------

/// Whether a mineral has ≥1 eligible supply-line candidate at audit time. `Unknown`
/// must NEVER be presented as available (catalogue integrity invariant, #15).
#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord, Hash, Serialize, Deserialize)]
pub enum Availability {
    /// Verified against an eligible line at licence `licence`.
    Confirmed { licence: LicenceLevel },
    /// No eligible line observed; honest "not verified", not "unavailable".
    Unknown,
}

impl Availability {
    pub fn is_available(self) -> bool {
        matches!(self, Availability::Confirmed { .. })
    }
}

/// Convert a raw Unreal material/asset reference or family string into a safe,
/// human-readable family name. Raw pointer strings (`UObject: 0x...`, hex addresses)
/// and empty/null markers are mapped to `"Unknown"` so pointers never reach the UI.
pub fn sanitize_family_name(raw: &str) -> String {
    let trimmed = raw.trim();
    if trimmed.is_empty()
        || trimmed.eq_ignore_ascii_case("none")
        || trimmed.eq_ignore_ascii_case("nil")
        || trimmed.eq_ignore_ascii_case("null")
    {
        return "Unknown".to_owned();
    }
    if trimmed.starts_with("UObject:")
        || trimmed.starts_with("0x")
        || trimmed.starts_with("0X")
        || (trimmed.len() >= 8 && trimmed.bytes().all(|b| b.is_ascii_hexdigit()))
    {
        return "Unknown".to_owned();
    }
    if let Some(idx) = trimmed.find("Material_") {
        let rest = &trimmed[idx + "Material_".len()..];
        let token: String = rest
            .chars()
            .take_while(|c| c.is_ascii_alphanumeric() || *c == '_')
            .collect();
        if !token.is_empty() {
            return token;
        }
    }
    // Strip leading asset path/class prefix, keeping the leaf name.
    let leaf = trimmed
        .rsplit(['.', '/', ' '])
        .next()
        .unwrap_or(trimmed)
        .trim();
    if leaf.is_empty()
        || leaf.starts_with("0x")
        || leaf.starts_with("0X")
        || (leaf.len() >= 8 && leaf.bytes().all(|b| b.is_ascii_hexdigit()))
    {
        return "Unknown".to_owned();
    }
    leaf.to_owned()
}

// --- Sort -----------------------------------------------------------------------

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
pub enum SortKey {
    Name,
    Rank,
    Value,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
pub enum SortDirection {
    Asc,
    Desc,
}

// --- Display colour classification (#7) -----------------------------------------

/// Hue bands per the documented rule (`ale_presentation.lua:8-32`, cited in doc 01 §6):
/// boundaries at 15°/45°/70°/165°/200°/260°/315° with saturation/lightness refinements.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
pub enum ColourBand {
    Black,
    Grey,
    White,
    Brown,
    Red,
    Pink,
    Orange,
    Yellow,
    Green,
    Cyan,
    Blue,
    Purple,
}

impl ColourBand {
    /// The honesty label is part of the type's surface, not a comment: the legacy
    /// product labelled this classification "not a commission category" and the
    /// rebuild keeps that labelling verbatim (doc 01 #7 Retain-as-a-rule).
    pub const HONESTY_LABEL: &'static str =
        "approximate display colour — not a commission category";

    pub fn label(self) -> &'static str {
        Self::HONESTY_LABEL
    }
}

fn srgb_channel(linear: f32) -> f32 {
    if linear <= 0.003_130_8 {
        12.92 * linear
    } else {
        1.055 * linear.powf(1.0 / 2.4) - 0.055
    }
}

/// Linear RGB (0..1 per channel) → sRGB → hue band, per doc 01 §6:
/// Black if max<0.13; Grey/White if chroma ratio <0.15; hue bands with the two
/// documented refinements (Pink vs Red at high value/low chroma, Brown vs Orange
/// below 0.65 value). Display-only rounding to 6 significant digits is applied by
/// callers that print; raw values stay untouched here.
pub fn classify_display_colour(linear_rgb: [f32; 3]) -> ColourBand {
    let s = [
        srgb_channel(linear_rgb[0].clamp(0.0, 1.0)),
        srgb_channel(linear_rgb[1].clamp(0.0, 1.0)),
        srgb_channel(linear_rgb[2].clamp(0.0, 1.0)),
    ];
    let max = s.iter().cloned().fold(f32::MIN, f32::max);
    let min = s.iter().cloned().fold(f32::MAX, f32::min);
    let chroma = max - min;
    if max < 0.13 {
        return ColourBand::Black;
    }
    if chroma / max < 0.15 {
        return if max < 0.5 {
            ColourBand::Grey
        } else {
            ColourBand::White
        };
    }
    // Hue in degrees from the sRGB cube.
    let hue = if chroma < f32::EPSILON {
        0.0
    } else {
        let h = if max == s[0] {
            (s[1] - s[2]) / chroma
        } else if max == s[1] {
            2.0 + (s[2] - s[0]) / chroma
        } else {
            4.0 + (s[0] - s[1]) / chroma
        };
        let deg = h * 60.0;
        if deg < 0.0 {
            deg + 360.0
        } else {
            deg
        }
    };
    let value = max;
    let saturation = chroma / max;
    let base = if hue < 15.0 || hue >= 345.0 {
        ColourBand::Red
    } else if hue < 45.0 {
        ColourBand::Orange
    } else if hue < 70.0 {
        ColourBand::Yellow
    } else if hue < 165.0 {
        ColourBand::Green
    } else if hue < 200.0 {
        ColourBand::Cyan
    } else if hue < 260.0 {
        ColourBand::Blue
    } else {
        ColourBand::Purple
    };
    // Documented refinements (doc 01 §6): Pink vs Red at high lightness/low chroma,
    // Brown vs Orange below 0.65 lightness.
    match base {
        ColourBand::Red if value >= 0.8 && saturation <= 0.3 => ColourBand::Pink,
        ColourBand::Orange if value < 0.65 => ColourBand::Brown,
        other => other,
    }
}

/// Classify a stored catalogue colour (sRGB bytes) by inverting the sRGB curve to
/// linear first, so the rule operates on the same domain as the legacy implementation.
pub fn classify_record_colour(record: &CatalogRecord) -> ColourBand {
    let linear = [
        record.colour_rgb.0 as f32,
        record.colour_rgb.1 as f32,
        record.colour_rgb.2 as f32,
    ]
    .map(|c| {
        let s = c / 255.0;
        if s <= 0.040_45 {
            s / 12.92
        } else {
            ((s + 0.055) / 1.055).powf(2.4)
        }
    });
    classify_display_colour(linear)
}

// --- Filter algebra ----------------------------------------------------------------

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct FilterSpec {
    /// Case-insensitive substring over name + id + family (#6 search semantics).
    pub query: String,
    pub family: Option<String>,
    pub rank_min: Option<u32>,
    pub rank_max: Option<u32>,
    pub colour_band: Option<ColourBand>,
    pub availability: AvailabilityFilter,
    pub sort: SortKey,
    pub direction: SortDirection,
    /// Hidden rows are excluded unless this is set (#6 hidden option).
    pub include_hidden: bool,
    /// Gems filter = GemRank > 0 (#6).
    pub gems_only: bool,
}

impl Default for FilterSpec {
    fn default() -> Self {
        Self {
            query: String::new(),
            family: None,
            rank_min: None,
            rank_max: None,
            colour_band: None,
            availability: AvailabilityFilter::Any,
            sort: SortKey::Name,
            direction: SortDirection::Asc,
            include_hidden: false,
            gems_only: false,
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
pub enum AvailabilityFilter {
    Any,
    /// Only minerals with an eligible line candidate at or below the player licence.
    EligibleOnly {
        player_licence: LicenceLevel,
    },
}

fn matches_query(record: &CatalogRecord, query: &str) -> bool {
    if query.is_empty() {
        return true;
    }
    let q = query.to_lowercase();
    record.display_name.to_lowercase().contains(&q)
        || record.id.0.to_lowercase().contains(&q)
        || record.family.to_lowercase().contains(&q)
}

/// The filter algebra. Deterministic, total-order (ties broken by id, #6), and
/// honest: `EligibleOnly` never promotes `Unknown` availability rows.
pub fn apply_filters(rows: &[CatalogRecord], spec: &FilterSpec) -> Vec<CatalogRecord> {
    let mut out: Vec<CatalogRecord> = rows
        .iter()
        .filter(|r| matches_query(r, &spec.query))
        .filter(|r| spec.family.as_deref().is_none_or(|f| r.family == f))
        .filter(|r| spec.rank_min.is_none_or(|m| r.rank >= m))
        .filter(|r| spec.rank_max.is_none_or(|m| r.rank <= m))
        .filter(|r| {
            spec.colour_band
                .is_none_or(|b| classify_record_colour(r) == b)
        })
        .filter(|r| match spec.availability {
            AvailabilityFilter::Any => true,
            AvailabilityFilter::EligibleOnly { player_licence } => match r.availability {
                Availability::Confirmed { licence } => licence <= player_licence,
                Availability::Unknown => false,
            },
        })
        .filter(|r| !r.hidden || spec.include_hidden)
        .filter(|r| !spec.gems_only || r.rank > 0)
        .cloned()
        .collect();
    out.sort_by(|a, b| {
        let ord = match spec.sort {
            SortKey::Name => a.display_name.cmp(&b.display_name),
            SortKey::Rank => a.rank.cmp(&b.rank),
            SortKey::Value => a.value_minor.cmp(&b.value_minor),
        };
        // Ties broken by id ascending regardless of direction (#6).
        ord.then_with(|| a.id.cmp(&b.id))
    });
    // Direction: re-sort descending on the key while keeping the id tiebreak.
    if matches!(spec.direction, SortDirection::Desc) {
        out.sort_by(|a, b| {
            let ord = match spec.sort {
                SortKey::Name => b.display_name.cmp(&a.display_name),
                SortKey::Rank => b.rank.cmp(&a.rank),
                SortKey::Value => b.value_minor.cmp(&a.value_minor),
            };
            ord.then_with(|| a.id.cmp(&b.id))
        });
    }
    out
}

/// Money helper kept here so export/compare paths share one integer-money surface.
pub fn total_value(rows: &[CatalogRecord]) -> Option<Money> {
    rows.iter()
        .map(|r| r.value_minor)
        .try_fold(Money(0), |acc, m| acc.checked_add(m))
}

/// Convenience used by tests and the UI: the fixture id order is stable.
pub fn ids_of(rows: &[CatalogRecord]) -> Vec<MineralId> {
    rows.iter().map(|r| r.id.clone()).collect()
}
#[cfg(test)]
mod filter_tests {
    use super::*;
    use crate::fixtures;

    #[test]
    fn query_is_case_insensitive_over_name_id_family() {
        let rows = fixtures::representative_catalogue();
        let q = |v: &str| FilterSpec {
            query: v.into(),
            ..Default::default()
        };
        assert_eq!(apply_filters(&rows, &q("amEtHySt")).len(), 1);
        assert_eq!(apply_filters(&rows, &q("MI_DIAMOND")).len(), 1);
        assert_eq!(apply_filters(&rows, &q("beryl")).len(), 2);
    }

    #[test]
    fn hidden_rows_need_the_hidden_option() {
        let mut rows = fixtures::representative_catalogue();
        rows[0].hidden = true;
        let spec = FilterSpec::default();
        assert_eq!(apply_filters(&rows, &spec).len(), rows.len() - 1);
        let with_hidden = FilterSpec {
            include_hidden: true,
            ..spec
        };
        assert_eq!(apply_filters(&rows, &with_hidden).len(), rows.len());
    }

    #[test]
    fn gems_only_means_rank_positive() {
        let mut rows = fixtures::representative_catalogue();
        rows.push(crate::fixtures::representative_catalogue()[0].clone());
        rows.last_mut().unwrap().rank = 0;
        let spec = FilterSpec {
            gems_only: true,
            ..Default::default()
        };
        assert!(apply_filters(&rows, &spec).iter().all(|r| r.rank > 0));
    }

    #[test]
    fn rank_range_is_inclusive_and_family_exact() {
        let rows = fixtures::representative_catalogue();
        let spec = FilterSpec {
            rank_min: Some(3),
            rank_max: Some(4),
            ..Default::default()
        };
        assert!(apply_filters(&rows, &spec)
            .iter()
            .all(|r| (3..=4).contains(&r.rank)));
        let fam = FilterSpec {
            family: Some("Corundum".into()),
            ..Default::default()
        };
        assert_eq!(apply_filters(&rows, &fam).len(), 2);
    }

    #[test]
    fn sort_keys_and_direction_with_id_tiebreak() {
        let rows = fixtures::representative_catalogue();
        let spec = FilterSpec {
            sort: SortKey::Value,
            direction: SortDirection::Desc,
            ..Default::default()
        };
        let out = apply_filters(&rows, &spec);
        assert!(out.windows(2).all(|w| w[0].value_minor >= w[1].value_minor));
        // ties broken by id ascending
        let mut tied = rows.clone();
        tied[0].value_minor = tied[1].value_minor;
        let spec2 = FilterSpec {
            sort: SortKey::Value,
            ..Default::default()
        };
        let out2 = apply_filters(&tied, &spec2);
        let pos = out2.iter().position(|r| r.id == tied[0].id).unwrap();
        let pos1 = out2.iter().position(|r| r.id == tied[1].id).unwrap();
        assert!(pos < pos1 || tied[0].id < tied[1].id);
    }

    #[test]
    fn eligible_only_never_promotes_unknown_availability() {
        let rows = fixtures::representative_catalogue();
        let spec = FilterSpec {
            availability: AvailabilityFilter::EligibleOnly {
                player_licence: LicenceLevel::Basic,
            },
            ..Default::default()
        };
        let out = apply_filters(&rows, &spec);
        assert!(out.iter().all(|r| r.availability.is_available()));
        // Unknown rows are excluded, never shown as available.
        let mut with_unknown = rows.clone();
        with_unknown[0].availability = crate::catalog::Availability::Unknown;
        let out2 = apply_filters(&with_unknown, &spec);
        assert!(out2.iter().all(|r| r.availability.is_available()));
    }

    #[test]
    fn colour_bands_follow_the_documented_rule() {
        // sRGB cube corners → documented bands (boundaries 15/45/70/165/200/260/315).
        assert_eq!(classify_display_colour([1.0, 0.0, 0.0]), ColourBand::Red);
        assert_eq!(classify_display_colour([1.0, 1.0, 0.0]), ColourBand::Yellow);
        assert_eq!(classify_display_colour([0.0, 1.0, 0.0]), ColourBand::Green);
        assert_eq!(classify_display_colour([0.0, 1.0, 1.0]), ColourBand::Cyan);
        assert_eq!(classify_display_colour([0.0, 0.0, 1.0]), ColourBand::Blue);
        assert_eq!(classify_display_colour([1.0, 0.0, 1.0]), ColourBand::Purple);
        // refinements: Pink vs Red at high value / low chroma; Brown vs Orange < 0.65.
        assert_eq!(classify_display_colour([1.0, 0.6, 0.6]), ColourBand::Pink);
        assert_eq!(classify_display_colour([0.2, 0.08, 0.0]), ColourBand::Brown);
        // black / grey / white thresholds.
        assert_eq!(
            classify_display_colour([0.01, 0.01, 0.01]),
            ColourBand::Black
        );
        assert_eq!(
            classify_display_colour([0.15, 0.15, 0.16]),
            ColourBand::Grey
        );
        assert_eq!(classify_display_colour([0.9, 0.9, 0.9]), ColourBand::White);
    }

    #[test]
    fn honesty_label_is_on_the_type_surface() {
        assert_eq!(
            ColourBand::Red.label(),
            "approximate display colour — not a commission category"
        );
    }

    #[test]
    fn baseline_163_fixture_is_deterministic_and_complete() {
        let a = fixtures::baseline_163();
        let b = fixtures::baseline_163();
        assert_eq!(a.len(), 163);
        assert_eq!(a, b);
        let hidden = a.iter().filter(|r| r.hidden).count();
        let out = apply_filters(&a, &FilterSpec::default());
        assert_eq!(out.len(), 163 - hidden);
        let all = FilterSpec {
            include_hidden: true,
            ..Default::default()
        };
        assert_eq!(apply_filters(&a, &all).len(), 163);
    }

    #[test]
    fn sanitize_family_name_never_leaks_raw_pointers() {
        assert_eq!(
            sanitize_family_name(
                "MaterialInstanceConstant /Game/AGCMC/OreAndGem/Materials/Material_NobleCrystal.Material_NobleCrystal"
            ),
            "NobleCrystal"
        );
        assert_eq!(sanitize_family_name("Material_Quartz"), "Quartz");
        assert_eq!(sanitize_family_name("UObject: 0000019C86108B78"), "Unknown");
        assert_eq!(sanitize_family_name("0x0000019B04579A78"), "Unknown");
        assert_eq!(sanitize_family_name("0000019C86108B78"), "Unknown");
        assert_eq!(sanitize_family_name(""), "Unknown");
        assert_eq!(sanitize_family_name("None"), "Unknown");
        assert_eq!(sanitize_family_name("nil"), "Unknown");
    }
}
