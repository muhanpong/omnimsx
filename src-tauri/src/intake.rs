//! Windows / Linux: files dropped on the launcher or the game window, sorted
//! into the user folder the way Android sorts files opened from other apps
//! (OpenWithActivity.place, Received.java):
//!
//! - a known system ROM (sha1 in assets/sysrom-sha1.txt) -> share/systemroms
//! - ROM / disk / tape / text -> share/software/roms, disks, tapes, texts;
//!   several MSX files out of one zip go into a folder of their own there
//! - save state / replay -> savestates / replays
//! - a file the library already has (same sha1) is used from there
//!
//! Zips are unpacked (openMSX only reads a zip's first file). A dropped
//! folder is walked. "이번만" (mode once, or ask until answered) copies
//! nothing: the original's path is kept in <app data>/ui/refs.json and the
//! library lists it as an outside file, as on Android.
//!
//! Same name, other content: both are kept, the new one as name-2.ext.

use serde::{Deserialize, Serialize};
use std::collections::{HashMap, HashSet};
use std::io::Read;
use std::path::{Path, PathBuf};
use std::sync::OnceLock;

/// Largest single file taken (as on Android).
const MAX: u64 = 64 << 20;
const SYSROMS: &str = include_str!("../gen/android/app/src/main/assets/sysrom-sha1.txt");

/// sha1 of every system ROM the bundled machines and extensions know.
pub fn sysroms() -> &'static HashSet<&'static str> {
    static S: OnceLock<HashSet<&'static str>> = OnceLock::new();
    S.get_or_init(|| SYSROMS.lines().map(str::trim).filter(|l| !l.is_empty()).collect())
}

/// ROM/DSK/CAS as openMSX takes them, plus save states, replays and text.
pub fn kind_of(name: &str) -> Option<&'static str> {
    if let Some(k) = crate::kind_of(name) {
        return Some(k);
    }
    let n = name.to_ascii_lowercase();
    if n.ends_with(".oms") {
        Some("OMS")
    } else if n.ends_with(".omr") {
        Some("OMR")
    } else if n.ends_with(".txt") || n.ends_with(".bas") || n.ends_with(".asc") {
        Some("TXT")
    } else {
        None
    }
}

/// Library folder for a kind (Received.libraryDir).
pub fn library_dir(kind: &str) -> &'static str {
    match kind {
        "ROM" => "share/software/roms/",
        "DSK" => "share/software/disks/",
        "CAS" => "share/software/tapes/",
        "TXT" => "share/software/texts/",
        _ => "share/software/",
    }
}

pub fn sha1_bytes(b: &[u8]) -> String {
    sha1_smol::Sha1::from(b).digest().to_string()
}

pub fn sha1_file(p: &Path) -> Option<String> {
    let mut f = std::fs::File::open(p).ok()?;
    let mut h = sha1_smol::Sha1::new();
    let mut buf = vec![0u8; 64 * 1024];
    loop {
        let n = f.read(&mut buf).ok()?;
        if n == 0 {
            break;
        }
        h.update(&buf[..n]);
    }
    Some(h.digest().to_string())
}

/// Path relative to the user folder with '/' (as list_roms gives), or the
/// absolute path for a file elsewhere.
pub fn rel(root: &Path, p: &Path) -> String {
    p.strip_prefix(root).map_or_else(
        |_| p.to_string_lossy().into_owned(),
        |r| r.components().map(|c| c.as_os_str().to_string_lossy()).collect::<Vec<_>>().join("/"),
    )
}

/// dir/name, or dir/name-2.ext, -3... when that is taken.
pub fn unique(dir: &Path, name: &str) -> PathBuf {
    let first = dir.join(name);
    if !first.exists() {
        return first;
    }
    let (stem, ext) = match name.rfind('.') {
        Some(i) if i > 0 => (&name[..i], &name[i..]),
        _ => (name, ""),
    };
    (2..).map(|i| dir.join(format!("{stem}-{i}{ext}"))).find(|p| !p.exists()).unwrap()
}

/// Files under dir (depth-limited), skipping dot files and the marker.
pub fn walk(dir: &Path, depth: u32, out: &mut Vec<PathBuf>) {
    let Ok(rd) = std::fs::read_dir(dir) else { return };
    for e in rd.flatten() {
        let name = e.file_name().to_string_lossy().into_owned();
        if name.starts_with('.') {
            continue;
        }
        let p = e.path();
        match e.metadata() {
            Ok(m) if m.is_dir() => {
                if depth < 8 {
                    walk(&p, depth + 1, out);
                }
            }
            Ok(m) if m.is_file() => out.push(p),
            _ => {}
        }
    }
}

fn safe_name(name: &str) -> String {
    let n = name.rsplit(['/', '\\']).next().unwrap_or(name);
    n.chars().map(|c| if "<>:\"|?*".contains(c) || c.is_control() { '_' } else { c }).collect()
}

// ---------- the choice (ui/openwith, shared names with Android) ----------

pub fn mode(ui: &Path) -> String {
    match std::fs::read_to_string(ui.join("openwith")).map(|s| s.trim().to_string()) {
        Ok(m) if m == "keep" || m == "once" => m,
        _ => "ask".into(),
    }
}

pub fn set_mode(ui: &Path, m: &str) {
    if ["ask", "keep", "once"].contains(&m) {
        let _ = std::fs::write(ui.join("openwith"), m);
    }
}

// ---------- outside files (ui/refs.json) ----------

#[derive(Serialize, Deserialize, Clone, Debug)]
pub struct Ref {
    /// The original, absolute.
    pub path: String,
    pub name: String,
    pub kind: String,
    pub size: u64,
    pub sha1: String,
}

pub fn read_refs(ui: &Path) -> Vec<Ref> {
    std::fs::read_to_string(ui.join("refs.json")).ok().and_then(|s| serde_json::from_str(&s).ok()).unwrap_or_default()
}

fn write_refs(ui: &Path, refs: &[Ref]) {
    let f = ui.join("refs.json");
    let tmp = ui.join("refs.json.tmp");
    if std::fs::write(&tmp, serde_json::to_string(refs).unwrap_or_default()).is_ok() && std::fs::rename(&tmp, &f).is_err() {
        let _ = std::fs::write(&f, serde_json::to_string(refs).unwrap_or_default());
    }
}

pub fn forget(ui: &Path, path: &str) -> bool {
    let mut refs = read_refs(ui);
    let n = refs.len();
    refs.retain(|r| r.path != path);
    write_refs(ui, &refs);
    refs.len() != n
}

/// The MSX file inside a one-file zip (for keeping it in the library).
fn first_msx_entry(zip: &Path) -> Option<(String, Vec<u8>)> {
    let mut a = zip::ZipArchive::new(std::fs::File::open(zip).ok()?).ok()?;
    for i in 0..a.len() {
        let mut e = a.by_index(i).ok()?;
        if e.is_dir() || e.size() > MAX {
            continue;
        }
        let name = safe_name(e.name());
        if name.starts_with('.') || kind_of(&name).is_none() {
            continue;
        }
        let mut b = Vec::with_capacity(e.size() as usize);
        e.read_to_end(&mut b).ok()?;
        return Some((name, b));
    }
    None
}

/// "라이브러리에 보관": copies outside files (refs, or files in a linked
/// openMSX folder) into share/software/<kind>/. Returns the new paths
/// (relative to the user folder); a path that could not be kept is returned
/// as it was.
pub fn keep(root: &Path, ui: &Path, paths: &[String], kinds: &[String]) -> Vec<String> {
    let refs = read_refs(ui);
    let mut out = Vec::new();
    for (i, p) in paths.iter().enumerate() {
        let src = PathBuf::from(p);
        if !src.is_absolute() || src.starts_with(root) {
            out.push(p.clone());
            continue;
        }
        let r = refs.iter().find(|r| &r.path == p);
        let kind = r.map(|r| r.kind.clone()).or_else(|| kinds.get(i).cloned()).unwrap_or_else(|| "ROM".into());
        let dir = root.join(library_dir(&kind));
        let _ = std::fs::create_dir_all(&dir);
        let name = r.map_or_else(|| safe_name(&src.file_name().unwrap_or_default().to_string_lossy()), |r| r.name.clone());
        let done = if name.to_ascii_lowercase().ends_with(".zip") {
            first_msx_entry(&src).and_then(|(n, b)| {
                let to = unique(&dir, &n);
                std::fs::write(&to, b).ok().map(|_| to)
            })
        } else {
            let to = unique(&dir, &name);
            std::fs::copy(&src, &to).ok().map(|_| to)
        };
        match done {
            Some(to) => {
                forget(ui, p);
                out.push(rel(root, &to));
            }
            None => out.push(p.clone()),
        }
    }
    out
}

// ---------- sorting ----------

#[derive(Serialize, Clone, Debug)]
pub struct Placed {
    pub name: String,
    /// Relative to the user folder, or absolute for an outside file.
    pub path: String,
    pub kind: String,
    pub outside: bool,
}

#[derive(Serialize, Default, Debug)]
pub struct Report {
    /// Games, disks, tapes and texts (new, already there, or outside).
    pub items: Vec<Placed>,
    /// Items new to the library (copied, or kept as outside files).
    pub added: u32,
    /// New system ROMs put into share/systemroms.
    pub bios: u32,
    /// Files the library (or share/systemroms) already had.
    pub known: u32,
    /// Save states and replays.
    pub saves: u32,
    /// Not an MSX file (or too big).
    pub unknown: u32,
    /// Some items are outside files and the choice is still "ask".
    pub ask: bool,
}

enum Data<'a> {
    File(&'a Path),
    Bytes(&'a [u8]),
}

pub struct Intake<'a> {
    root: &'a Path,
    ui: &'a Path,
    mode: String,
    /// Other folders whose files count as "already have" (a linked openMSX
    /// share/software).
    more_lib: Vec<PathBuf>,
    more_sys: Vec<PathBuf>,
    lib: Option<HashMap<u64, Vec<PathBuf>>>,
    sys: Option<HashSet<String>>,
    hashes: HashMap<PathBuf, String>,
    refs: Vec<Ref>,
    refs_changed: bool,
    pub report: Report,
}

impl<'a> Intake<'a> {
    pub fn new(root: &'a Path, ui: &'a Path, more_lib: Vec<PathBuf>, more_sys: Vec<PathBuf>) -> Self {
        Intake {
            root,
            ui,
            mode: mode(ui),
            more_lib,
            more_sys,
            lib: None,
            sys: None,
            hashes: HashMap::new(),
            refs: read_refs(ui),
            refs_changed: false,
            report: Report::default(),
        }
    }

    pub fn with_mode(mut self, m: &str) -> Self {
        self.mode = m.into();
        self
    }

    pub fn take_all(mut self, paths: &[PathBuf]) -> Report {
        for p in paths {
            if p.is_dir() {
                let mut files = Vec::new();
                walk(p, 0, &mut files);
                files.sort();
                for f in files {
                    self.take_file(&f);
                }
            } else if p.is_file() {
                self.take_file(p);
            }
        }
        if self.refs_changed {
            write_refs(self.ui, &self.refs);
        }
        self.report.ask = self.mode == "ask" && self.report.items.iter().any(|i| i.outside);
        self.report
    }

    fn take_file(&mut self, p: &Path) {
        let name = safe_name(&p.file_name().unwrap_or_default().to_string_lossy());
        let size = std::fs::metadata(p).map(|m| m.len()).unwrap_or(0);
        if name.to_ascii_lowercase().ends_with(".zip") {
            self.take_zip(p, &name);
            return;
        }
        let kind = kind_of(&name);
        // Unknown names are hashed only when small enough to be a system ROM.
        if size == 0 || size > MAX || (kind.is_none() && size > (4 << 20)) {
            self.report.unknown += 1;
            return;
        }
        let Some(sha) = sha1_file(p) else {
            self.report.unknown += 1;
            return;
        };
        self.place(Data::File(p), &name, size, &sha, kind, "", Some((p, &name)));
    }

    fn take_zip(&mut self, zip: &Path, zip_name: &str) {
        let Some(mut a) = std::fs::File::open(zip).ok().and_then(|f| zip::ZipArchive::new(f).ok()) else {
            self.report.unknown += 1;
            return;
        };
        let names: Vec<(usize, String, u64)> = (0..a.len())
            .filter_map(|i| {
                let e = a.by_index(i).ok()?;
                let n = safe_name(e.name());
                (!e.is_dir() && !n.is_empty() && !n.starts_with('.')).then(|| (i, n, e.size()))
            })
            .collect();
        let msx = names.iter().filter(|(_, n, _)| kind_of(n).is_some()).count();
        // One file in it: openMSX reads it from the zip, so it can stay
        // outside as a link. Several: they go to the library, in a folder.
        let set = if msx > 1 { format!("{}/", safe_name(&zip_name[..zip_name.len() - 4])) } else { String::new() };
        for (i, n, size) in names {
            let kind = kind_of(&n);
            if size == 0 || size > MAX || (kind.is_none() && size > (4 << 20)) {
                self.report.unknown += 1;
                continue;
            }
            let mut b = Vec::with_capacity(size as usize);
            if a.by_index(i).ok().and_then(|mut e| e.read_to_end(&mut b).ok()).is_none() {
                self.report.unknown += 1;
                continue;
            }
            let sha = sha1_bytes(&b);
            let link = (msx == 1).then_some((zip, zip_name));
            self.place(Data::Bytes(&b), &n, size, &sha, kind, &set, link);
        }
    }

    fn sys_have(&mut self) -> &mut HashSet<String> {
        if self.sys.is_none() {
            let mut files = Vec::new();
            walk(&self.root.join("share/systemroms"), 0, &mut files);
            for d in &self.more_sys {
                walk(d, 0, &mut files);
            }
            self.sys = Some(files.iter().filter(|f| std::fs::metadata(f).is_ok_and(|m| m.len() <= MAX)).filter_map(|f| sha1_file(f)).collect());
        }
        self.sys.as_mut().unwrap()
    }

    /// A library file with the same size and sha1.
    fn find_same(&mut self, size: u64, sha: &str) -> Option<PathBuf> {
        if self.lib.is_none() {
            let mut files = Vec::new();
            walk(&self.root.join("share/software"), 0, &mut files);
            for d in &self.more_lib {
                walk(d, 0, &mut files);
            }
            let mut m: HashMap<u64, Vec<PathBuf>> = HashMap::new();
            for f in files {
                if let Ok(md) = std::fs::metadata(&f) {
                    m.entry(md.len()).or_default().push(f);
                }
            }
            self.lib = Some(m);
        }
        let cands = self.lib.as_ref().unwrap().get(&size).cloned().unwrap_or_default();
        for c in cands {
            let h = match self.hashes.get(&c) {
                Some(h) => h.clone(),
                None => {
                    let h = sha1_file(&c).unwrap_or_default();
                    self.hashes.insert(c.clone(), h.clone());
                    h
                }
            };
            if h == sha {
                return Some(c);
            }
        }
        None
    }

    fn write(&mut self, data: &Data, to: &Path) -> bool {
        if let Some(d) = to.parent() {
            let _ = std::fs::create_dir_all(d);
        }
        let ok = match data {
            Data::File(p) => std::fs::copy(p, to).is_ok(),
            Data::Bytes(b) => std::fs::write(to, b).is_ok(),
        };
        if !ok {
            let _ = std::fs::remove_file(to);
        }
        ok
    }

    #[allow(clippy::too_many_arguments)]
    fn place(&mut self, data: Data, name: &str, size: u64, sha: &str, kind: Option<&'static str>, set: &str, link: Option<(&Path, &str)>) {
        if sysroms().contains(sha) {
            if self.sys_have().contains(sha) {
                self.report.known += 1;
                return;
            }
            let to = unique(&self.root.join("share/systemroms"), name);
            if self.write(&data, &to) {
                self.sys_have().insert(sha.to_string());
                self.report.bios += 1;
            }
            return;
        }
        let Some(kind) = kind else {
            self.report.unknown += 1;
            return;
        };
        if kind == "OMS" || kind == "OMR" {
            let dir = self.root.join(if kind == "OMS" { "savestates" } else { "replays" });
            let same = dir.join(name);
            if same.is_file() && std::fs::metadata(&same).is_ok_and(|m| m.len() == size) && sha1_file(&same).as_deref() == Some(sha) {
                self.report.known += 1;
                return;
            }
            let to = unique(&dir, name);
            if self.write(&data, &to) {
                self.report.saves += 1;
            }
            return;
        }
        if let Some(have) = self.find_same(size, sha) {
            self.report.known += 1;
            let outside = !have.starts_with(self.root);
            self.report.items.push(Placed { name: name.into(), path: rel(self.root, &have), kind: kind.into(), outside });
            return;
        }
        if self.mode != "keep" {
            if let Some((orig, oname)) = link {
                // Played from where it is: only a link, no copy.
                let path = orig.to_string_lossy().into_owned();
                self.refs.retain(|r| r.path != path && r.sha1 != sha);
                let osize = std::fs::metadata(orig).map(|m| m.len()).unwrap_or(size);
                self.refs.push(Ref { path: path.clone(), name: oname.into(), kind: kind.into(), size: osize, sha1: sha.into() });
                self.refs_changed = true;
                self.report.added += 1;
                self.report.items.push(Placed { name: oname.into(), path, kind: kind.into(), outside: true });
                return;
            }
        }
        let to = unique(&self.root.join(library_dir(kind)).join(set), name);
        if self.write(&data, &to) {
            if let Some(m) = self.lib.as_mut() {
                m.entry(size).or_default().push(to.clone());
            }
            self.hashes.insert(to.clone(), sha.into());
            self.report.added += 1;
            self.report.items.push(Placed { name: name.into(), path: rel(self.root, &to), kind: kind.into(), outside: false });
        }
    }
}

// ---------- files put in during a game ----------

/// Media openMSX remembers as recently inserted (imgui.ini "*.recent.name"),
/// which includes files dropped on its window.
pub fn recent_media(user_data: &Path) -> HashSet<String> {
    std::fs::read_to_string(user_data.join("imgui.ini"))
        .map(|s| {
            s.lines()
                .filter_map(|l| l.split_once(".recent.name=").map(|(_, v)| v.trim().to_string()))
                .filter(|v| !v.is_empty())
                .collect()
        })
        .unwrap_or_default()
}

/// Files that were put into the game from outside the user folder (and not
/// already known as outside or linked): newly in openMSX's recent lists.
pub fn new_outside(before: &HashSet<String>, after: &HashSet<String>, root: &Path, ui: &Path, linked: &[PathBuf]) -> Vec<PathBuf> {
    let refs: HashSet<String> = read_refs(ui).into_iter().map(|r| r.path).collect();
    let mut v: Vec<PathBuf> = after
        .difference(before)
        .filter(|p| !refs.contains(*p))
        .map(PathBuf::from)
        .filter(|p| p.is_absolute() && p.is_file() && !p.starts_with(root) && !linked.iter().any(|l| p.starts_with(l)))
        .collect();
    v.sort();
    v
}

// ---------- system ROM sha1 (machine picker status) ----------

/// sha1 of the files in the given system ROM folders. A zip counts as its
/// first file (what openMSX reads). Hashes are cached in ui/sysrom-cache.json
/// by path, size and time.
pub fn system_rom_sha1s(ui: &Path, dirs: &[PathBuf]) -> (Vec<String>, u32) {
    type Cache = HashMap<String, (u64, u64, String)>;
    let cache_file = ui.join("sysrom-cache.json");
    let old: Cache = std::fs::read_to_string(&cache_file).ok().and_then(|s| serde_json::from_str(&s).ok()).unwrap_or_default();
    let mut new: Cache = HashMap::new();
    let mut files = Vec::new();
    for d in dirs {
        walk(d, 0, &mut files);
    }
    let mut set = HashSet::new();
    let mut count = 0;
    for f in files {
        let Ok(md) = std::fs::metadata(&f) else { continue };
        if md.len() > MAX {
            continue;
        }
        count += 1;
        let t = md.modified().ok().and_then(|t| t.duration_since(std::time::UNIX_EPOCH).ok()).map_or(0, |d| d.as_secs());
        let key = f.to_string_lossy().into_owned();
        let sha = match old.get(&key) {
            Some((s, tt, h)) if *s == md.len() && *tt == t => h.clone(),
            _ => {
                let h = if key.to_ascii_lowercase().ends_with(".zip") {
                    zip_first_sha(&f)
                } else {
                    sha1_file(&f)
                };
                h.unwrap_or_default()
            }
        };
        if !sha.is_empty() {
            set.insert(sha.clone());
        }
        new.insert(key, (md.len(), t, sha));
    }
    if new != old {
        let _ = std::fs::write(&cache_file, serde_json::to_string(&new).unwrap_or_default());
    }
    let mut v: Vec<String> = set.into_iter().collect();
    v.sort();
    (v, count)
}

fn zip_first_sha(p: &Path) -> Option<String> {
    let mut a = zip::ZipArchive::new(std::fs::File::open(p).ok()?).ok()?;
    let mut e = a.by_index(0).ok()?;
    if e.size() > MAX {
        return None;
    }
    let mut b = Vec::new();
    e.read_to_end(&mut b).ok()?;
    Some(sha1_bytes(&b))
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::io::Write;

    fn tmp(name: &str) -> PathBuf {
        let d = std::env::temp_dir().join(format!("omnimsx-intake-{name}-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&d);
        std::fs::create_dir_all(&d).unwrap();
        d
    }

    fn zip_of(path: &Path, files: &[(&str, &[u8])]) {
        let mut z = zip::ZipWriter::new(std::fs::File::create(path).unwrap());
        for (n, b) in files {
            z.start_file(*n, zip::write::SimpleFileOptions::default()).unwrap();
            z.write_all(b).unwrap();
        }
        z.finish().unwrap();
    }

    #[test]
    fn sorts_by_kind_and_keeps_both_names() {
        let d = tmp("kinds");
        let (root, ui, src) = (d.join("root"), d.join("ui"), d.join("src"));
        for p in [&root, &ui, &src] {
            std::fs::create_dir_all(p).unwrap();
        }
        std::fs::write(src.join("a.rom"), b"rom a").unwrap();
        std::fs::write(src.join("b.dsk"), b"disk b").unwrap();
        std::fs::write(src.join("s.oms"), b"state").unwrap();
        std::fs::write(src.join("readme.pdf"), b"nope").unwrap();
        std::fs::create_dir_all(root.join("share/software/roms")).unwrap();
        std::fs::write(root.join("share/software/roms/a.rom"), b"other a").unwrap();
        let r = Intake::new(&root, &ui, vec![], vec![]).with_mode("keep").take_all(&[src.clone()]);
        let paths: Vec<_> = r.items.iter().map(|i| i.path.as_str()).collect();
        assert_eq!(paths, ["share/software/roms/a-2.rom", "share/software/disks/b.dsk"]);
        assert_eq!((r.saves, r.unknown, r.ask, r.added), (1, 1, false, 2));
        assert!(root.join("savestates/s.oms").is_file());
        // Again: everything is already there.
        let r = Intake::new(&root, &ui, vec![], vec![]).with_mode("keep").take_all(&[src]);
        assert_eq!((r.known, r.items.len()), (3, 2));
        assert!(!root.join("share/software/roms/a-3.rom").exists());
    }

    #[test]
    fn once_keeps_a_link_and_keep_copies_it() {
        let d = tmp("once");
        let (root, ui) = (d.join("root"), d.join("ui"));
        std::fs::create_dir_all(&root).unwrap();
        std::fs::create_dir_all(&ui).unwrap();
        let f = d.join("game.rom");
        std::fs::write(&f, b"game").unwrap();
        let r = Intake::new(&root, &ui, vec![], vec![]).take_all(std::slice::from_ref(&f));
        assert!(r.ask && r.items[0].outside);
        assert_eq!(r.items[0].path, f.to_string_lossy());
        assert_eq!(read_refs(&ui).len(), 1);
        assert!(!root.join("share/software/roms/game.rom").exists());
        let kept = keep(&root, &ui, &[r.items[0].path.clone()], &["ROM".into()]);
        assert_eq!(kept, ["share/software/roms/game.rom"]);
        assert!(read_refs(&ui).is_empty());
    }

    #[test]
    fn zips_unpack_into_a_set_folder() {
        let d = tmp("zip");
        let (root, ui) = (d.join("root"), d.join("ui"));
        std::fs::create_dir_all(&root).unwrap();
        std::fs::create_dir_all(&ui).unwrap();
        let z = d.join("Game Set.zip");
        zip_of(&z, &[("Game Set/disk1.dsk", b"d1"), ("Game Set/disk2.dsk", b"d2"), ("readme.txt", b"hi")]);
        // Several MSX files: into the library even when the choice is "once".
        let r = Intake::new(&root, &ui, vec![], vec![]).with_mode("once").take_all(&[z]);
        let paths: Vec<_> = r.items.iter().map(|i| i.path.as_str()).collect();
        assert_eq!(paths, ["share/software/disks/Game Set/disk1.dsk", "share/software/disks/Game Set/disk2.dsk", "share/software/texts/Game Set/readme.txt"]);
        // One MSX file: a link to the zip itself.
        let one = d.join("one.zip");
        zip_of(&one, &[("x.rom", b"xx")]);
        let r = Intake::new(&root, &ui, vec![], vec![]).with_mode("once").take_all(std::slice::from_ref(&one));
        assert_eq!((r.items[0].kind.as_str(), r.items[0].outside), ("ROM", true));
        assert_eq!(r.items[0].path, one.to_string_lossy());
        let kept = keep(&root, &ui, &[r.items[0].path.clone()], &[]);
        assert_eq!(std::fs::read(root.join(&kept[0])).unwrap(), b"xx");
    }

    #[test]
    fn bios_by_sha1() {
        let d = tmp("bios");
        let (root, ui) = (d.join("root"), d.join("ui"));
        std::fs::create_dir_all(&root).unwrap();
        std::fs::create_dir_all(&ui).unwrap();
        // Any listed sha1 is a system ROM; fake one by checking the rule on a
        // file whose sha1 is not listed, then on the list itself.
        let f = d.join("bios.rom");
        std::fs::write(&f, b"not a bios").unwrap();
        assert!(!sysroms().contains(sha1_file(&f).unwrap().as_str()));
        assert!(sysroms().len() > 300);
        assert!(sysroms().iter().all(|s| s.len() == 40));
    }

    #[test]
    fn recent_media_and_new_outside() {
        let d = tmp("recent");
        let (root, ui, ud) = (d.join("root"), d.join("ui"), d.join("ud"));
        for p in [&root, &ui, &ud] {
            std::fs::create_dir_all(p).unwrap();
        }
        let out = d.join("dropped.dsk");
        std::fs::write(&out, b"x").unwrap();
        let inside = root.join("in.rom");
        std::fs::write(&inside, b"y").unwrap();
        std::fs::write(ud.join("imgui.ini"), format!("[openmsx][media]\ndiska.recent.name={}\ncarta.recent.name={}\n", out.display(), inside.display())).unwrap();
        let after = recent_media(&ud);
        assert_eq!(after.len(), 2);
        let v = new_outside(&HashSet::new(), &after, &root, &ui, &[]);
        assert_eq!(v, [out.clone()]);
        assert!(new_outside(&after, &after, &root, &ui, &[]).is_empty());
    }
}
