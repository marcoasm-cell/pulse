// The Pulse desktop app: the web app (web/build) in a native window, talking to
// the Pulse server chosen at sign-in. No console window on Windows release builds.
#![cfg_attr(not(debug_assertions), windows_subsystem = "windows")]

fn main() {
    tauri::Builder::default()
        // Links to other sites (commits, tracker issues) open in the system browser.
        .plugin(tauri_plugin_opener::init())
        .run(tauri::generate_context!())
        .expect("error while running Pulse");
}
