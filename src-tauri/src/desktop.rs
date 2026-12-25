//! Windows / Linux: the game runs in openMSX's own program, bundled with the
//! app: Tauri sidecar `omnimsx-openmsx` (its own name, so the .deb doesn't
//! clash with a distro openmsx package), data under resources `openmsx-share`.
//!
//! Where things live (same split as Android, see docs/BUILD-desktop.md):
//! - user folder Documents/OmniMSX = OPENMSX_HOME: system ROMs, library,
//!   persistent (SRAM, disk work copies), savestates, screenshots, replays.
//! - <app data>/openmsx = OPENMSX_USER_DATA: openMSX's own settings
//!   (settings.xml, imgui.ini, layouts, .filecache).
//! - <app data>/ui: OmniMSX's own records (game/<game>.json, romtype/,
//!   openmsx-log.txt), the same names as filesDir/ui on Android.
//!
//! One window at a time: while a game runs the launcher window is hidden, and
//! it comes back when openMSX closes. No second window stays on screen.
//!
//! Files dropped on the launcher are sorted by intake.rs; files put into a
//! game from outside (dropped on openMSX's window) are found in openMSX's
//! recent lists when it closes and sorted the same way. An existing openMSX
//! folder can be linked or copied (openmsx_home.rs).
//!
//! The game menu (game_menu.rs) is the Android web menu: F10 or the ☰
//! button in openMSX's window shows it over the game, with openMSX paused.
//! openMSX is driven over `-control stdio` for that.
//!
//! What the Android build does in Kotlin and is not here yet (see
//! docs/BUILD-desktop.md): BIOS import pickers, on-screen controls.

use crate::LaunchArgs;
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};
use std::sync::atomic::{AtomicBool, Ordering};
use tauri::{Emitter, Manager};

static RUNNING: AtomicBool = AtomicBool::new(false);

/// The openMSX program: $OPENMSX_BIN, else the bundled sidecar next to the
/// app, else `openmsx` on PATH (a developer build without the sidecar).
fn openmsx_bin() -> PathBuf {
    if let Some(p) = std::env::var_os("OPENMSX_BIN").filter(|p| !p.is_empty()) {
        return PathBuf::from(p);
    }
    let name = if cfg!(windows) { "omnimsx-openmsx.exe" } else { "omnimsx-openmsx" };
    if let Some(dir) = std::env::current_exe().ok().and_then(|e| e.parent().map(Path::to_path_buf)) {
        let p = dir.join(name);
        if p.is_file() {
            return p;
        }
    }
    PathBuf::from(if cfg!(windows) { "openmsx.exe" } else { "openmsx" })
}

/// openMSX's system data (machines, extensions, C-BIOS, scripts) shipped as
/// app resources; None when running a developer build without them.
fn system_data(app: &tauri::AppHandle) -> Option<PathBuf> {
    if let Some(p) = std::env::var_os("OPENMSX_SYSTEM_DATA").filter(|p| !p.is_empty()) {
        return Some(PathBuf::from(p));
    }
    let p = app.path().resource_dir().ok()?.join("openmsx-share");
    p.join("machines").is_dir().then_some(p)
}

/// Same rule as OpenMSXActivity.gameBase(): file name without extension,
/// other characters than [A-Za-z0-9가-힣_-] become _, at most 40.
fn game_base(path: &str) -> String {
    let name = Path::new(path).file_stem().map(|s| s.to_string_lossy().into_owned()).unwrap_or_default();
    let out: String = name
        .chars()
        .map(|c| if c.is_ascii_alphanumeric() || c == '_' || c == '-' || ('가'..='힣').contains(&c) { c } else { '_' })
        .take(40)
        .collect();
    if out.is_empty() { "game".into() } else { out }
}

fn tcl_word(s: &str) -> String {
    format!("{{{}}}", s.replace(['{', '}', '\\'], ""))
}

/// <app data>/openmsx (openMSX settings) and <app data>/ui (app records).
pub fn app_dirs(app: &tauri::AppHandle) -> Result<(PathBuf, PathBuf), String> {
    let base = app.path().app_data_dir().map_err(|e| e.to_string())?;
    let (omsx, ui) = (base.join("openmsx"), base.join("ui"));
    std::fs::create_dir_all(&omsx).map_err(|e| e.to_string())?;
    std::fs::create_dir_all(&ui).map_err(|e| e.to_string())?;
    Ok((omsx, ui))
}

/// Builds before the split kept openMSX's settings in the user folder's
/// share/: move them over once, drop the old sha1 cache.
fn move_old_settings(root: &Path, user_data: &Path) {
    for name in ["settings.xml", "imgui.ini", "layouts"] {
        let (from, to) = (root.join("share").join(name), user_data.join(name));
        if from.exists() && !to.exists() {
            let _ = std::fs::rename(&from, &to);
        }
    }
    let _ = std::fs::remove_file(root.join("share/.filecache"));
}

const MARKER: &str = ".omnimsx";
const LAYOUT: &str = "OmniMSX layout 1\n";

/// The marker Android's OmniStorage writes into the folder and each layout
/// folder, so either app recognises a folder the other made.
pub fn write_markers(root: &Path, dirs: &[&str]) {
    for d in std::iter::once("").chain(dirs.iter().copied()) {
        let f = root.join(d).join(MARKER);
        if !f.exists() {
            let _ = std::fs::write(&f, LAYOUT);
        }
    }
}

fn xml_escape(s: &str) -> String {
    s.replace('&', "&amp;").replace('<', "&lt;").replace('>', "&gt;")
}

fn tcl_brace(s: &str) -> String {
    format!("{{{}}}", s.replace(['{', '}'], ""))
}

/// openMSX looks for system ROMs and software in its user data folder by
/// default, which is now <app data>/openmsx. The search list (the setting
/// __filepool, read from settings.xml before the machine starts) is set to
/// the user folder's share/systemroms and share/software, then the bundled
/// system data. Other settings in the file are kept.
/// A linked openMSX folder's share/systemroms and share/software follow the
/// user folder's (openmsx_home.rs).
fn set_filepool(user_data: &Path, root: &Path, sys: Option<&Path>, linked: &(Vec<PathBuf>, Vec<PathBuf>)) {
    let mut entries = vec![
        format!("-path {} -types system_rom", tcl_brace(&root.join("share/systemroms").to_string_lossy())),
        format!("-path {} -types {{rom disk tape}}", tcl_brace(&root.join("share/software").to_string_lossy())),
    ];
    for d in &linked.0 {
        entries.push(format!("-path {} -types system_rom", tcl_brace(&d.to_string_lossy())));
    }
    for d in &linked.1 {
        entries.push(format!("-path {} -types {{rom disk tape}}", tcl_brace(&d.to_string_lossy())));
    }
    if let Some(s) = sys {
        entries.push(format!("-path {} -types system_rom", tcl_brace(&s.join("systemroms").to_string_lossy())));
        entries.push(format!("-path {} -types {{rom disk tape}}", tcl_brace(&s.join("software").to_string_lossy())));
    }
    let value: Vec<String> = entries.iter().map(|e| format!("{{{e}}}")).collect();
    let setting = format!("<setting id=\"__filepool\">{}</setting>", xml_escape(&value.join(" ")));
    let f = user_data.join("settings.xml");
    let xml = match std::fs::read_to_string(&f) {
        Err(_) => format!(
            "<?xml version=\"1.0\" ?>\n<!DOCTYPE settings SYSTEM 'settings.dtd'>\n<settings>\n  <settings>\n    {setting}\n  </settings>\n</settings>\n"
        ),
        Ok(old) => {
            if let Some(a) = old.find("<setting id=\"__filepool\">") {
                let Some(len) = old[a..].find("</setting>") else { return };
                format!("{}{}{}", &old[..a], setting, &old[a + len + "</setting>".len()..])
            } else if let Some(a) = old.find("<settings>").and_then(|o| old[o + 10..].find("<settings>").map(|i| o + 10 + i + 10)) {
                format!("{}\n    {}{}", &old[..a], setting, &old[a..])
            } else if let Some(a) = old.find("<settings/>") {
                format!("{}<settings>\n    {}\n  </settings>{}", &old[..a], setting, &old[a + 11..])
            } else {
                return; // not a file we understand: leave it to openMSX
            }
        }
    };
    let _ = std::fs::write(&f, xml);
}

/// Disks run from a work copy, persistent/disks/<game>/<file>, made the
/// first time (as on Android), so the library file stays as it was.
fn work_copy(root: &Path, disk: &Path) -> PathBuf {
    let name = disk.file_name().unwrap_or_default();
    let dst = root.join("persistent/disks").join(game_base(&disk.to_string_lossy())).join(name);
    if dst.exists() {
        return dst;
    }
    let ok = dst.parent().is_some_and(|p| std::fs::create_dir_all(p).is_ok()) && std::fs::copy(disk, &dst).is_ok();
    if ok {
        dst
    } else {
        let _ = std::fs::remove_file(&dst);
        disk.to_path_buf()
    }
}

/// ui/game/<game>.json: settings the game menu remembered ({"settings":
/// {name: value}, "exts": [..]}), applied after the library's commands.
fn read_game_memory(ui: &Path, game: &str) -> serde_json::Value {
    std::fs::read_to_string(ui.join("game").join(format!("{game}.json")))
        .ok()
        .and_then(|s| serde_json::from_str(&s).ok())
        .filter(serde_json::Value::is_object)
        .unwrap_or_else(|| serde_json::json!({}))
}

/// The game_memory command: name is the game's file; clear forgets it.
pub fn game_memory(app: &tauri::AppHandle, name: &str, clear: bool) -> Result<serde_json::Value, String> {
    let (_, ui) = app_dirs(app)?;
    let game = game_base(name);
    if clear {
        let _ = std::fs::remove_file(ui.join("game").join(format!("{game}.json")));
    }
    let o = read_game_memory(&ui, &game);
    let n = o.get("settings").and_then(|s| s.as_object()).map_or(0, |m| m.len()) + usize::from(o.get("exts").is_some());
    Ok(serde_json::json!({ "count": n, "memory": o }))
}

/// ui/romtype/<game>: the mapper picked for a ROM (openMSX -romtype).
fn read_rom_type(ui: &Path, game: &str) -> Option<String> {
    let t = std::fs::read_to_string(ui.join("romtype").join(game)).ok()?;
    let t = t.trim();
    (!t.is_empty() && t.len() <= 40 && t.chars().all(|c| c.is_ascii_alphanumeric() || "_+-".contains(c))).then(|| t.to_string())
}

/// openMSX's own windows the app keeps closed (as ImGuiIni.java on Android):
/// the Quick Setup Editor that opens on a fresh install, reverse bar, OSD
/// icons, info messages and status bar. Its menu bar is left out with
/// OPENMSX_HIDE_MENU_BAR (see launch).
/// The window goes where the launcher was (pos, physical pixels), so the
/// game menu knows where to cover it.
fn apply_imgui_ini(user_data: &Path, pos: Option<(i32, i32)>) {
    let pos = pos.map(|(x, y)| format!("[ {x} {y} ]"));
    let mut keys: Vec<(&str, &str, &str)> = vec![
        ("[openmsx][machine]", "showQuickSetupEditor", "0"),
        ("[openmsx][reverse bar]", "show", "0"),
        ("[openmsx][OSD icons]", "show", "0"),
        ("[openmsx][messages]", "osdActions", "[0 0 0]"),
        ("[openmsx][manager]", "statusBarVisible", "0"),
    ];
    if let Some(p) = &pos {
        keys.push(("[openmsx][manager]", "windowPos", p));
    }
    let f = user_data.join("imgui.ini");
    let mut lines: Vec<String> = std::fs::read_to_string(&f)
        .map(|s| s.lines().map(str::to_string).collect())
        .unwrap_or_default();
    for (section, key, value) in keys {
        let entry = format!("{key}={value}");
        match lines.iter().position(|l| l == section) {
            None => {
                if lines.last().is_some_and(|l| !l.is_empty()) {
                    lines.push(String::new());
                }
                lines.push(section.into());
                lines.push(entry);
            }
            Some(at) => {
                let mut i = at + 1;
                let mut done = false;
                while i < lines.len() && !lines[i].starts_with('[') {
                    if lines[i].starts_with(&format!("{key}=")) {
                        lines[i] = entry.clone();
                        done = true;
                        break;
                    }
                    i += 1;
                }
                if !done {
                    lines.insert(at + 1, entry);
                }
            }
        }
    }
    let _ = std::fs::write(&f, lines.join("\n") + "\n");
}

/// openMSX's window size: 320x240 times its scale_factor (settings.xml,
/// default 2).
fn scale_factor(user_data: &Path) -> i32 {
    let xml = std::fs::read_to_string(user_data.join("settings.xml")).unwrap_or_default();
    let key = "<setting id=\"scale_factor\">";
    xml.find(key)
        .and_then(|a| xml[a + key.len()..].split('<').next().and_then(|v| v.trim().parse().ok()))
        .filter(|v| (1..=6).contains(v))
        .unwrap_or(2)
}

/// Where openMSX's window goes: centred on the launcher window it replaces.
fn game_place(app: &tauri::AppHandle, user_data: &Path) -> Option<(i32, i32)> {
    let w = app.get_webview_window("main")?;
    let (p, s) = (w.outer_position().ok()?, w.outer_size().ok()?);
    let sf = scale_factor(user_data);
    let (gw, gh) = (320 * sf, 240 * sf);
    let x = (p.x + s.width as i32 / 2 - gw / 2).max(0);
    let y = (p.y + s.height as i32 / 2 - gh / 2).max(0);
    Some((x, y))
}

pub fn args_for(root: &Path, sys: Option<&Path>, ui: Option<&Path>, args: &LaunchArgs) -> Vec<String> {
    let abs = |p: &String| root.join(p);
    let media = args.cart.as_ref().or(args.disk.as_ref()).or(args.tape.as_ref());
    let game = media.map(|m| game_base(m));
    let memory = match (ui, &game) {
        (Some(ui), Some(g)) => read_game_memory(ui, g),
        _ => serde_json::json!({}),
    };
    let mut out: Vec<String> = vec!["-machine".into(), args.machine.clone()];
    // openMSX's Tcl scripts put savestates, screenshots, reverse bookmarks,
    // sessions, soundlogs ... in $env(OPENMSX_USER_DATA)/.. (they assume
    // it is <home>/share). Settings went to <app data>/openmsx, so for the
    // scripts it points back at the user folder's share/. openMSX itself has
    // read the real value at start; this is first so the resume below and
    // the game menu's saves go to Documents/OmniMSX/savestates.
    out.extend(["-command".into(), format!("set ::env(OPENMSX_USER_DATA) {}", tcl_brace(&root.join("share").to_string_lossy()))]);
    // Extensions before the media (a disk drive extension must exist before
    // -diska): the ones last used in the game menu, else the profile's.
    // Unknown names would stop openMSX from starting, so only the ones found
    // in the system or user share/extensions are passed.
    let exts: Vec<String> = match memory.get("exts").and_then(|e| e.as_array()) {
        Some(m) => m.iter().filter_map(|v| v.as_str().map(str::to_string)).collect(),
        None => args.exts.clone(),
    };
    for e in &exts {
        if e.is_empty() || !e.chars().all(|c| c.is_ascii_alphanumeric() || "_+.-".contains(c)) {
            continue;
        }
        let file = format!("{e}.xml");
        let known = sys.is_some_and(|s| s.join("extensions").join(&file).is_file())
            || root.join("share/extensions").join(&file).is_file();
        if known {
            out.extend(["-ext".into(), e.clone()]);
        }
    }
    if let Some(c) = &args.cart {
        out.extend(["-cart".into(), abs(c).to_string_lossy().into_owned()]);
        // Mapper picked for this game; openMSX wants it right after the ROM.
        if let (Some(ui), Some(g)) = (ui, &game) {
            if let Some(rt) = read_rom_type(ui, g) {
                out.extend(["-romtype".into(), rt]);
            }
        }
    }
    if let Some(d) = &args.disk {
        out.extend(["-diska".into(), work_copy(root, &abs(d)).to_string_lossy().into_owned()]);
    }
    if let Some(t) = &args.tape {
        out.extend(["-command".into(), "catch {set autoruncassettes on}".into()]);
        out.extend(["-cassetteplayer".into(), abs(t).to_string_lossy().into_owned()]);
    }
    for c in &args.commands {
        out.extend(["-command".into(), c.clone()]);
    }
    // Settings the game menu remembered win over the library's.
    if let Some(m) = memory.get("settings").and_then(|s| s.as_object()) {
        for (k, v) in m {
            if k.is_empty() || k.len() > 60 || !k.chars().all(|c| c.is_ascii_alphanumeric() || c == '_') {
                continue;
            }
            let v = v.as_str().map(str::to_string).unwrap_or_else(|| v.to_string());
            out.extend(["-command".into(), format!("catch {{set {k} {}}}", tcl_word(&v))]);
        }
    }
    if args.resume {
        if let Some(g) = &game {
            out.extend([
                "-command".into(),
                format!(
                    "if {{[catch {{loadstate {}}}]}} {{catch {{loadstate {}}}}}",
                    tcl_word(&format!("{g}_auto")),
                    tcl_word(&format!("{g}_auto_prev"))
                ),
            ]);
        }
    }
    out
}

/// The entries of a search path list that are not in dir; None if none is.
fn outside_dir(paths: &std::ffi::OsStr, dir: &Path) -> Option<std::ffi::OsString> {
    let keep: Vec<PathBuf> = std::env::split_paths(paths).filter(|p| !p.as_os_str().is_empty() && !p.starts_with(dir)).collect();
    if keep.is_empty() { None } else { std::env::join_paths(keep).ok() }
}

pub fn launch(app: &tauri::AppHandle, root: PathBuf, args: LaunchArgs) -> Result<(), String> {
    if RUNNING.swap(true, Ordering::SeqCst) {
        return Err("게임이 이미 실행 중입니다".into());
    }
    let started = (|| {
        let sys = system_data(app);
        let (user_data, ui) = app_dirs(app)?;
        move_old_settings(&root, &user_data);
        let linked = crate::openmsx_home::linked(&ui);
        set_filepool(&user_data, &root, sys.as_deref(), &linked);
        let place = game_place(app, &user_data);
        apply_imgui_ini(&user_data, place);
        let script = crate::game_menu::write_script(&ui);
        // Files put in from outside during the game (dropped on openMSX's
        // window, or picked in its menu) show up in its recent lists.
        let recent = crate::intake::recent_media(&user_data);
        let mut cmd = Command::new(openmsx_bin());
        cmd.args(args_for(&root, sys.as_deref(), Some(&ui), &args));
        // Driven by the app over stdin/stdout (game menu); the script adds
        // F10 and the ☰ button that ask for it.
        cmd.args(["-control", "stdio", "-script"]);
        cmd.arg(&script);
        cmd.env("OPENMSX_HOME", &root);
        // The fork's switches for a hosting app: no ImGui menu bar (the
        // app's game menu replaces it), no system title bar (Alt+drag moves
        // the window; the game menu sets size and full screen).
        cmd.env("OPENMSX_HIDE_MENU_BAR", "1");
        cmd.env("OPENMSX_BORDERLESS", "1");
        cmd.env("OPENMSX_USER_DATA", &user_data);
        if let Some(s) = &sys {
            cmd.env("OPENMSX_SYSTEM_DATA", s);
        }
        // The AppImage points LD_LIBRARY_PATH at the libraries it carries for
        // the launcher. openMSX has its own linked in and uses the system's
        // OpenGL driver, which must get the system's libraries.
        if let (Some(dir), Some(paths)) = (std::env::var_os("APPDIR"), std::env::var_os("LD_LIBRARY_PATH")) {
            match outside_dir(&paths, Path::new(&dir)) {
                Some(p) => cmd.env("LD_LIBRARY_PATH", p),
                None => cmd.env_remove("LD_LIBRARY_PATH"),
            };
        }
        // openMSX's output: ui/openmsx-log.txt (as on Android), for 진단 정보
        // and for the error shown when it stops at once. stderr goes there
        // directly, stdout's messages through game_menu::read_output.
        let log = Some(ui.join("openmsx-log.txt"));
        let log_file = log.as_ref().and_then(|p| std::fs::File::create(p).ok());
        if let Some(f) = log_file.as_ref().and_then(|f| f.try_clone().ok()) {
            cmd.stderr(Stdio::from(f));
        }
        cmd.stdin(Stdio::piped());
        cmd.stdout(Stdio::piped());
        #[cfg(windows)]
        {
            use std::os::windows::process::CommandExt;
            const CREATE_NO_WINDOW: u32 = 0x0800_0000; // no console window
            cmd.creation_flags(CREATE_NO_WINDOW);
        }
        let mut child = cmd.spawn().map_err(|e| format!("openMSX를 시작하지 못했습니다: {e}"))?;
        let media = args.cart.as_ref().or(args.disk.as_ref()).or(args.tape.as_ref());
        let info = serde_json::json!({ "machine": args.machine, "cart": args.cart, "disk": args.disk, "tape": args.tape });
        if let (Some(stdin), Some(stdout)) = (child.stdin.take(), child.stdout.take()) {
            let game = game_base(media.map_or(args.machine.as_str(), String::as_str));
            let s = crate::game_menu::Session::new(stdin, game, root.clone(), ui.clone(), info, place.unwrap_or((0, 0)));
            let (app2, s2) = (app.clone(), s.clone());
            std::thread::spawn(move || crate::game_menu::read_output(app2, s2, stdout, log_file));
            crate::game_menu::start(s);
        }
        Ok::<_, String>((child, log, (user_data, ui, recent, linked)))
    })();
    let (mut child, log, (user_data, ui, recent, linked)) = match started {
        Ok(v) => v,
        Err(e) => {
            RUNNING.store(false, Ordering::SeqCst);
            return Err(e);
        }
    };
    let window = app.get_webview_window("main");
    if let Some(w) = &window {
        let _ = w.hide();
    }
    let app = app.clone();
    std::thread::spawn(move || {
        let t0 = std::time::Instant::now();
        let status = child.wait();
        RUNNING.store(false, Ordering::SeqCst);
        if let Some(s) = crate::game_menu::current() {
            s.end();
        }
        crate::game_menu::game_ended(&app);
        if let Some(w) = app.get_webview_window("main") {
            let _ = w.show();
            let _ = w.unminimize();
            let _ = w.set_focus();
        }
        let ok = status.as_ref().is_ok_and(|s| s.success());
        // A start that failed (bad machine, missing ROM): the end of its log.
        let tail = if ok {
            String::new()
        } else {
            log.and_then(|p| std::fs::read_to_string(p).ok())
                .map(|s| s.lines().rev().filter(|l| !l.trim().is_empty()).take(4).collect::<Vec<_>>().into_iter().rev().collect::<Vec<_>>().join("\n"))
                .unwrap_or_default()
        };
        // Sorted like a drop on the launcher; the launcher asks whether to
        // keep them when the choice is still "ask".
        let mut all_linked = linked.0.clone();
        all_linked.extend(linked.1.iter().cloned());
        let fresh = crate::intake::new_outside(&recent, &crate::intake::recent_media(&user_data), &root, &ui, &all_linked);
        let received = (!fresh.is_empty()).then(|| crate::intake::Intake::new(&root, &ui, linked.1.clone(), linked.0.clone()).take_all(&fresh));
        let _ = app.emit(
            "openmsx-exit",
            serde_json::json!({
                "ok": ok,
                "code": status.ok().and_then(|s| s.code()),
                "seconds": t0.elapsed().as_secs(),
                "log": tail,
                "received": received,
                // A game picked in the menu waits in pending_open.
                "next": crate::game_menu::has_next(),
            }),
        );
    });
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    fn tmp(name: &str) -> PathBuf {
        let d = std::env::temp_dir().join(format!("omnimsx-test-{name}-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&d);
        std::fs::create_dir_all(&d).unwrap();
        d
    }

    fn args(cart: Option<&str>, disk: Option<&str>) -> LaunchArgs {
        LaunchArgs {
            machine: "C-BIOS_MSX2+".into(),
            cart: cart.map(Into::into),
            disk: disk.map(Into::into),
            tape: None,
            commands: vec!["set x 1".into()],
            exts: vec!["bad name".into()],
            resume: true,
        }
    }

    #[test]
    fn game_base_matches_android() {
        assert_eq!(game_base("share/software/Nemesis 2 (1987).rom"), "Nemesis_2__1987_");
        assert_eq!(game_base("/x/마성전설.dsk"), "마성전설");
    }

    #[test]
    fn args_order_memory_and_romtype() {
        let root = tmp("args");
        let ui = root.join("ui");
        std::fs::create_dir_all(ui.join("game")).unwrap();
        std::fs::create_dir_all(ui.join("romtype")).unwrap();
        std::fs::write(ui.join("romtype/a"), "ASCII8\n").unwrap();
        std::fs::write(ui.join("game/a.json"), r#"{"settings":{"scanline":"20","bad key":"1"}}"#).unwrap();
        let v = args_for(&root, None, Some(&ui), &args(Some("share/software/a.rom"), None));
        let cart = root.join("share/software/a.rom").to_string_lossy().into_owned();
        let env = format!("set ::env(OPENMSX_USER_DATA) {{{}}}", root.join("share").to_string_lossy());
        assert_eq!(v[0..8], ["-machine".to_string(), "C-BIOS_MSX2+".into(), "-command".into(), env, "-cart".into(), cart, "-romtype".into(), "ASCII8".into()]);
        assert!(v.contains(&"catch {set scanline {20}}".to_string()));
        assert!(!v.iter().any(|a| a.contains("bad key")));
        assert!(v.last().unwrap().contains("loadstate {a_auto}"));
    }

    #[cfg(target_os = "linux")]
    #[test]
    fn openmsx_gets_no_appimage_libraries() {
        let dir = Path::new("/tmp/.mount_Omni");
        assert_eq!(outside_dir("/tmp/.mount_Omni/usr/lib/:/tmp/.mount_Omni/lib64/:".as_ref(), dir), None);
        assert_eq!(outside_dir("/tmp/.mount_Omni/usr/lib/:/opt/x/lib".as_ref(), dir), Some("/opt/x/lib".into()));
    }

    #[test]
    fn disk_runs_from_work_copy() {
        let root = tmp("disk");
        std::fs::create_dir_all(root.join("share/software")).unwrap();
        std::fs::write(root.join("share/software/g.dsk"), b"disk").unwrap();
        let v = args_for(&root, None, None, &args(None, Some("share/software/g.dsk")));
        let copy = root.join("persistent/disks/g/g.dsk");
        assert_eq!(v[5], copy.to_string_lossy());
        assert_eq!(std::fs::read(&copy).unwrap(), b"disk");
    }

    #[test]
    fn filepool_kept_in_settings() {
        let d = tmp("pool");
        let (root, sys) = (Path::new("/u"), Path::new("/s"));
        set_filepool(&d, root, Some(sys), &(vec![], vec![]));
        let a = std::fs::read_to_string(d.join("settings.xml")).unwrap();
        assert!(a.contains("<setting id=\"__filepool\">{-path {/u/share/systemroms} -types system_rom}"));
        // openMSX rewrote it with another setting: ours is replaced, theirs kept.
        std::fs::write(d.join("settings.xml"), a.replace("<settings>\n    <setting", "<settings>\n    <setting id=\"scanline\">20</setting>\n    <setting")).unwrap();
        set_filepool(&d, Path::new("/v"), Some(sys), &(vec![PathBuf::from("/o/share/systemroms")], vec![]));
        let b = std::fs::read_to_string(d.join("settings.xml")).unwrap();
        assert!(b.contains("scanline") && b.contains("/v/share/software") && !b.contains("/u/share"));
        assert!(b.contains("{-path {/o/share/systemroms} -types system_rom}"));
        assert_eq!(b.matches("__filepool").count(), 1);
    }
}
