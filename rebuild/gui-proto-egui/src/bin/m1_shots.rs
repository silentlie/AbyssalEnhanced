//! M1 screenshot matrix (doc 10 §M1 acceptance + NFR-6): three directions × four
//! resolutions (incl. 3840×2160) × four scenarios, rendered through the SAME app code
//! path as interactive use. Scenarios exercise the M1 surface: filter algebra controls,
//! P-G1 hero raster in the detail panel, and the honest-degradation edge state.
use gui_proto_egui::{
    app::{App, Direction},
    render_frame, save_png,
};

#[derive(Clone, Copy)]
enum Scenario {
    Catalogue,
    Filters,
    Detail,
    Edge,
}

fn state(dir: Direction, sc: Scenario) -> App {
    let mut app = App::new(dir);
    app.open();
    match sc {
        Scenario::Catalogue => {}
        Scenario::Filters => {
            app.sort_key = rebuild_core::catalog::SortKey::Value;
            app.sort_dir = rebuild_core::catalog::SortDirection::Desc;
            app.availability_only = true;
            app.gems_only = true;
        }
        Scenario::Detail => {
            app.move_selection(1);
        }
        // Edge case: capability refusal banner + zero-result search together.
        Scenario::Edge => {
            app.simulate_capability_failure();
            app.search = "zzz-no-match".into();
        }
    }
    app
}

fn main() {
    let out = std::env::var("M1_SHOT_DIR").unwrap_or_else(|_| "doc05-shots/m1".into());
    std::fs::create_dir_all(&out).expect("shot dir");
    let res = [(1280u32, 720u32), (1920, 1080), (2560, 1440), (3840, 2160)];
    let dirs = [
        ("a", Direction::A),
        ("b", Direction::B),
        ("c", Direction::C),
    ];
    let scens = [
        ("catalogue", Scenario::Catalogue),
        ("filters", Scenario::Filters),
        ("detail", Scenario::Detail),
        ("edge", Scenario::Edge),
    ];
    for (dn, dir) in dirs {
        for (w, h) in res {
            for (sn, sc) in scens {
                let mut app = state(dir, sc);
                let path = format!("{out}/{dn}-{sn}-{w}x{h}.png");
                let px = render_frame(w, h, |ui| app.ui(ui));
                assert!(gui_proto_egui::non_blank(&px), "blank frame at {path}");
                save_png(&path, w, h, &px);
                println!("SHOT {path}");
            }
        }
    }
    println!("M1-SHOTS-DONE {}", dirs.len() * res.len() * scens.len());
}
