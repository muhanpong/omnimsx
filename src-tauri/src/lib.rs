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
    /// Tcl commands run at start-up (openMSX `-command`), e.g. settings
    /// chosen in the launcher. Applied before the machine powers on.
    #[serde(default)]
    pub commands: Vec<String>,
}

#[derive(Serialize, Deserialize, Clone, Debug)]
#[serde(rename_all = "camelCase")]
pub struct RomEntry {
    pub name: String,
    pub path: String,
    pub kind: String,
    pub size: u64,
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

/// The user folder, Documents/OmniMSX: roms/, disks/, tapes/ hold the
/// software the library lists; bios/, saves/ and screenshots/ are used by
/// openMSX (see OmniStorage.java).
fn rom_dir(app: &tauri::AppHandle) -> Result<std::path::PathBuf, String> {
    #[cfg(target_os = "android")]
    {
        let dir: RomDir = app
            .state::<Native>()
            .0
            .run_mobile_plugin("romDir", ())
            .map_err(|e| e.to_string())?;
        Ok(std::path::PathBuf::from(dir.path))
    }
    #[cfg(not(target_os = "android"))]
    {
        let dir = app.path().document_dir().map_err(|e| e.to_string())?.join("OmniMSX");
        for sub in ["roms", "disks", "tapes", "bios", "saves", "screenshots"] {
            std::fs::create_dir_all(dir.join(sub)).map_err(|e| e.to_string())?;
        }
        Ok(dir)
    }
}

fn add_media(dir: &std::path::Path, out: &mut Vec<RomEntry>) {
    let Ok(entries) = std::fs::read_dir(dir) else { return };
    for entry in entries.flatten() {
        let name = entry.file_name().to_string_lossy().into_owned();
        let Some(kind) = kind_of(&name) else { continue };
        let Ok(meta) = entry.metadata() else { continue };
        if !meta.is_file() {
            continue;
        }
        out.push(RomEntry {
            name,
            path: entry.path().to_string_lossy().into_owned(),
            kind: kind.into(),
            size: meta.len(),
        });
    }
}

/// Software in the user folder and its roms/, disks/ and tapes/ folders.
#[tauri::command]
fn list_roms(app: tauri::AppHandle) -> Result<Vec<RomEntry>, String> {
    let root = rom_dir(&app)?;
    let mut out = Vec::new();
    add_media(&root, &mut out);
    for sub in ["roms", "disks", "tapes"] {
        add_media(&root.join(sub), &mut out);
    }
    out.sort_by(|a, b| a.name.to_lowercase().cmp(&b.name.to_lowercase()));
    Ok(out)
}

#[derive(Serialize, Deserialize, Clone, Debug)]
#[serde(rename_all = "camelCase")]
pub struct StorageStatus {
    pub granted: bool,
    pub root: String,
}

/// Whether the app may use Documents/OmniMSX (Android asks for access).
#[tauri::command]
fn storage_status(app: tauri::AppHandle) -> Result<StorageStatus, String> {
    #[cfg(target_os = "android")]
    {
        app.state::<Native>()
            .0
            .run_mobile_plugin("storageStatus", ())
            .map_err(|e| e.to_string())
    }
    #[cfg(not(target_os = "android"))]
    {
        let root = rom_dir(&app)?;
        Ok(StorageStatus { granted: true, root: root.to_string_lossy().into_owned() })
    }
}

/// Opens Android's "all files access" screen for this app.
#[tauri::command]
fn request_storage(app: tauri::AppHandle) -> Result<(), String> {
    #[cfg(target_os = "android")]
    {
        app.state::<Native>()
            .0
            .run_mobile_plugin::<serde_json::Value>("requestStorage", ())
            .map_err(|e| e.to_string())?;
    }
    let _ = &app;
    Ok(())
}

#[tauri::command]
fn rom_folder(app: tauri::AppHandle) -> Result<String, String> {
    Ok(rom_dir(&app)?.to_string_lossy().into_owned())
}

#[tauri::command]
fn launch(app: tauri::AppHandle, args: LaunchArgs) -> Result<(), String> {
    #[cfg(target_os = "android")]
    {
        app.state::<Native>()
            .0
            .run_mobile_plugin::<serde_json::Value>("launch", args)
            .map_err(|e| e.to_string())?;
        Ok(())
    }
    #[cfg(not(target_os = "android"))]
    {
        // Desktop: start the openmsx binary as its own window.
        let _ = &app;
        let mut cmd = std::process::Command::new(
            std::env::var("OPENMSX_BIN").unwrap_or_else(|_| "openmsx".into()),
        );
        cmd.args(["-machine", &args.machine]);
        if let Some(c) = &args.cart {
            cmd.args(["-cart", c]);
        }
        if let Some(d) = &args.disk {
            cmd.args(["-diska", d]);
        }
        for c in &args.commands {
            cmd.args(["-command", c]);
        }
        cmd.spawn().map_err(|e| e.to_string())?;
        Ok(())
    }
}

#[cfg_attr(mobile, tauri::mobile_entry_point)]
pub fn run() {
    let native = tauri::plugin::Builder::<tauri::Wry>::new("openmsx-native")
        .setup(|_app, _api| {
            #[cfg(target_os = "android")]
            {
                let handle = _api.register_android_plugin("org.openmsx.mobile", "OpenMSXPlugin")?;
                _app.manage(Native(handle));
            }
            Ok(())
        })
        .build();

    tauri::Builder::default()
        .plugin(native)
        .setup(|app| {
            if cfg!(debug_assertions) {
                app.handle().plugin(
                    tauri_plugin_log::Builder::default()
                        .level(log::LevelFilter::Info)
                        .build(),
                )?;
            }
            Ok(())
        })
        .invoke_handler(tauri::generate_handler![list_roms, rom_folder, launch, storage_status, request_storage])
        .run(tauri::generate_context!())
        .expect("error while building tauri application");
}
