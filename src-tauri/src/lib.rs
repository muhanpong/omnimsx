//! OmniMSX: openMSX mobile launcher.
//!
//! The Tauri webview shows the library and settings screens. The emulator
//! itself runs in a separate native screen (Android: OpenMSXActivity, an
//! SDLActivity in its own process) that draws with OpenGL ES 3.0. The
//! webview starts it through the small Android plugin registered below.

use serde::{Deserialize, Serialize};
use tauri::Manager;

#[cfg(target_os = "android")]
struct Native(tauri::plugin::PluginHandle<tauri::Wry>);

#[derive(Serialize, Deserialize, Clone, Debug)]
#[serde(rename_all = "camelCase")]
pub struct LaunchArgs {
    pub machine: String,
    pub cart: Option<String>,
    pub disk: Option<String>,
    /// Tape image (openMSX `-cassetteplayer`), started automatically.
    #[serde(default)]
    pub tape: Option<String>,
    /// Tcl commands run at start-up (openMSX `-command`), e.g. settings
    /// chosen in the launcher. Applied before the machine powers on.
    #[serde(default)]
    pub commands: Vec<String>,
    /// Extensions to plug in (openMSX `-ext`), from the game profile.
    #[serde(default)]
    pub exts: Vec<String>,
    /// Load the game's auto save (<game>_auto) after start-up.
    #[serde(default)]
    pub resume: bool,
}

#[derive(Serialize, Deserialize, Clone, Debug)]
#[serde(rename_all = "camelCase")]
pub struct RomEntry {
    pub name: String,
    pub path: String,
    pub kind: String,
    pub size: u64,
    /// Android: a file left outside the library (only a link is kept).
    #[serde(default, skip_serializing_if = "std::ops::Not::not")]
    pub outside: bool,
    /// ... whose original can no longer be opened.
    #[serde(default, skip_serializing_if = "std::ops::Not::not")]
    pub missing: bool,
    /// Desktop: in a linked openMSX folder (used from there, not copied).
    #[serde(default, skip_serializing_if = "std::ops::Not::not")]
    pub linked: bool,
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct RomDir {
    path: String,
}

fn kind_of(name: &str) -> Option<&'static str> {
    let lower = name.to_ascii_lowercase();
    let ext = lower.rsplit('.').next().unwrap_or("");
    match ext {
        "rom" | "ri" | "mx1" | "mx2" | "col" => Some("ROM"),
        "dsk" | "di1" | "di2" | "dmk" | "xsa" => Some("DSK"),
        "cas" | "wav" => Some("CAS"),
        _ => None,
    }
}

/// Folders of the user folder Documents/OmniMSX. It is laid out like
/// openMSX's own user folder (~/.openMSX), so it can serve as OPENMSX_HOME.
const DIRS: [&str; 7] = [
    "share", "share/systemroms", "share/software",
    "persistent", "savestates", "screenshots", "replays",
];

#[cfg(target_os = "android")]
fn native(app: &tauri::AppHandle) -> tauri::State<'_, Native> {
    app.state::<Native>()
}

/// The user folder. Android: only shown (access goes through the system
/// folder picker, see OmniStorage.java). Desktop: ~/Documents/OmniMSX.
fn rom_dir(app: &tauri::AppHandle) -> Result<std::path::PathBuf, String> {
    #[cfg(target_os = "android")]
    {
        let dir: RomDir = native(app)
            .0
            .run_mobile_plugin("romDir", ())
            .map_err(|e| e.to_string())?;
        Ok(std::path::PathBuf::from(dir.path))
    }
    #[cfg(not(target_os = "android"))]
    {
        // No XDG documents folder configured (minimal Linux): ~/Documents.
        let docs = app.path().document_dir().or_else(|_| app.path().home_dir().map(|h| h.join("Documents")));
        let dir = docs.map_err(|e| e.to_string())?.join("OmniMSX");
        for sub in DIRS {
            std::fs::create_dir_all(dir.join(sub)).map_err(|e| e.to_string())?;
        }
        desktop::write_markers(&dir, &DIRS);
        Ok(dir)
    }
}

#[cfg(not(target_os = "android"))]
fn add_media(root: &std::path::Path, dir: &std::path::Path, depth: u32, out: &mut Vec<RomEntry>) {
    let Ok(entries) = std::fs::read_dir(dir) else { return };
    for entry in entries.flatten() {
        let name = entry.file_name().to_string_lossy().into_owned();
        if name.starts_with('.') {
            continue;
        }
        let Ok(meta) = entry.metadata() else { continue };
        if meta.is_dir() {
            if depth < 3 {
                add_media(root, &entry.path(), depth + 1, out);
            }
            continue;
        }
        let Some(kind) = kind_of(&name) else { continue };
        out.push(RomEntry {
            name,
            // Relative to the user folder with '/', as on Android, so the
            // launcher's per-game records don't depend on where it is.
            path: entry.path().strip_prefix(root).map_or_else(
                |_| entry.path().to_string_lossy().into_owned(),
                |r| r.components().map(|c| c.as_os_str().to_string_lossy()).collect::<Vec<_>>().join("/"),
            ),
            kind: kind.into(),
            size: meta.len(),
            outside: false,
            missing: false,
            linked: false,
        });
    }
}

#[cfg(target_os = "android")]
#[derive(Deserialize)]
struct MediaList {
    items: Vec<RomEntry>,
}

/// ROM, disk and tape files in share/software. `path` is relative to the
/// user folder (share/software/...); launch takes it as is.
#[tauri::command]
async fn list_roms(app: tauri::AppHandle) -> Result<Vec<RomEntry>, String> {
    #[cfg(target_os = "android")]
    {
        let list: MediaList = native(&app)
            .0
            .run_mobile_plugin("listMedia", ())
            .map_err(|e| e.to_string())?;
        Ok(list.items)
    }
    #[cfg(not(target_os = "android"))]
    {
        let root = rom_dir(&app)?;
        let mut out = Vec::new();
        add_media(&root, &root.join("share/software"), 0, &mut out);
        let (_, ui) = desktop::app_dirs(&app)?;
        // Outside files ("이번만": only the path is kept) and a linked
        // openMSX folder's games.
        for r in intake::read_refs(&ui) {
            let missing = !std::path::Path::new(&r.path).is_file();
            out.push(RomEntry { name: r.name, path: r.path, kind: r.kind, size: r.size, outside: true, missing, linked: false });
        }
        out.extend(openmsx_home::library_rows(&root, &openmsx_home::linked(&ui).1));
        out.sort_by(|a, b| a.name.to_lowercase().cmp(&b.name.to_lowercase()));
        Ok(out)
    }
}

#[derive(Serialize, Deserialize, Clone, Debug)]
#[serde(rename_all = "camelCase")]
pub struct StorageStatus {
    pub granted: bool,
    pub root: String,
    /// share/systemroms is empty: offer to import system ROMs.
    #[serde(default)]
    pub needs_bios: bool,
    /// "persistent (1)" style copies left by older versions that hold files.
    #[serde(default)]
    pub duplicates: Vec<String>,
}

#[cfg(not(target_os = "android"))]
fn desktop_status(app: &tauri::AppHandle) -> Result<StorageStatus, String> {
    let root = rom_dir(app)?;
    let empty = |d: &std::path::Path| std::fs::read_dir(d).map_or(true, |rd| !rd.flatten().any(|e| !e.file_name().to_string_lossy().starts_with('.')));
    let (_, ui) = desktop::app_dirs(app)?;
    let needs_bios = empty(&root.join("share/systemroms")) && openmsx_home::linked(&ui).0.iter().all(|d| empty(d));
    Ok(StorageStatus { granted: true, root: root.to_string_lossy().into_owned(), needs_bios, duplicates: Vec::new() })
}

#[derive(Serialize, Deserialize, Clone, Debug, Default)]
#[serde(rename_all = "camelCase")]
pub struct SystemRoms {
    pub sha1s: Vec<String>,
    pub count: u32,
}

/// sha1 of the files in share/systemroms (machine picker status).
#[tauri::command]
async fn system_roms(app: tauri::AppHandle) -> Result<SystemRoms, String> {
    #[cfg(target_os = "android")]
    {
        native(&app).0.run_mobile_plugin("systemRoms", ()).map_err(|e| e.to_string())
    }
    #[cfg(not(target_os = "android"))]
    {
        let root = rom_dir(&app)?;
        let (_, ui) = desktop::app_dirs(&app)?;
        let mut dirs = vec![root.join("share/systemroms")];
        dirs.extend(openmsx_home::linked(&ui).0);
        let (sha1s, count) = tauri::async_runtime::spawn_blocking(move || intake::system_rom_sha1s(&ui, &dirs)).await.map_err(|e| e.to_string())?;
        Ok(SystemRoms { sha1s, count })
    }
}

/// Slow-device record for one game (see PerfMonitor.java), for the
/// launcher's "느린 기기용" suggestion. Desktop: no record.
#[tauri::command]
async fn perf_report(app: tauri::AppHandle, game: String) -> Result<serde_json::Value, String> {
    #[cfg(target_os = "android")]
    {
        native(&app)
            .0
            .run_mobile_plugin("perfReport", serde_json::json!({ "game": game }))
            .map_err(|e| e.to_string())
    }
    #[cfg(not(target_os = "android"))]
    {
        let _ = &app;
        Ok(serde_json::json!({ "game": game, "slow": false, "sessions": 0 }))
    }
}

/// Whether Documents/OmniMSX is connected (Android) and has system ROMs.
#[tauri::command]
async fn storage_status(app: tauri::AppHandle) -> Result<StorageStatus, String> {
    #[cfg(target_os = "android")]
    {
        native(&app).0.run_mobile_plugin("storageStatus", ()).map_err(|e| e.to_string())
    }
    #[cfg(not(target_os = "android"))]
    {
        desktop_status(&app)
    }
}

/// Android: the system folder picker, opened at Documents/OmniMSX. The
/// grant covers that one folder only and is kept across restarts.
#[tauri::command]
async fn request_storage(app: tauri::AppHandle) -> Result<StorageStatus, String> {
    #[cfg(target_os = "android")]
    {
        native(&app).0.run_mobile_plugin("requestStorage", ()).map_err(|e| e.to_string())
    }
    #[cfg(not(target_os = "android"))]
    {
        desktop_status(&app)
    }
}

#[derive(Serialize, Deserialize, Clone, Debug, Default)]
#[serde(rename_all = "camelCase")]
pub struct ImportResult {
    pub count: u32,
    #[serde(default)]
    pub cancelled: bool,
}

/// Pick system ROM files (zip archives are unpacked) into share/systemroms.
#[tauri::command]
async fn import_bios_files(app: tauri::AppHandle) -> Result<ImportResult, String> {
    #[cfg(target_os = "android")]
    {
        native(&app).0.run_mobile_plugin("importBiosFiles", ()).map_err(|e| e.to_string())
    }
    #[cfg(not(target_os = "android"))]
    {
        let _ = &app;
        Err("데스크톱에서는 share/systemroms 폴더에 직접 넣어 주세요".into())
    }
}

/// "파일 열기": pick any file, copied into share/software (zip unpacked).
#[tauri::command]
async fn open_file(app: tauri::AppHandle) -> Result<ImportResult, String> {
    #[cfg(target_os = "android")]
    {
        native(&app).0.run_mobile_plugin("openFile", ()).map_err(|e| e.to_string())
    }
    #[cfg(not(target_os = "android"))]
    {
        let _ = &app;
        Err("데스크톱에서는 share/software 폴더에 직접 넣어 주세요".into())
    }
}

/// Device, GPU and last openMSX session details for 정보·도움말.
#[tauri::command]
async fn diagnostics(app: tauri::AppHandle) -> Result<serde_json::Value, String> {
    #[cfg(target_os = "android")]
    {
        native(&app)
            .0
            .run_mobile_plugin("diagnostics", serde_json::json!({}))
            .map_err(|e| e.to_string())
    }
    #[cfg(not(target_os = "android"))]
    {
        let _ = &app;
        Ok(serde_json::json!({}))
    }
}

/// Opens one of the app's own links in the browser (allow-listed natively).
#[tauri::command]
async fn open_url(app: tauri::AppHandle, url: String) -> Result<serde_json::Value, String> {
    #[cfg(target_os = "android")]
    {
        native(&app)
            .0
            .run_mobile_plugin("openUrl", serde_json::json!({ "url": url }))
            .map_err(|e| e.to_string())
    }
    #[cfg(not(target_os = "android"))]
    {
        let _ = (&app, url);
        Ok(serde_json::json!({ "ok": false }))
    }
}

/// The picture of a game's last auto save, as a data URL ({} if none).
#[tauri::command]
async fn auto_thumb(app: tauri::AppHandle, name: String) -> Result<serde_json::Value, String> {
    #[cfg(target_os = "android")]
    {
        native(&app)
            .0
            .run_mobile_plugin("autoThumb", serde_json::json!({ "name": name }))
            .map_err(|e| e.to_string())
    }
    #[cfg(not(target_os = "android"))]
    {
        let _ = (&app, name);
        Ok(serde_json::json!({}))
    }
}

/// A file handed over by "open with"/share, to start from the library once.
#[tauri::command]
async fn pending_open(app: tauri::AppHandle) -> Result<serde_json::Value, String> {
    #[cfg(target_os = "android")]
    {
        native(&app)
            .0
            .run_mobile_plugin("pendingOpen", serde_json::json!({}))
            .map_err(|e| e.to_string())
    }
    // Desktop: a game picked in the game menu (switchTo) once openMSX closed.
    #[cfg(not(target_os = "android"))]
    {
        let _ = &app;
        Ok(game_menu::take_next().unwrap_or_else(|| serde_json::json!({})))
    }
}

/// Android status/navigation bars; None fields read the stored values.
#[tauri::command]
async fn system_bars(
    app: tauri::AppHandle,
    hide: Option<bool>,
    cutout: Option<bool>,
    launcher: Option<bool>,
) -> Result<serde_json::Value, String> {
    #[cfg(target_os = "android")]
    {
        native(&app)
            .0
            .run_mobile_plugin("systemBars", serde_json::json!({ "hide": hide, "cutout": cutout, "launcher": launcher }))
            .map_err(|e| e.to_string())
    }
    #[cfg(not(target_os = "android"))]
    {
        let _ = &app;
        Ok(serde_json::json!({ "hide": hide.unwrap_or(true), "cutout": cutout.unwrap_or(false), "launcher": launcher.unwrap_or(false) }))
    }
}

/// An outside file whose original is gone: action "repick" (pick it again) or "forget".
#[tauri::command]
async fn outside_file(app: tauri::AppHandle, path: String, action: String) -> Result<serde_json::Value, String> {
    #[cfg(target_os = "android")]
    {
        native(&app)
            .0
            .run_mobile_plugin("outsideFile", serde_json::json!({ "path": path, "action": action }))
            .map_err(|e| e.to_string())
    }
    #[cfg(not(target_os = "android"))]
    {
        // Desktop has no picker to point a link at another file: "forget" only.
        let (_, ui) = desktop::app_dirs(&app)?;
        Ok(serde_json::json!({ "done": action == "forget" && intake::forget(&ui, &path) }))
    }
}

/// Files opened from other apps: mode ask | keep | once (None reads it);
/// keep = played-once paths to move into the library now.
#[tauri::command]
async fn received_files(app: tauri::AppHandle, mode: Option<String>, keep: Option<Vec<String>>, kinds: Option<Vec<String>>) -> Result<serde_json::Value, String> {
    #[cfg(target_os = "android")]
    {
        native(&app)
            .0
            .run_mobile_plugin("receivedFiles", serde_json::json!({ "mode": mode, "keep": keep, "kinds": kinds }))
            .map_err(|e| e.to_string())
    }
    #[cfg(not(target_os = "android"))]
    {
        let root = rom_dir(&app)?;
        let (_, ui) = desktop::app_dirs(&app)?;
        if let Some(m) = &mode {
            intake::set_mode(&ui, m);
        }
        let paths = match keep {
            Some(k) => intake::keep(&root, &ui, &k, &kinds.unwrap_or_default()),
            None => Vec::new(),
        };
        Ok(serde_json::json!({ "mode": intake::mode(&ui), "paths": paths }))
    }
}

/// Settings the game menu remembered for one game (name = its file); clear forgets them.
#[tauri::command]
async fn game_memory(app: tauri::AppHandle, name: String, clear: Option<bool>) -> Result<serde_json::Value, String> {
    #[cfg(target_os = "android")]
    {
        native(&app)
            .0
            .run_mobile_plugin("gameMemory", serde_json::json!({ "name": name, "clear": clear }))
            .map_err(|e| e.to_string())
    }
    #[cfg(not(target_os = "android"))]
    {
        desktop::game_memory(&app, &name, clear.unwrap_or(false))
    }
}

/// App version (tauri.conf.json), git short sha and build date (build.rs).
#[tauri::command]
fn build_info(app: tauri::AppHandle) -> serde_json::Value {
    serde_json::json!({
        "version": app.package_info().version.to_string(),
        "sha": env!("OMNIMSX_GIT_SHA"),
        "date": env!("OMNIMSX_BUILD_DATE"),
    })
}

/// Game screen rotation (auto | landscape | portrait); None reads it.
#[tauri::command]
async fn orientation(app: tauri::AppHandle, mode: Option<String>) -> Result<serde_json::Value, String> {
    #[cfg(target_os = "android")]
    {
        native(&app)
            .0
            .run_mobile_plugin("orientation", serde_json::json!({ "mode": mode }))
            .map_err(|e| e.to_string())
    }
    #[cfg(not(target_os = "android"))]
    {
        let _ = &app;
        Ok(serde_json::json!({ "mode": mode.unwrap_or_else(|| "auto".into()) }))
    }
}

/// Pick a folder; its system ROM files are copied into share/systemroms.
#[tauri::command]
async fn import_bios_folder(app: tauri::AppHandle) -> Result<ImportResult, String> {
    #[cfg(target_os = "android")]
    {
        native(&app).0.run_mobile_plugin("importBiosFolder", ()).map_err(|e| e.to_string())
    }
    #[cfg(not(target_os = "android"))]
    {
        let _ = &app;
        Err("데스크톱에서는 share/systemroms 폴더에 직접 넣어 주세요".into())
    }
}

#[tauri::command]
async fn rom_folder(app: tauri::AppHandle) -> Result<String, String> {
    Ok(rom_dir(&app)?.to_string_lossy().into_owned())
}

/// Desktop: files or folders dropped on the launcher window, sorted into the
/// user folder (see intake.rs).
#[tauri::command]
async fn drop_files(app: tauri::AppHandle, paths: Vec<String>) -> Result<serde_json::Value, String> {
    #[cfg(target_os = "android")]
    {
        let _ = (&app, &paths);
        Err("desktop only".into())
    }
    #[cfg(not(target_os = "android"))]
    {
        let root = rom_dir(&app)?;
        let (_, ui) = desktop::app_dirs(&app)?;
        let (sys, soft) = openmsx_home::linked(&ui);
        let paths: Vec<std::path::PathBuf> = paths.into_iter().map(Into::into).collect();
        let r = tauri::async_runtime::spawn_blocking(move || intake::Intake::new(&root, &ui, soft, sys).take_all(&paths))
            .await
            .map_err(|e| e.to_string())?;
        serde_json::to_value(r).map_err(|e| e.to_string())
    }
}

/// Desktop: an existing openMSX user folder. action None = status;
/// "apply" (bios/games/saves = link|copy|off), "dismiss", "unlink".
#[tauri::command]
async fn openmsx_link(
    app: tauri::AppHandle,
    action: Option<String>,
    path: Option<String>,
    bios: Option<String>,
    games: Option<String>,
    saves: Option<String>,
) -> Result<serde_json::Value, String> {
    #[cfg(target_os = "android")]
    {
        let _ = (&app, &action, &path, &bios, &games, &saves);
        Ok(serde_json::json!({ "found": false }))
    }
    #[cfg(not(target_os = "android"))]
    {
        let root = rom_dir(&app)?;
        let (_, ui) = desktop::app_dirs(&app)?;
        match action.as_deref() {
            Some("apply") => {
                let app2 = app.clone();
                let out = tauri::async_runtime::spawn_blocking(move || {
                    openmsx_home::apply(&app2, &root, &ui, path, bios.as_deref().unwrap_or("link"), games.as_deref().unwrap_or("link"), saves.as_deref().unwrap_or("copy"))
                })
                .await
                .map_err(|e| e.to_string())??;
                Ok(out)
            }
            Some("dismiss") => {
                openmsx_home::dismiss(&ui);
                Ok(openmsx_home::status(&app, &root, &ui))
            }
            Some("unlink") => {
                openmsx_home::unlink(&ui);
                Ok(openmsx_home::status(&app, &root, &ui))
            }
            _ => Ok(openmsx_home::status(&app, &root, &ui)),
        }
    }
}

/// Android: cart / disk are relative to the user folder; the plugin copies
/// the folder to the private mirror openMSX runs on, then starts the game.
#[tauri::command]
async fn launch(app: tauri::AppHandle, args: LaunchArgs) -> Result<(), String> {
    #[cfg(target_os = "android")]
    {
        native(&app)
            .0
            .run_mobile_plugin::<serde_json::Value>("launch", args)
            .map_err(|e| e.to_string())?;
        Ok(())
    }
    #[cfg(not(target_os = "android"))]
    {
        desktop::launch(&app, rom_dir(&app)?, args)
    }
}

#[cfg(not(target_os = "android"))]
mod desktop;
#[cfg(not(target_os = "android"))]
mod game_menu;
#[cfg(not(target_os = "android"))]
mod intake;
#[cfg(not(target_os = "android"))]
mod openmsx_home;

#[cfg_attr(mobile, tauri::mobile_entry_point)]
pub fn run() {
    // Linux AppImage: the bundled WebKitGTK can show a blank page with the
    // host's GPU drivers (DMA-BUF renderer, e.g. NVIDIA on Arch/Manjaro);
    // the plain renderer works everywhere. A value set by the user wins.
    #[cfg(target_os = "linux")]
    if std::env::var_os("APPIMAGE").is_some() && std::env::var_os("WEBKIT_DISABLE_DMABUF_RENDERER").is_none() {
        // SAFETY: first thing in main, before any other thread starts.
        unsafe { std::env::set_var("WEBKIT_DISABLE_DMABUF_RENDERER", "1") };
    }
    let native = tauri::plugin::Builder::<tauri::Wry>::new("openmsx-native")
        .setup(|_app, _api| {
            #[cfg(target_os = "android")]
            {
                let handle = _api.register_android_plugin("io.github.muhanpong.omnimsx", "OpenMSXPlugin")?;
                _app.manage(Native(handle));
            }
            Ok(())
        })
        .build();

    tauri::Builder::default()
        .plugin(native)
        .setup(|app| {
            // Desktop: Documents/OmniMSX is there from the first start, so
            // files can be put into it before the launcher is opened.
            #[cfg(not(target_os = "android"))]
            if let Err(e) = rom_dir(app.handle()) {
                eprintln!("OmniMSX folder: {e}");
            }
            if cfg!(debug_assertions) {
                app.handle().plugin(
                    tauri_plugin_log::Builder::default()
                        .level(log::LevelFilter::Info)
                        .build(),
                )?;
            }
            Ok(())
        })
        .invoke_handler(tauri::generate_handler![
            system_roms,
            perf_report,
            list_roms,
            rom_folder,
            launch,
            storage_status,
            request_storage,
            import_bios_files,
            import_bios_folder,
            open_file,
            orientation,
            build_info,
            game_memory,
            received_files,
            outside_file,
            system_bars,
            pending_open,
            auto_thumb,
            diagnostics,
            open_url,
            drop_files,
            openmsx_link
        ])
        .run(tauri::generate_context!())
        .expect("error while building tauri application");
}
