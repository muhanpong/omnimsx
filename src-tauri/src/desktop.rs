//! Windows / Linux: the game runs in openMSX's own program, bundled with the
//! app: Tauri sidecar `omnimsx-openmsx` (its own name, so the .deb doesn't
//! clash with a distro openmsx package), data under resources `openmsx-share`.
//!
//! One window at a time: while a game runs the launcher window is hidden, and
//! it comes back when openMSX closes. No second window stays on screen.
//!
//! What the Android build does in Kotlin and is not here yet (see
//! docs/BUILD-desktop.md): the web game menu over the game, auto saves on
//! leaving, per-game memory, file intake ("open with"), BIOS import pickers.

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

/// openMSX's own windows the app keeps closed (as ImGuiIni.java on Android):
/// the Quick Setup Editor that opens on a fresh install, reverse bar, OSD
/// icons, info messages and status bar. Its menu bar stays on the desktop:
/// until the web game menu is ported it is the only in-game menu.
fn apply_imgui_ini(home: &Path) {
    const KEYS: [(&str, &str, &str); 5] = [
        ("[openmsx][machine]", "showQuickSetupEditor", "0"),
        ("[openmsx][reverse bar]", "show", "0"),
        ("[openmsx][OSD icons]", "show", "0"),
        ("[openmsx][messages]", "osdActions", "[0 0 0]"),
        ("[openmsx][manager]", "statusBarVisible", "0"),
    ];
    let f = home.join("share").join("imgui.ini");
    let mut lines: Vec<String> = std::fs::read_to_string(&f)
        .map(|s| s.lines().map(str::to_string).collect())
        .unwrap_or_default();
    for (section, key, value) in KEYS {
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
    let _ = std::fs::create_dir_all(home.join("share"));
    let _ = std::fs::write(&f, lines.join("\n") + "\n");
}

pub fn args_for(root: &Path, sys: Option<&Path>, args: &LaunchArgs) -> Vec<String> {
    let abs = |p: &String| root.join(p).to_string_lossy().into_owned();
    let mut out: Vec<String> = vec!["-machine".into(), args.machine.clone()];
    // Extensions before the media (a disk drive extension must exist before
    // -diska). Unknown names would stop openMSX from starting, so only the
    // ones found in the system or user share/extensions are passed.
    for e in &args.exts {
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
        out.extend(["-cart".into(), abs(c)]);
    }
    if let Some(d) = &args.disk {
        out.extend(["-diska".into(), abs(d)]);
    }
    if let Some(t) = &args.tape {
        out.extend(["-command".into(), "catch {set autoruncassettes on}".into()]);
        out.extend(["-cassetteplayer".into(), abs(t)]);
    }
    for c in &args.commands {
        out.extend(["-command".into(), c.clone()]);
    }
    if args.resume {
        if let Some(media) = args.cart.as_ref().or(args.disk.as_ref()).or(args.tape.as_ref()) {
            let g = game_base(media);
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

pub fn launch(app: &tauri::AppHandle, root: PathBuf, args: LaunchArgs) -> Result<(), String> {
    if RUNNING.swap(true, Ordering::SeqCst) {
        return Err("게임이 이미 실행 중입니다".into());
    }
    let started = (|| {
        let sys = system_data(app);
        apply_imgui_ini(&root);
        let mut cmd = Command::new(openmsx_bin());
        cmd.args(args_for(&root, sys.as_deref(), &args));
        cmd.env("OPENMSX_HOME", &root);
        if let Some(s) = &sys {
            cmd.env("OPENMSX_SYSTEM_DATA", s);
        }
        // openMSX's output goes to a log next to the app's own logs, for
        // 진단 정보 and for the error shown when it stops at once.
        let log = app.path().app_log_dir().ok().map(|d| {
            let _ = std::fs::create_dir_all(&d);
            d.join("openmsx.log")
        });
        if let Some(f) = log.as_ref().and_then(|p| std::fs::File::create(p).ok()) {
            if let Ok(f2) = f.try_clone() {
                cmd.stdout(Stdio::from(f2));
            }
            cmd.stderr(Stdio::from(f));
        }
        cmd.stdin(Stdio::null());
        #[cfg(windows)]
        {
            use std::os::windows::process::CommandExt;
            const CREATE_NO_WINDOW: u32 = 0x0800_0000; // no console window
            cmd.creation_flags(CREATE_NO_WINDOW);
        }
        let child = cmd.spawn().map_err(|e| format!("openMSX를 시작하지 못했습니다: {e}"))?;
        Ok::<_, String>((child, log))
    })();
    let (mut child, log) = match started {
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
        let _ = app.emit(
            "openmsx-exit",
            serde_json::json!({
                "ok": ok,
                "code": status.ok().and_then(|s| s.code()),
                "seconds": t0.elapsed().as_secs(),
                "log": tail,
            }),
        );
    });
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn game_base_matches_android() {
        assert_eq!(game_base("share/software/Nemesis 2 (1987).rom"), "Nemesis_2__1987_");
        assert_eq!(game_base("/x/마성전설.dsk"), "마성전설");
    }

    #[test]
    fn args_order() {
        let a = LaunchArgs {
            machine: "C-BIOS_MSX2+".into(),
            cart: Some("share/software/a.rom".into()),
            disk: None,
            tape: None,
            commands: vec!["set x 1".into()],
            exts: vec!["bad name".into()],
            resume: true,
        };
        let v = args_for(Path::new("/r"), None, &a);
        assert_eq!(v[0..4], ["-machine", "C-BIOS_MSX2+", "-cart", "/r/share/software/a.rom"]);
        assert!(v.last().unwrap().contains("loadstate {a_auto}"));
    }
}
