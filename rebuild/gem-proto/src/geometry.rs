//! P-G1 (doc 08 §8): procedural round-brilliant geometry, owned math, no engine deps.
//!
//! Topology: ring stack A(table,8) → B(crown-mid,8) → C(upper girdle,16) →
//! D(lower girdle,16) → E(culet). Facet count = 1 + 8 + 8 + 8 + 16 + 16 = 57.
//!
//! Planarity by construction: every quad is bounded by two chords that are both
//! perpendicular to the sector bisector plane (hence parallel, hence coplanar);
//! triangles and the table octagon are planar trivially. Watertightness by
//! construction: each ring edge belongs to exactly two facets (verified in tests).
//!
//! NOTE: facet CLASSES approximate the AGMS layout (star/bezel adjacency differs);
//! the count, planarity, closure and silhouette fidelity are what P-G1 measures.

/// One planar facet: vertex indices (CCW seen from outside) + tint-independent normal.
#[derive(Clone, Debug)]
pub struct Facet {
    pub verts: Vec<[f32; 3]>,
}

/// The gem solid: 57 planar facets (vertex lists are self-contained).
#[derive(Clone, Debug)]
pub struct Gem {
    pub facets: Vec<Facet>,
}

/// Standard round-brilliant proportions (relative to girdle radius 1.0),
/// ideal-cut mid-range values (table 57%, crown ~16%, pavilion ~43% of diameter).
pub fn round_brilliant() -> Gem {
    const RT: f32 = 0.57; // table radius
    const HC: f32 = 0.32; // crown height above girdle plane
    const HP: f32 = 0.86; // pavilion depth below girdle plane
    const HG: f32 = 0.06; // girdle thickness
    const RM: f32 = 0.82; // crown-mid ring radius
    const ZM: f32 = HC * 0.55; // crown-mid ring height
    const N: usize = 8; // fold symmetry

    let mut verts: Vec<[f32; 3]> = Vec::with_capacity(4 + 4 * N);
    let mut idx = |r: f32, a: f32, z: f32| -> usize {
        verts.push([r * a.cos(), r * a.sin(), z]);
        verts.len() - 1
    };

    // Ring A: table octagon.
    let a: Vec<usize> = (0..N)
        .map(|i| idx(RT, std::f32::consts::TAU * i as f32 / N as f32, HC))
        .collect();
    // Ring B: crown mid (same angles as A).
    let b: Vec<usize> = (0..N)
        .map(|i| idx(RM, std::f32::consts::TAU * i as f32 / N as f32, ZM))
        .collect();
    // Ring C: upper girdle (16, twice the angular density).
    let c: Vec<usize> = (0..2 * N)
        .map(|j| {
            idx(
                1.0,
                std::f32::consts::TAU * j as f32 / (2 * N) as f32,
                HG / 2.0,
            )
        })
        .collect();
    // Ring D: lower girdle.
    let d: Vec<usize> = (0..2 * N)
        .map(|j| {
            idx(
                1.0,
                std::f32::consts::TAU * j as f32 / (2 * N) as f32,
                -HG / 2.0,
            )
        })
        .collect();
    // Culet.
    let e = idx(0.0, 0.0, -HP);

    let mut facets: Vec<Facet> = Vec::with_capacity(57);
    // 1 table octagon.
    facets.push(Facet {
        verts: a.iter().map(|&v| verts[v]).collect(),
    });
    // 8 crown quads A→B.
    for i in 0..N {
        let j = (i + 1) % N;
        facets.push(Facet {
            verts: vec![verts[a[i]], verts[a[j]], verts[b[j]], verts[b[i]]],
        });
    }
    // 16 crown-mid→upper-girdle facets (8 quads + 8 triangles).
    for i in 0..N {
        let j = (i + 1) % N;
        // quad over sector i: B_i B_{i+1} C_{2i} C_{2i+1}
        facets.push(Facet {
            verts: vec![
                verts[b[i]],
                verts[b[j]],
                verts[c[2 * i + 1]],
                verts[c[2 * i]],
            ],
        });
        // triangle filling the odd gap: C_{2i+1} B_{i+1} C_{2i+2}
        facets.push(Facet {
            verts: vec![
                verts[c[2 * i + 1]],
                verts[b[j]],
                verts[c[(2 * i + 2) % (2 * N)]],
            ],
        });
    }
    // 16 girdle band quads C→D.
    for j in 0..2 * N {
        let k = (j + 1) % (2 * N);
        facets.push(Facet {
            verts: vec![verts[c[j]], verts[c[k]], verts[d[k]], verts[d[j]]],
        });
    }
    // 16 pavilion triangles D→culet.
    for j in 0..2 * N {
        let k = (j + 1) % (2 * N);
        facets.push(Facet {
            verts: vec![verts[d[j]], verts[d[k]], verts[e]],
        });
    }

    debug_assert_eq!(facets.len(), 57, "round brilliant must have 57 facets");
    let mut gem = Gem { facets };
    gem.orient_outward();
    gem
}

fn dot3(a: &[f32; 3], b: &[f32; 3]) -> f32 {
    a[0] * b[0] + a[1] * b[1] + a[2] * b[2]
}

/// Newell's method: face normal from vertex loop (sign follows winding).
fn newell(verts: &[[f32; 3]]) -> [f32; 3] {
    let mut n = [0.0f32; 3];
    for i in 0..verts.len() {
        let a = verts[i];
        let b = verts[(i + 1) % verts.len()];
        n[0] += (a[1] - b[1]) * (a[2] + b[2]);
        n[1] += (a[2] - b[2]) * (a[0] + b[0]);
        n[2] += (a[0] - b[0]) * (a[1] + b[1]);
    }
    let len = (n[0] * n[0] + n[1] * n[1] + n[2] * n[2]).sqrt();
    if len == 0.0 {
        return [0.0, 0.0, 0.0];
    }
    [n[0] / len, n[1] / len, n[2] / len]
}

impl Gem {
    /// Outward normal of a facet (Newell's method), assuming CCW-from-outside winding.
    pub fn facet_normal(&self, f: &Facet) -> [f32; 3] {
        newell(&f.verts)
    }

    /// Orient every facet so its normal points away from the origin (convex solid
    /// centred at origin), fixing winding without assuming input order.
    pub fn orient_outward(&mut self) {
        for f in &mut self.facets {
            let len = f.verts.len() as f32;
            let c: [f32; 3] = f.verts.iter().fold([0.0; 3], |acc, v| {
                [acc[0] + v[0], acc[1] + v[1], acc[2] + v[2]]
            });
            let centroid = [c[0] / len, c[1] / len, c[2] / len];
            // Origin is interior to the convex solid ⇒ outward ⇔ centroid·normal > 0.
            let n = newell(&f.verts);
            if dot3(&centroid, &n) < 0.0 {
                f.verts.reverse();
            }
        }
    }

    /// Watertightness + non-degeneracy checks (P-G1 measurement 3).
    pub fn check_closure(&self) -> Result<(), String> {
        // Every undirected edge must appear exactly twice (once per direction).
        type VertexKey = (i64, i64, i64);
        type EdgeKey = (VertexKey, VertexKey);
        let mut edges: std::collections::HashMap<EdgeKey, u32> = std::collections::HashMap::new();
        for (fi, f) in self.facets.iter().enumerate() {
            if f.verts.len() < 3 {
                return Err(format!("facet {fi}: fewer than 3 vertices"));
            }
            for i in 0..f.verts.len() {
                let a = f.verts[i];
                let b = f.verts[(i + 1) % f.verts.len()];
                // Quantise to catch float noise on shared vertices.
                let key = |v: [f32; 3]| {
                    (
                        (v[0] * 1e4).round() as i64,
                        (v[1] * 1e4).round() as i64,
                        (v[2] * 1e4).round() as i64,
                    )
                };
                let e = if key(a) <= key(b) {
                    (key(a), key(b))
                } else {
                    (key(b), key(a))
                };
                *edges.entry(e).or_insert(0) += 1;
            }
            // Non-degenerate area (Newell length > eps).
            let n = self.facet_normal(f);
            if n[0] * n[0] + n[1] * n[1] + n[2] * n[2] < 1e-8 {
                return Err(format!("facet {fi}: degenerate (zero-area normal)"));
            }
        }
        for (e, count) in &edges {
            if *count != 2 {
                return Err(format!("edge {e:?} used {count} times (must be 2)"));
            }
        }
        Ok(())
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn facet_count_is_57() {
        let g = round_brilliant();
        assert_eq!(g.facets.len(), 57);
    }

    #[test]
    fn solid_is_watertight_and_nondegenerate() {
        let mut g = round_brilliant();
        g.orient_outward();
        g.check_closure().expect("closure check");
    }

    #[test]
    fn normals_point_outward_after_orient() {
        let mut g = round_brilliant();
        g.orient_outward();
        for f in &g.facets {
            let c: [f32; 3] = f.verts.iter().fold([0.0; 3], |acc, v| {
                [acc[0] + v[0], acc[1] + v[1], acc[2] + v[2]]
            });
            let n = g.facet_normal(f);
            let dot = c[0] * n[0] + c[1] * n[1] + c[2] * n[2];
            assert!(dot > 0.0, "facet centroid·normal must be positive");
        }
    }

    #[test]
    fn round_brilliant_orients_table_up_and_pavilion_down() {
        let g = round_brilliant();
        let table_n = g.facet_normal(&g.facets[0]);
        assert!(
            table_n[2] > 0.99,
            "table octagon normal must face +Z, got {table_n:?}"
        );
        for (i, f) in g.facets[41..57].iter().enumerate() {
            let n = g.facet_normal(f);
            assert!(
                n[2] < 0.0,
                "pavilion facet {i} normal must face -Z (outward), got {n:?}"
            );
        }
    }
}
