//! Temporary probe: render one M1 frame and save it for pixel inspection.
use gui_proto_egui::{app::App, render_frame, save_png};

fn main() {
    let mut app = App::new(gui_proto_egui::app::Direction::B);
    app.open();
    let px = render_frame(1280, 720, |ui| app.ui(ui));
    save_png("probe.png", 1280, 720, &px);
    println!("PROBE-DONE");
}
