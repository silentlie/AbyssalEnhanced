//! Unified developer command surface (directive §3): check / test / simulate / preview /
//! verify / build-native. Fast checks are separate from expensive ones; every stage
//! prints its own wall-clock ms so cold/warm baselines stay measurable.

use std::process::{Command, Stdio};
use std::time::Instant;

fn run(label: &str, mut cmd: Command) -> Result<u128, String> {
    let t = Instant::now();
    cmd.stdout(Stdio::inherit()).stderr(Stdio::inherit());
    let ok = cmd.status().map(|s| s.success()).unwrap_or(false);
    let ms = t.elapsed().as_millis();
    println!(
        "[xtask] {label}: {} in {ms} ms",
        if ok { "OK" } else { "FAILED" }
    );
    if ok {
        Ok(ms)
    } else {
        Err(format!("{label} failed"))
    }
}

fn cargo() -> Command {
    let mut c = Command::new("cargo");
    c.current_dir(concat!(env!("CARGO_MANIFEST_DIR"), "/.."));
    c
}

fn check() -> Result<(), String> {
    run("fmt", {
        let mut c = cargo();
        c.args(["fmt", "--check"]);
        c
    })?;
    run("check", {
        let mut c = cargo();
        c.args(["check", "--workspace", "--all-targets"]);
        c
    })?;
    run("clippy", {
        let mut c = cargo();
        c.args([
            "clippy",
            "--workspace",
            "--all-targets",
            "--",
            "-D",
            "warnings",
        ]);
        c
    })
    .map(|_| ())
}

fn test() -> Result<(), String> {
    run("test", {
        let mut c = cargo();
        c.args(["test", "--workspace"]);
        c
    })?;
    Ok(())
}

fn simulate() -> Result<(), String> {
    let t = Instant::now();
    let out = cargo()
        .args([
            "run",
            "-p",
            "rebuild-sim",
            "--release",
            "--bin",
            "simharness",
        ])
        .output()
        .map_err(|e| format!("simulate spawn: {e}"))?;
    let ms = t.elapsed().as_millis();
    let text = String::from_utf8_lossy(&out.stdout).into_owned();
    print!("{text}");
    eprint!("{}", String::from_utf8_lossy(&out.stderr));
    println!(
        "[xtask] simulate: {} in {ms} ms",
        if out.status.success() { "OK" } else { "FAILED" }
    );
    if !out.status.success() {
        return Err("simharness exited nonzero".into());
    }
    // Verdict schema: missing or contradictory verdicts fail the pipeline (never silence).
    let vs = rebuild_core::parse_sim_verdicts(&text)?;
    rebuild_core::validate_sim_verdicts(&vs)?;
    Ok(())
}

fn preview() -> Result<(), String> {
    for (w, h) in [(1280u32, 720u32), (1920, 1080)] {
        let out = format!("xtask-preview-{w}x{h}.png");
        run(&format!("preview {w}x{h}"), {
            let mut c = cargo();
            c.args([
                "run",
                "-p",
                "gui_proto_egui",
                "--release",
                "--bin",
                "gui_proto_egui",
                "--",
                &out,
                &w.to_string(),
                &h.to_string(),
            ]);
            c
        })?;
        let path = concat!(env!("CARGO_MANIFEST_DIR"), "/../").to_string() + &out;
        if !std::path::Path::new(&path).exists() {
            return Err(format!("preview artifact missing: {out}"));
        }
    }
    Ok(())
}

fn validate_assets() -> Result<(), String> {
    // Resource registry must parse and satisfy doc 02 §entry-schema invariants.
    let path = concat!(env!("CARGO_MANIFEST_DIR"), "/../resource-registry.json");
    let text = std::fs::read_to_string(path).map_err(|e| format!("registry read: {e}"))?;
    let v: serde_json::Value =
        serde_json::from_str(&text).map_err(|e| format!("registry json: {e}"))?;
    if v["schemaVersion"].as_i64() != Some(1) {
        return Err("registry schemaVersion != 1".into());
    }
    let resources = v["resources"]
        .as_array()
        .ok_or("registry resources missing")?;
    for (i, r) in resources.iter().enumerate() {
        for key in ["id", "role", "class", "objectPath", "level"] {
            if r.get(key).and_then(|v| v.as_str()).is_none() {
                return Err(format!("registry entry {i}: missing {key}"));
            }
        }
        let level = r["level"].as_str().unwrap_or_default();
        if !matches!(level, "L0" | "L1" | "L2" | "L3") {
            return Err(format!("registry entry {i}: bad level {level}"));
        }
        if matches!(level, "L1" | "L2" | "L3")
            && r["evidence"]
                .as_array()
                .map(|a| a.is_empty())
                .unwrap_or(true)
        {
            return Err(format!("registry entry {i}: {level} requires evidence"));
        }
    }
    println!(
        "[xtask] asset validation: OK ({} registry entries, schema invariants hold)",
        resources.len()
    );
    Ok(())
}

fn verify() -> Result<(), String> {
    check()?;
    test()?;
    simulate()?;
    preview()?;
    validate_assets()?;
    build_native()
}

/// M1 acceptance gate (doc 10 §M1 / doc 06 §1): quick < 30 s, full < 120 s, measured.
fn budget(name: &str, ms: u128, limit_ms: u128) -> Result<(), String> {
    println!("[xtask] {name} total {ms} ms (budget {limit_ms} ms)");
    if ms > limit_ms {
        return Err(format!("{name} over budget: {ms} ms > {limit_ms} ms"));
    }
    Ok(())
}

fn verify_quick() -> Result<(), String> {
    let t = Instant::now();
    check()?;
    test()?;
    budget("quick", t.elapsed().as_millis(), 30_000)
}

fn main() {
    let args: Vec<String> = std::env::args().skip(1).collect();
    let cmd = args.first().map(|s| s.as_str()).unwrap_or("verify");
    let quick = args.iter().any(|a| a == "--quick");
    let result = match cmd {
        "check" => check(),
        "test" => test(),
        "simulate" => simulate(),
        "preview" => preview(),
        "verify" => {
            if quick {
                verify_quick()
            } else {
                let t = Instant::now();
                match verify() {
                    Ok(()) => budget("full", t.elapsed().as_millis(), 120_000),
                    Err(e) => Err(e),
                }
            }
        }
        // CI stage alias: asset/config validation without the GPU-dependent preview.
        "validate" => validate_assets(),
        "build-native" => build_native(),
        other => Err(format!("unknown command: {other}")),
    };
    if let Err(e) = result {
        eprintln!("[xtask] {e}");
        std::process::exit(1);
    }
}

fn build_native() -> Result<(), String> {
    run("build-native", {
        let mut c = cargo();
        c.args(["build", "--release", "-p", "native-bridge"]);
        c
    })?;
    // Binding freshness: the committed header must match a fresh cbindgen run.
    let dir = concat!(env!("CARGO_MANIFEST_DIR"), "/../native-bridge");
    let committed = std::path::Path::new(dir).join("include/ale_rebuild.h");
    if !committed.exists() {
        return Err("cbindgen header missing — run cbindgen and commit it".into());
    }
    let fresh = std::path::Path::new(dir).join("include/ale_rebuild.fresh.h");
    run("cbindgen", {
        let mut c = Command::new("cbindgen");
        c.current_dir(dir).args([
            "--config",
            "cbindgen.toml",
            "--output",
            "include/ale_rebuild.fresh.h",
        ]);
        c
    })?;
    let a = std::fs::read_to_string(&committed).map_err(|e| e.to_string())?;
    let b = std::fs::read_to_string(&fresh).map_err(|e| e.to_string())?;
    let _ = std::fs::remove_file(&fresh);
    if a != b {
        return Err("stale cbindgen header — regenerate and commit (ABI drift)".into());
    }
    println!("[xtask] build-native: header in sync, staticlib built");
    Ok(())
}
