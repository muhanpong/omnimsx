//! Desktop game menu: the same web menu as Android's (assets/ingame), shown
//! over openMSX's window while a game runs.
//!
//! - openMSX is started with `-control stdio`: commands go in on its stdin as
//!   `<command>` elements, replies and setting updates come back on stdout
//!   (the Windows socket needs SSPI, stdio works the same everywhere).
//! - F10, or the ☰ button that shows in the bottom right corner of the game
//!   window while the mouse moves (omnimsx-desktop.tcl), sets the setting
//!   `omni_request`; its update opens the menu.
//! - Opening: pause (as on Android, 메뉴를 열면 일시정지), take a screenshot,
//!   then show the menu window over openMSX's game area, with that picture
//!   behind the panel. Closing hides it and resumes. One window is in front
//!   at a time: the game, or the menu over it.
//! - The page calls window.MSX like on Android; here that is desktop.js,
//!   which posts to `bridge/<method>` on the app's 127.0.0.1 server
//!   (synchronous XHR, since the page expects answers right away) and lands
//!   in `bridge()`.

use std::collections::VecDeque;
use std::io::{Read, Write};
use std::path::{Path, PathBuf};
use std::process::ChildStdin;
use std::sync::atomic::{AtomicBool, AtomicU32, Ordering};
use std::sync::{mpsc, Arc, Mutex};
use std::time::Duration;
use tauri::{Manager, WebviewUrl, WebviewWindowBuilder};

pub const LABEL: &str = "game-menu";
const AUTO_EVERY: Duration = Duration::from_secs(120);

type Reply = (bool, String);

pub struct Session {
    stdin: Mutex<Option<ChildStdin>>,
    waiting: Mutex<VecDeque<mpsc::Sender<Reply>>>,
    pub game: String,
    root: PathBuf,
    ui: PathBuf,
    launch: serde_json::Value,
    /// Where the app put openMSX's window (client area, physical pixels).
    place: (i32, i32),
    menu_open: AtomicBool,
    paused_by_menu: AtomicBool,
    auto_save: AtomicBool,
    leaving: AtomicBool,
    ended: AtomicBool,
    shots: AtomicU32,
    /// openMSX's window as it last reported it (fork: status "window"):
    /// x y width height, physical pixels.
    window: Mutex<Option<(i32, i32, u32, u32)>>,
}

static SESSION: Mutex<Option<Arc<Session>>> = Mutex::new(None);
/// A game picked in the menu to start next (switchTo): the launcher takes it
/// with pending_open when openMSX has closed.
static NEXT: Mutex<Option<serde_json::Value>> = Mutex::new(None);

pub fn current() -> Option<Arc<Session>> {
    SESSION.lock().ok()?.clone()
}

pub fn take_next() -> Option<serde_json::Value> {
    NEXT.lock().ok()?.take()
}

pub fn has_next() -> bool {
    NEXT.lock().is_ok_and(|n| n.is_some())
}

fn tcl_word(s: &str) -> String {
    format!("{{{}}}", s.replace(['{', '}', '\\'], ""))
}

fn xml_escape(s: &str) -> String {
    s.replace('&', "&amp;").replace('<', "&lt;").replace('>', "&gt;")
}

fn xml_unescape(s: &str) -> String {
    if !s.contains('&') {
        return s.to_string();
    }
    let mut out = String::with_capacity(s.len());
    let mut rest = s;
    while let Some(i) = rest.find('&') {
        out.push_str(&rest[..i]);
        rest = &rest[i..];
        let Some(end) = rest.find(';').filter(|&e| e <= 10) else {
            out.push('&');
            rest = &rest[1..];
            continue;
        };
        let ent = &rest[1..end];
        let ch = match ent {
            "amp" => Some('&'),
            "lt" => Some('<'),
            "gt" => Some('>'),
            "quot" => Some('"'),
            "apos" => Some('\''),
            _ if ent.starts_with("#x") => u32::from_str_radix(&ent[2..], 16).ok().and_then(char::from_u32),
            _ if ent.starts_with('#') => ent[1..].parse().ok().and_then(char::from_u32),
            _ => None,
        };
        match ch {
            Some(c) => {
                out.push(c);
                rest = &rest[end + 1..];
            }
            None => {
                out.push('&');
                rest = &rest[1..];
            }
        }
    }
    out.push_str(rest);
    out
}

fn attr<'a>(tag: &'a str, name: &str) -> Option<&'a str> {
    let key = format!("{name}=\"");
    let a = tag.find(&key)? + key.len();
    let len = tag[a..].find('"')?;
    Some(&tag[a..a + len])
}

/// One element from openMSX's output.
#[derive(Debug, PartialEq)]
pub enum Out {
    Reply(bool, String),
    Update { kind: String, name: String, value: String },
    Log(String, String),
    /// Text outside any element (e.g. a library printing to stdout).
    Text(String),
}

/// Takes the complete elements at the start of buf; what is left is an
/// element still coming in.
pub fn parse(buf: &mut String) -> Vec<Out> {
    let mut out = Vec::new();
    loop {
        let Some(lt) = buf.find('<') else {
            // Plain text: keep a partial line until its end arrives.
            if let Some(nl) = buf.rfind('\n') {
                let t: String = buf.drain(..=nl).collect();
                if !t.trim().is_empty() {
                    out.push(Out::Text(t.trim().to_string()));
                }
            }
            return out;
        };
        if lt > 0 {
            let t: String = buf.drain(..lt).collect();
            if !t.trim().is_empty() {
                out.push(Out::Text(t.trim().to_string()));
            }
        }
        let Some(gt) = buf.find('>') else { return out };
        let open = buf[..=gt].to_string();
        let name: String = open[1..].chars().take_while(|c| c.is_ascii_alphanumeric() || *c == '-').collect();
        if !matches!(name.as_str(), "reply" | "update" | "log") {
            // <openmsx-output>, </openmsx-output>, anything else: skip it.
            buf.drain(..=gt);
            continue;
        }
        let (body, used) = if open.ends_with("/>") {
            (String::new(), gt + 1)
        } else {
            let close = format!("</{name}>");
            let Some(c) = buf[gt + 1..].find(&close) else { return out };
            (buf[gt + 1..gt + 1 + c].to_string(), gt + 1 + c + close.len())
        };
        buf.drain(..used);
        let body = xml_unescape(&body);
        out.push(match name.as_str() {
            "reply" => Out::Reply(attr(&open, "result") == Some("ok"), body),
            "update" => Out::Update {
                kind: attr(&open, "type").unwrap_or("").to_string(),
                name: attr(&open, "name").unwrap_or("").to_string(),
                value: body,
            },
            _ => Out::Log(attr(&open, "level").unwrap_or("info").to_string(), body),
        });
    }
}

/// The Tcl file passed with -script: F10 and the ☰ button.
const SCRIPT: &str = include_str!("omnimsx-desktop.tcl");

pub fn write_script(ui: &Path) -> PathBuf {
    let f = ui.join("omnimsx-desktop.tcl");
    let _ = std::fs::write(&f, SCRIPT);
    f
}

impl Session {
    #[allow(clippy::too_many_arguments)]
    pub fn new(stdin: ChildStdin, game: String, root: PathBuf, ui: PathBuf, launch: serde_json::Value, place: (i32, i32)) -> Arc<Self> {
        let s = Arc::new(Session {
            stdin: Mutex::new(Some(stdin)),
            waiting: Mutex::new(VecDeque::new()),
            game,
            root,
            ui,
            launch,
            place,
            menu_open: AtomicBool::new(false),
            paused_by_menu: AtomicBool::new(false),
            auto_save: AtomicBool::new(true),
            leaving: AtomicBool::new(false),
            ended: AtomicBool::new(false),
            shots: AtomicU32::new(0),
            window: Mutex::new(None),
        });
        if let Ok(mut g) = SESSION.lock() {
            *g = Some(s.clone());
        }
        if let Ok(mut n) = NEXT.lock() {
            *n = None;
        }
        s
    }

    /// Runs a Tcl command; (ok, result). Waits at most 8 seconds.
    pub fn cmd(&self, tcl: &str) -> Reply {
        let (tx, rx) = mpsc::channel();
        {
            let Ok(mut g) = self.stdin.lock() else { return (false, "openMSX 연결 없음".into()) };
            let Some(w) = g.as_mut() else { return (false, "openMSX 연결 없음".into()) };
            // Queued under the stdin lock: replies come back in this order.
            if let Ok(mut q) = self.waiting.lock() {
                q.push_back(tx);
            }
            let line = format!("<command>{}</command>\n", xml_escape(tcl));
            if w.write_all(line.as_bytes()).and_then(|_| w.flush()).is_err() {
                if let Ok(mut q) = self.waiting.lock() {
                    q.pop_back();
                }
                return (false, "openMSX 연결이 끊겼습니다".into());
            }
        }
        rx.recv_timeout(Duration::from_secs(8)).unwrap_or((false, "openMSX가 응답하지 않습니다".into()))
    }

    fn answered(&self, r: Reply) {
        let tx = self.waiting.lock().ok().and_then(|mut q| q.pop_front());
        if let Some(tx) = tx {
            let _ = tx.send(r);
        }
    }

    /// openMSX closed: nothing more will be answered.
    pub fn end(&self) {
        self.ended.store(true, Ordering::SeqCst);
        if let Ok(mut g) = self.stdin.lock() {
            *g = None;
        }
        if let Ok(mut q) = self.waiting.lock() {
            q.clear();
        }
        if let Ok(mut g) = SESSION.lock() {
            if g.as_ref().is_some_and(|s| std::ptr::eq(Arc::as_ptr(s), self)) {
                *g = None;
            }
        }
    }

    fn auto_save_tcl(&self) -> String {
        // As OpenMSXActivity.autoSaveTcl: the last auto save becomes
        // <game>_auto_prev, in the folder openMSX's savestate uses
        // (_savestate.tcl: OPENMSX_USER_DATA/../savestates).
        format!(
            "catch {{apply {{{{b}} {{set d [file normalize $::env(OPENMSX_USER_DATA)/../savestates]; \
             foreach e {{oms png}} {{if {{[file exists $d/${{b}}_auto.$e]}} {{file rename -force $d/${{b}}_auto.$e $d/${{b}}_auto_prev.$e}}}}; \
             savestate ${{b}}_auto}}}} {}}}",
            tcl_word(&self.game)
        )
    }

    fn pause_on_menu(&self) -> bool {
        std::fs::read_to_string(self.ui.join("pauseonmenu")).map_or(true, |s| s.trim() != "off")
    }

    fn pause_for_menu(&self) {
        let (ok, v) = self.cmd("set pause");
        if ok && v.trim() != "true" && self.cmd("set pause on").0 {
            self.paused_by_menu.store(true, Ordering::SeqCst);
        }
    }

    fn resume_after_menu(&self) {
        if self.paused_by_menu.swap(false, Ordering::SeqCst) {
            self.cmd("set pause off");
        }
    }

    fn rel(&self, p: &Path) -> String {
        p.strip_prefix(&self.root).map_or_else(|_| p.to_string_lossy().into_owned(), |r| r.to_string_lossy().replace('\\', "/"))
    }
}

/// Reads openMSX's stdout until it closes: replies to cmd(), the menu
/// request, and its messages into the log file.
pub fn read_output(app: tauri::AppHandle, s: Arc<Session>, mut from: impl Read, mut log: Option<std::fs::File>) {
    let mut buf = String::new();
    let mut bytes = Vec::new();
    let mut chunk = [0u8; 8192];
    loop {
        let n = match from.read(&mut chunk) {
            Ok(0) | Err(_) => break,
            Ok(n) => n,
        };
        bytes.extend_from_slice(&chunk[..n]);
        // Only whole UTF-8 sequences; a split one waits for the next read.
        let good = match std::str::from_utf8(&bytes) {
            Ok(t) => t.len(),
            Err(e) if e.error_len().is_none() => e.valid_up_to(),
            Err(_) => {
                let t = String::from_utf8_lossy(&bytes).into_owned();
                bytes.clear();
                buf.push_str(&t);
                0
            }
        };
        if good > 0 {
            buf.push_str(std::str::from_utf8(&bytes[..good]).unwrap_or_default());
            bytes.drain(..good);
        }
        for o in parse(&mut buf) {
            match o {
                Out::Reply(ok, text) => s.answered((ok, text)),
                Out::Update { kind, name, value } => {
                    if kind == "status" && name == "window" {
                        let v: Vec<i64> = value.split_whitespace().filter_map(|t| t.parse().ok()).collect();
                        if let [x, y, w, h] = v[..] {
                            if w > 0 && h > 0 {
                                if let Ok(mut g) = s.window.lock() {
                                    *g = Some((x as i32, y as i32, w as u32, h as u32));
                                }
                                // Resized or made full screen from the menu: follow it.
                                if s.menu_open.load(Ordering::SeqCst) {
                                    let (app, s) = (app.clone(), s.clone());
                                    std::thread::spawn(move || place_menu(&app, &s, None));
                                }
                            }
                        }
                    } else if kind == "setting" && name == "omni_request" && value.starts_with("menu") {
                        let (app, s) = (app.clone(), s.clone());
                        std::thread::spawn(move || open_menu(&app, &s));
                    }
                }
                Out::Log(level, text) => {
                    if let Some(f) = log.as_mut() {
                        let _ = writeln!(f, "{level}: {text}");
                    }
                }
                Out::Text(t) => {
                    if let Some(f) = log.as_mut() {
                        let _ = writeln!(f, "{t}");
                    }
                }
            }
        }
    }
    s.end();
}

/// The commands every start sends (omnimsx-start.tcl).
fn start_commands() -> impl Iterator<Item = &'static str> {
    include_str!("omnimsx-start.tcl").lines().map(str::trim).filter(|l| !l.is_empty() && !l.starts_with('#'))
}

/// After start: follow setting changes, then what openMSX does by itself
/// when no controller is attached (renderer, power).
pub fn start(s: Arc<Session>) {
    std::thread::spawn(move || {
        for c in start_commands() {
            let (ok, r) = s.cmd(c);
            if !ok {
                eprintln!("openMSX start: {c}: {r}");
            }
        }
        // Auto save every 2 minutes while playing (Android: autoTick).
        loop {
            std::thread::sleep(AUTO_EVERY);
            if s.ended.load(Ordering::SeqCst) {
                break;
            }
            if s.auto_save.load(Ordering::SeqCst) && !s.menu_open.load(Ordering::SeqCst) && !s.leaving.load(Ordering::SeqCst) {
                s.cmd(&s.auto_save_tcl());
            }
        }
    });
}

fn menu_url(app: &tauri::AppHandle) -> Option<tauri::Url> {
    let s = server(app)?;
    let u = tauri::Url::parse(&format!("http://127.0.0.1:{}/{}/ingame/index.html", s.port, s.token)).ok();
    #[cfg(debug_assertions)]
    eprintln!("game menu page: {u:?}");
    u
}

fn open_menu(app: &tauri::AppHandle, s: &Arc<Session>) {
    if s.leaving.load(Ordering::SeqCst) || s.menu_open.swap(true, Ordering::SeqCst) {
        return;
    }
    if s.pause_on_menu() {
        s.pause_for_menu();
    }
    // The picture behind the panel: what the game window shows now (with
    // its scaler and effects, without openMSX's own OSD and windows).
    let n = take_shot(s);
    place_menu(app, s, Some(n));
}

/// Shows the menu window over the game window (or full screen with it).
/// shot: a new picture to show (opening); None = only follow the game
/// window (its size or full screen changed in the menu).
fn place_menu(app: &tauri::AppHandle, s: &Arc<Session>, shot: Option<u32>) {
    let sf: f64 = s.cmd("set scale_factor").1.trim().parse().unwrap_or(2.0);
    let full = s.cmd("set fullscreen").1.trim() == "true";
    // Over the game window: where it said it is, else where the app put it.
    let reported = s.window.lock().ok().and_then(|g| *g);
    let (x, y, w, h) = reported.unwrap_or((s.place.0, s.place.1, (320.0 * sf) as u32, (240.0 * sf) as u32));
    let app2 = app.clone();
    let s2 = s.clone();
    let _ = app.run_on_main_thread(move || {
        if !s2.menu_open.load(Ordering::SeqCst) {
            return;
        }
        let win = match app2.get_webview_window(LABEL) {
            Some(w) => w,
            None => match menu_url(&app2).ok_or_else(|| "no local server".to_string()).and_then(|u| {
                WebviewWindowBuilder::new(&app2, LABEL, WebviewUrl::External(u))
                .title("OmniMSX 게임 메뉴")
                .decorations(false)
                .skip_taskbar(true)
                .always_on_top(true)
                .visible(false)
                .build()
                .map_err(|e| e.to_string())
            }) {
                Ok(w) => w,
                Err(e) => {
                    eprintln!("game menu window: {e}");
                    return;
                }
            },
        };
        let place = |win: &tauri::WebviewWindow| {
            if full {
                let _ = win.set_fullscreen(true);
            } else {
                let _ = win.set_fullscreen(false);
                let _ = win.set_size(tauri::PhysicalSize::new(w.max(480), h.max(360)));
                let _ = win.set_position(tauri::PhysicalPosition::new(x, y));
            }
        };
        place(&win);
        if let Some(n) = shot {
            let _ = win.show();
            // Some systems (GTK) only take the size of a shown window.
            place(&win);
            let _ = win.set_focus();
            let _ = win.eval(format!("window.__omniReady && __omniOpened({n})"));
        }
    });
}

/// ui/menu-shot.png = the game window now; returns its number for the page.
fn take_shot(s: &Session) -> u32 {
    let shot = s.ui.join("menu-shot.png");
    let _ = std::fs::remove_file(&shot);
    s.cmd(&format!("screenshot {}", tcl_word(&shot.to_string_lossy())));
    s.shots.fetch_add(1, Ordering::SeqCst) + 1
}

pub fn close_menu(app: &tauri::AppHandle, s: &Session) {
    if !s.menu_open.swap(false, Ordering::SeqCst) {
        return;
    }
    if let Some(win) = app.get_webview_window(LABEL) {
        let _ = win.eval("window.onMenuClose && onMenuClose()");
        let _ = win.hide();
    }
    s.resume_after_menu();
}

/// openMSX closed: the menu window goes with it.
pub fn game_ended(app: &tauri::AppHandle) {
    if let Some(win) = app.get_webview_window(LABEL) {
        let _ = win.destroy();
    }
}

/// Leave the game (save first, as Android's leaveTo); the launcher comes
/// back when openMSX has closed.
fn leave(app: &tauri::AppHandle, s: &Arc<Session>) {
    if s.leaving.swap(true, Ordering::SeqCst) {
        return;
    }
    if let Some(win) = app.get_webview_window(LABEL) {
        let _ = win.eval("window.status && status('저장하고 나갑니다…')");
    }
    let s = s.clone();
    std::thread::spawn(move || {
        if s.auto_save.load(Ordering::SeqCst) {
            s.cmd(&s.auto_save_tcl());
        }
        s.cmd("exit");
    });
}

// ---------- the page's window.MSX ----------

fn kind_of(name: &str) -> Option<&'static str> {
    crate::kind_of(name)
}

fn collect_media(dir: &Path, depth: u32, out: &mut Vec<PathBuf>) {
    let Ok(rd) = std::fs::read_dir(dir) else { return };
    for e in rd.flatten() {
        let p = e.path();
        let name = e.file_name().to_string_lossy().into_owned();
        if name.starts_with('.') {
            continue;
        }
        if p.is_dir() {
            if depth < 3 {
                collect_media(&p, depth + 1, out);
            }
        } else if kind_of(&name).is_some() {
            out.push(p);
        }
    }
}

fn arg_str(a: &[serde_json::Value], i: usize) -> String {
    match a.get(i) {
        Some(serde_json::Value::String(s)) => s.clone(),
        Some(serde_json::Value::Null) | None => String::new(),
        Some(v) => v.to_string(),
    }
}

/// One window.MSX call; the answer is the text the Android bridge returns.
pub fn bridge(app: &tauri::AppHandle, method: &str, a: &[serde_json::Value]) -> String {
    if method == "log" {
        eprintln!("game menu: {}", arg_str(a, 0));
        return String::new();
    }
    let Some(s) = current() else {
        return if method == "cmd" { r#"{"ok":false,"result":"게임이 실행 중이 아닙니다"}"#.into() } else { String::new() };
    };
    let b = |v: bool| if v { "true".to_string() } else { "false".to_string() };
    match method {
        "cmd" => {
            let (ok, result) = s.cmd(&arg_str(a, 0));
            serde_json::json!({ "ok": ok, "result": result }).to_string()
        }
        "close" => {
            close_menu(app, &s);
            String::new()
        }
        "home" | "quit" => {
            leave(app, &s);
            String::new()
        }
        "switchTo" | "switchToOn" => {
            let mut next = serde_json::json!({ "path": arg_str(a, 0), "kind": arg_str(a, 1) });
            if method == "switchToOn" && !arg_str(a, 2).is_empty() {
                next["machine"] = arg_str(a, 2).into();
            }
            if let Ok(mut n) = NEXT.lock() {
                *n = Some(next);
            }
            leave(app, &s);
            String::new()
        }
        // A setting changed in the menu: a new picture shows its effect
        // (openMSX repaints while paused).
        "shot" => take_shot(&s).to_string(),
        // The page finished loading: is the menu open, with which picture.
        "opened" => if s.menu_open.load(Ordering::SeqCst) { s.shots.load(Ordering::SeqCst).to_string() } else { String::new() },
        "launchInfo" => s.launch.to_string(),
        "gameBase" => s.game.clone(),
        "listMedia" => {
            let mut files = Vec::new();
            collect_media(&s.root.join("share/software"), 0, &mut files);
            for d in crate::openmsx_home::linked(&s.ui).1 {
                collect_media(&d, 0, &mut files);
            }
            files.sort_by_key(|f| f.file_name().map(|n| n.to_string_lossy().to_lowercase()));
            let v: Vec<serde_json::Value> = files
                .iter()
                .map(|f| {
                    let name = f.file_name().map(|n| n.to_string_lossy().into_owned()).unwrap_or_default();
                    serde_json::json!({ "name": name, "path": f.to_string_lossy(), "kind": kind_of(&name) })
                })
                .collect();
            serde_json::Value::from(v).to_string()
        }
        "homePath" => s.root.join(arg_str(a, 0)).to_string_lossy().into_owned(),
        "readText" => {
            let p = PathBuf::from(arg_str(a, 0));
            let inside = p.canonicalize().ok().zip(s.root.canonicalize().ok()).is_some_and(|(p, r)| p.starts_with(r));
            if !inside {
                return String::new();
            }
            let mut b = vec![0u8; 4096];
            let n = std::fs::File::open(&p).and_then(|mut f| f.read(&mut b)).unwrap_or(0);
            // ISO-8859-1, as the Android bridge reads it.
            b[..n].iter().map(|&c| c as char).collect()
        }
        "setPauseOnMenu" => {
            let on = a.first().and_then(serde_json::Value::as_bool).unwrap_or(true);
            let _ = std::fs::write(s.ui.join("pauseonmenu"), if on { "on" } else { "off" });
            if s.menu_open.load(Ordering::SeqCst) {
                if on {
                    s.pause_for_menu();
                } else {
                    s.resume_after_menu();
                }
            }
            String::new()
        }
        "pausedByMenu" => b(s.paused_by_menu.load(Ordering::SeqCst)),
        "setAutoSave" => {
            s.auto_save.store(a.first().and_then(serde_json::Value::as_bool).unwrap_or(true), Ordering::SeqCst);
            String::new()
        }
        "romType" => std::fs::read_to_string(s.ui.join("romtype").join(&s.game)).map(|t| t.trim().to_string()).unwrap_or_default(),
        "setRomType" => {
            let t = arg_str(a, 0);
            let f = s.ui.join("romtype").join(&s.game);
            if t.is_empty() {
                let _ = std::fs::remove_file(&f);
            } else if t.len() <= 40 && t.chars().all(|c| c.is_ascii_alphanumeric() || "_+-".contains(c)) {
                let _ = std::fs::create_dir_all(s.ui.join("romtype"));
                let _ = std::fs::write(&f, t);
            }
            String::new()
        }
        "gameMemory" => std::fs::read_to_string(s.ui.join("game").join(format!("{}.json", s.game)))
            .ok()
            .filter(|t| serde_json::from_str::<serde_json::Value>(t).is_ok_and(|v| v.is_object()))
            .unwrap_or_else(|| "{}".into()),
        "setGameMemory" => {
            let f = s.ui.join("game").join(format!("{}.json", s.game));
            match serde_json::from_str::<serde_json::Value>(&arg_str(a, 0)) {
                Ok(serde_json::Value::Object(m)) if m.is_empty() => {
                    let _ = std::fs::remove_file(&f);
                }
                Ok(v @ serde_json::Value::Object(_)) => {
                    let _ = std::fs::create_dir_all(s.ui.join("game"));
                    let _ = std::fs::write(&f, v.to_string());
                }
                _ => {}
            }
            String::new()
        }
        "systemRomSha1s" => {
            // The launcher's sha1 cache (intake::system_rom_sha1s), files still there.
            let cache: std::collections::HashMap<String, (u64, u64, String)> = std::fs::read_to_string(s.ui.join("sysrom-cache.json"))
                .ok()
                .and_then(|t| serde_json::from_str(&t).ok())
                .unwrap_or_default();
            let mut v: Vec<String> = cache.iter().filter(|(p, _)| Path::new(p).exists()).map(|(_, (_, _, h))| h.clone()).filter(|h| !h.is_empty()).collect();
            v.sort();
            v.dedup();
            serde_json::Value::from(v).to_string()
        }
        "where" => s.rel(&s.root),
        _ => String::new(),
    }
}

// ---------- files of the menu page ----------

macro_rules! asset {
    ($f:literal) => {
        include_bytes!(concat!("../gen/android/app/src/main/assets/ingame/", $f)).as_slice()
    };
}

fn page_file(name: &str) -> Option<(&'static [u8], &'static str)> {
    Some(match name {
        "ingame.js" => (asset!("ingame.js"), "text/javascript; charset=utf-8"),
        "ingame.css" => (asset!("ingame.css"), "text/css; charset=utf-8"),
        "tokens.css" => (asset!("tokens.css"), "text/css; charset=utf-8"),
        "icons.js" => (asset!("icons.js"), "text/javascript; charset=utf-8"),
        "hold.js" => (asset!("hold.js"), "text/javascript; charset=utf-8"),
        "extensions.js" => (asset!("extensions.js"), "text/javascript; charset=utf-8"),
        "desktop.js" => (include_bytes!("game_menu.js").as_slice(), "text/javascript; charset=utf-8"),
        "desktop.css" => (include_bytes!("game_menu.css").as_slice(), "text/css; charset=utf-8"),
        _ => return None,
    })
}

/// index.html with the desktop window.MSX (desktop.js) loaded first.
fn index_html() -> Vec<u8> {
    let page = String::from_utf8_lossy(asset!("index.html")).into_owned();
    page.replacen(
        "<link rel=\"stylesheet\" href=\"ingame.css\">",
        "<link rel=\"stylesheet\" href=\"ingame.css\">\n<link rel=\"stylesheet\" href=\"desktop.css\">\n<script src=\"desktop.js\"></script>",
        1,
    )
    .replace("<html lang=\"ko\">", "<html lang=\"ko\" class=\"desktop\">")
    .into_bytes()
}

type Answer = (u16, &'static str, Vec<u8>);

/// What the menu page asks for: its files, the screenshot, window.MSX.
/// path is below /<token>/ingame/.
fn serve(app: &tauri::AppHandle, name: &str, body: &[u8]) -> Answer {
    if name == "index.html" {
        return (200, "text/html; charset=utf-8", index_html());
    }
    if name == "shot.png" {
        let f = current().map(|s| s.ui.join("menu-shot.png"));
        return match f.and_then(|f| std::fs::read(f).ok()) {
            Some(b) => (200, "image/png", b),
            None => (404, "text/plain", Vec::new()),
        };
    }
    if let Some(method) = name.strip_prefix("bridge/") {
        let args: Vec<serde_json::Value> = serde_json::from_slice(body).unwrap_or_default();
        return (200, "text/plain; charset=utf-8", bridge(app, method, &args).into_bytes());
    }
    match page_file(name) {
        Some((b, mime)) => (200, mime, b.to_vec()),
        None => (404, "text/plain", Vec::new()),
    }
}

// ---------- the page's server ----------
//
// The page needs synchronous answers (window.MSX, as on Android), and a
// synchronous XHR to a custom URI scheme hangs in WebKitGTK. So the page is
// served over HTTP on 127.0.0.1, under a random token: only this app's
// window knows the address.

struct Server {
    port: u16,
    token: String,
}

static SERVER: std::sync::OnceLock<Option<Server>> = std::sync::OnceLock::new();

fn token() -> String {
    use std::hash::{BuildHasher, Hasher};
    let mut out = String::new();
    for i in 0..2u64 {
        let mut h = std::collections::hash_map::RandomState::new().build_hasher();
        h.write_u64(i ^ std::process::id() as u64);
        h.write_u128(std::time::SystemTime::now().duration_since(std::time::UNIX_EPOCH).map_or(0, |d| d.as_nanos()));
        out.push_str(&format!("{:016x}", h.finish()));
    }
    out
}

fn server(app: &tauri::AppHandle) -> Option<&'static Server> {
    SERVER
        .get_or_init(|| {
            let l = std::net::TcpListener::bind(("127.0.0.1", 0)).ok()?;
            let port = l.local_addr().ok()?.port();
            let token = token();
            let (app, prefix) = (app.clone(), format!("/{token}/ingame/"));
            std::thread::spawn(move || {
                for c in l.incoming().flatten() {
                    let (app, prefix) = (app.clone(), prefix.clone());
                    std::thread::spawn(move || handle(&app, &prefix, c));
                }
            });
            Some(Server { port, token })
        })
        .as_ref()
}

/// One HTTP/1.1 request on its own connection (Connection: close).
fn handle(app: &tauri::AppHandle, prefix: &str, mut c: std::net::TcpStream) {
    let _ = c.set_read_timeout(Some(Duration::from_secs(10)));
    let mut buf = Vec::new();
    let mut chunk = [0u8; 8192];
    let head_end = loop {
        if let Some(i) = buf.windows(4).position(|w| w == b"\r\n\r\n") {
            break i + 4;
        }
        match c.read(&mut chunk) {
            Ok(0) | Err(_) => return,
            Ok(n) => buf.extend_from_slice(&chunk[..n]),
        }
        if buf.len() > 64 * 1024 {
            return;
        }
    };
    let head = String::from_utf8_lossy(&buf[..head_end]).into_owned();
    let mut lines = head.lines();
    let mut first = lines.next().unwrap_or_default().split_whitespace();
    let (_method, target) = (first.next().unwrap_or_default(), first.next().unwrap_or_default());
    let len: usize = lines
        .filter_map(|l| l.split_once(':'))
        .find(|(k, _)| k.trim().eq_ignore_ascii_case("content-length"))
        .and_then(|(_, v)| v.trim().parse().ok())
        .unwrap_or(0)
        .min(1 << 20);
    let mut body = buf[head_end..].to_vec();
    while body.len() < len {
        match c.read(&mut chunk) {
            Ok(0) | Err(_) => break,
            Ok(n) => body.extend_from_slice(&chunk[..n]),
        }
    }
    let path = target.split('?').next().unwrap_or_default();
    let (status, mime, out) = match path.strip_prefix(prefix) {
        Some(name) => serve(app, name, &body),
        None => (404, "text/plain", Vec::new()),
    };
    let reason = if status == 200 { "OK" } else { "Not Found" };
    let head = format!(
        "HTTP/1.1 {status} {reason}\r\nContent-Type: {mime}\r\nContent-Length: {}\r\nCache-Control: no-store\r\nConnection: close\r\n\r\n",
        out.len()
    );
    let _ = c.write_all(head.as_bytes()).and_then(|_| c.write_all(&out)).and_then(|_| c.flush());
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parses_output_in_pieces() {
        let mut buf = String::from("<openmsx-output>\nALSA lib x: failed\n<log level=\"error\">a &amp; b</log>\n<reply result=\"ok\">1</re");
        let v = parse(&mut buf);
        assert_eq!(v, vec![Out::Text("ALSA lib x: failed".into()), Out::Log("error".into(), "a & b".into())]);
        buf.push_str("ply>\n<update type=\"setting\" machine=\"m1\" name=\"omni_request\">menu 3</update><reply result=\"nok\">&lt;x&gt; &#45376;</reply>");
        let v = parse(&mut buf);
        assert_eq!(
            v,
            vec![
                Out::Reply(true, "1".into()),
                Out::Update { kind: "setting".into(), name: "omni_request".into(), value: "menu 3".into() },
                Out::Reply(false, "<x> 녀".into()),
            ]
        );
        assert!(buf.is_empty());
    }

    #[test]
    fn page_gets_desktop_bridge_first() {
        let h = String::from_utf8(index_html()).unwrap();
        let d = h.find("desktop.js").unwrap();
        assert!(d < h.find("icons.js").unwrap() && d < h.find("ingame.js").unwrap());
        assert!(h.contains("class=\"desktop\""));
    }
}
