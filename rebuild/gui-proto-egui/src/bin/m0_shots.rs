//! M0 screenshot matrix (directive §8): three directions × four resolutions × four
//! scenarios, rendered through the SAME app code path as interactive use.
use gui_proto_egui::{
    app::{App, Direction},
    render_frame, save_png,
};

#[derive(Clone, Copy)]
enum Scenario {
    Catalogue,
    Selected,
    Search,
    Edge,
}

fn state(dir: Direction, sc: Scenario) -> App {
    let mut app = App::new(dir);
    app.open();
    match sc {
        Scenario::Catalogue => {}
        Scenario::Selected => app.move_selection(1),
        Scenario::Search => app.search = "qua".into(),
        // Edge case: capability refusal banner + zero-result search together.
        Scenario::Edge => {
            app.simulate_capability_failure();
            app.search = "zzz-no-match".into();
        }
    }
    app
}

fn main() {
    let out = std::env::var("M0_SHOT_DIR").unwrap_or_else(|_| "doc05-shots/m0".into());
    std::fs::create_dir_all(&out).expect("shot dir");
    let res = [(1280u32, 720u32), (1440, 900), (1920, 1080), (2560, 1440)];
    let dirs = [
        ("a", Direction::A),
        ("b", Direction::B),
        ("c", Direction::C),
    ];
    let scens = [
        ("catalogue", Scenario::Catalogue),
        ("selected", Scenario::Selected),
        ("search", Scenario::Search),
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
    println!("M0-SHOTS-DONE {}", dirs.len() * res.len() * scens.len());
}
