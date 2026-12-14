//! Windows / Linux: an existing openMSX setup (Documents\openMSX on
//! Windows, ~/.openMSX elsewhere) can be used from OmniMSX.
//!
//! - System ROMs and software: "link" (default) adds the folder to openMSX's
//!   search list (__filepool) and the library lists its games, nothing is
//!   copied; "copy" copies them into the user folder (same sha1 skipped).
//! - Save states: "copy" (default) into the user folder's savestates.
//!
//! Nothing is ever written into the openMSX folder (disks run from work
//! copies in persistent/disks). openMSX's own settings.xml is not read:
//! OmniMSX keeps its settings apart. The choice is <app data>/ui/openmsx-link.json.

use crate::intake::{kind_of, rel, sha1_file, unique, walk, Intake};
use serde::{Deserialize, Serialize};
use std::collections::HashSet;
use std::path::{Path, PathBuf};
use tauri::Manager;

#[derive(Serialize, Deserialize, Clone, Debug, Default, PartialEq)]
#[serde(rename_all = "camelCase", default)]
pub struct LinkState {
    /// The openMSX folder the choice was made for ("" = none yet).
    pub path: String,
    /// link | copy | off
    pub bios: String,
    /// link | copy | off
    pub games: String,
    /// copy | off
    pub saves: String,
    /// The hint on the library / BIOS page was put away.
    pub dismissed: bool,
}

fn state_file(ui: &Path) -> PathBuf {
    ui.join("openmsx-link.json")
}

pub fn load(ui: &Path) -> LinkState {
    std::fs::read_to_string(state_file(ui)).ok().and_then(|s| serde_json::from_str(&s).ok()).unwrap_or_default()
}

fn save(ui: &Path, s: &LinkState) {
    let _ = std::fs::write(state_file(ui), serde_json::to_string_pretty(s).unwrap_or_default());
}

/// Does this look like an openMSX user folder (not ours)?
fn is_openmsx_home(p: &Path, root: &Path) -> bool {
    p.is_dir() && p != root && !p.join(".omnimsx").exists() && (p.join("share").is_dir() || p.join("savestates").is_dir())
}

/// Where a standalone openMSX keeps its user folder on this system.
pub fn default_home(app: &tauri::AppHandle) -> Option<PathBuf> {
    if cfg!(windows) {
        app.path().document_dir().ok().map(|d| d.join("openMSX"))
    } else {
        app.path().home_dir().ok().map(|h| h.join(".openMSX"))
    }
}

/// The linked folders that are in use and present now: (system ROM
/// folders, software folders). Used for __filepool, the library and BIOS
/// status.
pub fn linked(ui: &Path) -> (Vec<PathBuf>, Vec<PathBuf>) {
    let s = load(ui);
    if s.path.is_empty() {
        return (vec![], vec![]);
    }
    let home = PathBuf::from(&s.path);
    let pick = |on: bool, sub: &str| {
        let d = home.join(sub);
        if on && d.is_dir() { vec![d] } else { vec![] }
    };
    (pick(s.bios == "link", "share/systemroms"), pick(s.games == "link", "share/software"))
}

#[derive(Serialize, Default)]
pub struct Counts {
    pub bios: u32,
    pub games: u32,
    pub saves: u32,
}

fn counts(home: &Path) -> Counts {
    let mut c = Counts::default();
    let mut f = Vec::new();
    walk(&home.join("share/systemroms"), 0, &mut f);
    c.bios = f.len() as u32;
    f.clear();
    walk(&home.join("share/software"), 0, &mut f);
    c.games = f.iter().filter(|p| kind_of(&p.to_string_lossy()).is_some_and(|k| k != "OMS" && k != "OMR")).count() as u32;
    c.saves = std::fs::read_dir(home.join("savestates"))
        .map(|d| d.flatten().filter(|e| e.file_name().to_string_lossy().to_ascii_lowercase().ends_with(".oms")).count() as u32)
        .unwrap_or(0);
    c
}

/// openmsx_link with no change: what was found and what is chosen.
pub fn status(app: &tauri::AppHandle, root: &Path, ui: &Path) -> serde_json::Value {
    let s = load(ui);
    let chosen = !s.path.is_empty();
    let home = if chosen { Some(PathBuf::from(&s.path)) } else { default_home(app).filter(|h| is_openmsx_home(h, root)) };
    let Some(home) = home else {
        return serde_json::json!({ "found": false });
    };
    let missing = chosen && !home.is_dir();
    serde_json::json!({
        "found": true,
        "path": home.to_string_lossy(),
        "missing": missing,
        "chosen": chosen,
        "counts": if missing { Counts::default() } else { counts(&home) },
        "bios": if chosen { s.bios.clone() } else { "link".into() },
        "games": if chosen { s.games.clone() } else { "link".into() },
        "saves": if chosen { s.saves.clone() } else { "copy".into() },
        "dismissed": s.dismissed,
    })
}

/// Copies every file of `from` into `to` keeping sub folders, unless a file
/// with the same sha1 is already somewhere in `to` (or `known`). Returns
/// (copied, skipped).
fn copy_tree(from: &Path, to: &Path, only: impl Fn(&Path) -> bool) -> (u32, u32) {
    let mut have: HashSet<String> = HashSet::new();
    let mut mine = Vec::new();
    walk(to, 0, &mut mine);
    let sizes: HashSet<u64> = mine.iter().filter_map(|p| std::fs::metadata(p).ok().map(|m| m.len())).collect();
    let mut files = Vec::new();
    walk(from, 0, &mut files);
    files.sort();
    // Only hash our side when a size matches (most files won't).
    let mut hashed = false;
    let (mut copied, mut skipped) = (0, 0);
    for f in files {
        if !only(&f) {
            continue;
        }
        let Ok(md) = std::fs::metadata(&f) else { continue };
        let Some(sha) = sha1_file(&f) else { continue };
        if sizes.contains(&md.len()) && !hashed {
            have.extend(mine.iter().filter_map(|p| sha1_file(p)));
            hashed = true;
        }
        if have.contains(&sha) {
            skipped += 1;
            continue;
        }
        let sub = f.strip_prefix(from).map(Path::to_path_buf).unwrap_or_default();
        let dir = to.join(sub.parent().unwrap_or(Path::new("")));
        let _ = std::fs::create_dir_all(&dir);
        let dst = unique(&dir, &f.file_name().unwrap_or_default().to_string_lossy());
        if std::fs::copy(&f, &dst).is_ok() {
            have.insert(sha);
            copied += 1;
        }
    }
    (copied, skipped)
}

/// Save states (and their .png pictures): name kept, name-2 when ours
/// differs; the same file is skipped.
fn copy_saves(from: &Path, to: &Path) -> (u32, u32) {
    let _ = std::fs::create_dir_all(to);
    let Ok(rd) = std::fs::read_dir(from) else { return (0, 0) };
    let (mut copied, mut skipped) = (0, 0);
    let mut names: Vec<PathBuf> = rd.flatten().map(|e| e.path()).filter(|p| p.extension().is_some_and(|x| x.eq_ignore_ascii_case("oms"))).collect();
    names.sort();
    for f in names {
        let name = f.file_name().unwrap_or_default().to_string_lossy().into_owned();
        let same = to.join(&name);
        if same.is_file() && sha1_file(&same) == sha1_file(&f) {
            skipped += 1;
            continue;
        }
        let dst = unique(to, &name);
        if std::fs::copy(&f, &dst).is_ok() {
            copied += 1;
            let png = f.with_extension("png");
            if png.is_file() {
                let _ = std::fs::copy(&png, dst.with_extension("png"));
            }
        }
    }
    (copied, skipped)
}

/// Saves the choice and copies what is set to "copy".
pub fn apply(app: &tauri::AppHandle, root: &Path, ui: &Path, path: Option<String>, bios: &str, games: &str, saves: &str) -> Result<serde_json::Value, String> {
    let home = match path.filter(|p| !p.is_empty()) {
        Some(p) => PathBuf::from(p),
        None => default_home(app).ok_or("openMSX 폴더를 찾지 못했습니다")?,
    };
    if !is_openmsx_home(&home, root) {
        return Err("openMSX 폴더가 아닙니다 (share 또는 savestates 폴더가 없음)".into());
    }
    let ok = |v: &str, allowed: &[&str], def: &str| if allowed.contains(&v) { v.to_string() } else { def.to_string() };
    let s = LinkState {
        path: home.to_string_lossy().into_owned(),
        bios: ok(bios, &["link", "copy", "off"], "link"),
        games: ok(games, &["link", "copy", "off"], "link"),
        saves: ok(saves, &["copy", "off"], "copy"),
        dismissed: true,
    };
    let mut out = serde_json::json!({});
    if s.bios == "copy" {
        let (c, k) = copy_tree(&home.join("share/systemroms"), &root.join("share/systemroms"), |_| true);
        out["bios"] = serde_json::json!({ "copied": c, "skipped": k });
    }
    if s.games == "copy" {
        // Through the drop sorter: kinds into their folders, BIOS found in
        // there to share/systemroms, same sha1 skipped.
        let r = Intake::new(root, ui, vec![], vec![]).with_mode("keep").take_all(&[home.join("share/software")]);
        out["games"] = serde_json::json!({ "copied": r.added, "skipped": r.known, "bios": r.bios });
    }
    if s.saves == "copy" {
        let (c, k) = copy_saves(&home.join("savestates"), &root.join("savestates"));
        out["saves"] = serde_json::json!({ "copied": c, "skipped": k });
    }
    save(ui, &s);
    out["state"] = serde_json::to_value(&s).unwrap_or_default();
    Ok(out)
}

/// "나중에": hide the hint (the 설정 row stays).
pub fn dismiss(ui: &Path) {
    let mut s = load(ui);
    s.dismissed = true;
    save(ui, &s);
}

/// "연결 끊기": forget the choice (copied files stay).
pub fn unlink(ui: &Path) {
    save(ui, &LinkState { dismissed: true, ..LinkState::default() });
}

/// Library rows for a linked software folder: absolute paths, marked.
pub fn library_rows(root: &Path, dirs: &[PathBuf]) -> Vec<crate::RomEntry> {
    let mut out = Vec::new();
    for d in dirs {
        let mut files = Vec::new();
        walk(d, 0, &mut files);
        for f in files {
            let name = f.file_name().unwrap_or_default().to_string_lossy().into_owned();
            let Some(kind) = crate::kind_of(&name) else { continue };
            out.push(crate::RomEntry {
                name,
                path: rel(root, &f),
                kind: kind.into(),
                size: std::fs::metadata(&f).map(|m| m.len()).unwrap_or(0),
                outside: false,
                missing: false,
                linked: true,
            });
        }
    }
    out
}

#[cfg(test)]
mod tests {
    use super::*;

    fn tmp(name: &str) -> PathBuf {
        let d = std::env::temp_dir().join(format!("omnimsx-home-{name}-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&d);
        std::fs::create_dir_all(&d).unwrap();
        d
    }

    #[test]
    fn copy_skips_same_and_keeps_both_names() {
        let d = tmp("copy");
        let (from, to) = (d.join("from"), d.join("to"));
        std::fs::create_dir_all(from.join("sub")).unwrap();
        std::fs::create_dir_all(&to).unwrap();
        std::fs::write(from.join("a.rom"), b"same").unwrap();
        std::fs::write(from.join("sub/b.rom"), b"bbb").unwrap();
        std::fs::write(to.join("x.rom"), b"same").unwrap();
        std::fs::write(to.join("sub-b.rom"), b"zzz").unwrap();
        assert_eq!(copy_tree(&from, &to, |_| true), (1, 1));
        assert_eq!(std::fs::read(to.join("sub/b.rom")).unwrap(), b"bbb");
        assert!(!to.join("a.rom").exists());
    }

    #[test]
    fn saves_with_pictures() {
        let d = tmp("saves");
        let (from, to) = (d.join("from"), d.join("to"));
        std::fs::create_dir_all(&from).unwrap();
        std::fs::create_dir_all(&to).unwrap();
        std::fs::write(from.join("g.oms"), b"s1").unwrap();
        std::fs::write(from.join("g.png"), b"p").unwrap();
        std::fs::write(from.join("h.oms"), b"s2").unwrap();
        std::fs::write(to.join("g.oms"), b"mine").unwrap();
        std::fs::write(to.join("h.oms"), b"s2").unwrap();
        assert_eq!(copy_saves(&from, &to), (1, 1));
        assert_eq!(std::fs::read(to.join("g-2.oms")).unwrap(), b"s1");
        assert!(to.join("g-2.png").is_file());
        assert_eq!(std::fs::read(to.join("g.oms")).unwrap(), b"mine");
    }

    #[test]
    fn linked_only_when_chosen_and_present() {
        let d = tmp("linked");
        let (home, ui) = (d.join("openMSX"), d.join("ui"));
        std::fs::create_dir_all(home.join("share/systemroms")).unwrap();
        std::fs::create_dir_all(&ui).unwrap();
        assert_eq!(linked(&ui), (vec![], vec![]));
        save(&ui, &LinkState { path: home.to_string_lossy().into(), bios: "link".into(), games: "link".into(), saves: "copy".into(), dismissed: true });
        // software/ doesn't exist: only the system ROM folder is used.
        assert_eq!(linked(&ui), (vec![home.join("share/systemroms")], vec![]));
        assert!(is_openmsx_home(&home, &d.join("root")));
        std::fs::write(home.join(".omnimsx"), "x").unwrap();
        assert!(!is_openmsx_home(&home, &d.join("root")));
    }
}
