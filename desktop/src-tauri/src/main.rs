// The Pulse desktop app: the web app (web/build) in a native window, talking to
// the Pulse server chosen at sign-in. No console window on Windows release builds.
#![cfg_attr(not(debug_assertions), windows_subsystem = "windows")]

use tauri::AppHandle;
use tauri_plugin_updater::{Update, UpdaterExt};

async fn find_update(app: &AppHandle) -> Result<Option<Update>, String> {
    // Development builds never replace themselves with a release.
    if cfg!(debug_assertions) {
        return Ok(None);
    }
    let updater = app.updater().map_err(|e| e.to_string())?;
    updater.check().await.map_err(|e| e.to_string())
}

// The newer version's number, if there is one.
#[tauri::command]
async fn check_update(app: AppHandle) -> Result<Option<String>, String> {
    Ok(find_update(&app).await?.map(|update| update.version))
}

// Installs the newer version and restarts. On Windows the installer closes the
// app and reopens it, so `download_and_install` doesn't return there.
#[tauri::command]
async fn install_update(app: AppHandle) -> Result<(), String> {
    let update = find_update(&app).await?.ok_or("Pulse is already up to date.")?;
    update
        .download_and_install(|_, _| {}, || {})
        .await
        .map_err(|e| e.to_string())?;
    app.restart()
}

fn main() {
    tauri::Builder::default()
        // Links to other sites (commits, tracker issues) open in the system browser.
        .plugin(tauri_plugin_opener::init())
        // Updates come from GitHub releases (see .github/workflows/desktop.yml).
        .plugin(tauri_plugin_updater::Builder::new().build())
        .invoke_handler(tauri::generate_handler![check_update, install_update])
        .run(tauri::generate_context!())
        .expect("error while running Pulse");
}
