// Build stamp for 정보·도움말 / 진단 정보: git short sha (+ "-dirty" when the
// tree has uncommitted changes) and the UTC build date. CI can pass
// OMNIMSX_GIT_SHA / OMNIMSX_BUILD_DATE instead (e.g. a shallow or no checkout).
// The version itself has one source: "version" in tauri.conf.json (it also
// becomes the APK versionName and versionCode); scripts/set-version.sh keeps
// Cargo.toml in step.
use std::process::Command;

fn git(args: &[&str]) -> Option<String> {
    let out = Command::new("git").args(args).output().ok()?;
    if !out.status.success() {
        return None;
    }
    Some(String::from_utf8_lossy(&out.stdout).trim().to_string())
}

/// Days since 1970-01-01 -> (year, month, day), proleptic Gregorian.
fn civil(days: i64) -> (i64, i64, i64) {
    let z = days + 719_468;
    let era = z.div_euclid(146_097);
    let doe = z - era * 146_097;
    let yoe = (doe - doe / 1460 + doe / 36_524 - doe / 146_096) / 365;
    let doy = doe - (365 * yoe + yoe / 4 - yoe / 100);
    let mp = (5 * doy + 2) / 153;
    let d = doy - (153 * mp + 2) / 5 + 1;
    let m = if mp < 10 { mp + 3 } else { mp - 9 };
    (yoe + era * 400 + if m <= 2 { 1 } else { 0 }, m, d)
}

fn main() {
    let sha = std::env::var("OMNIMSX_GIT_SHA").ok().filter(|s| !s.is_empty()).or_else(|| {
        let s = git(&["rev-parse", "--short=7", "HEAD"])?;
        let dirty = git(&["status", "--porcelain", "--untracked-files=no"]).map_or(false, |o| !o.is_empty());
        Some(if dirty { format!("{s}-dirty") } else { s })
    });
    let date = std::env::var("OMNIMSX_BUILD_DATE").ok().filter(|s| !s.is_empty()).unwrap_or_else(|| {
        let secs = std::time::SystemTime::now().duration_since(std::time::UNIX_EPOCH).map(|d| d.as_secs() as i64).unwrap_or(0);
        let (y, m, d) = civil(secs.div_euclid(86_400));
        format!("{y:04}-{m:02}-{d:02}")
    });
    println!("cargo:rustc-env=OMNIMSX_GIT_SHA={}", sha.unwrap_or_else(|| "unknown".into()));
    println!("cargo:rustc-env=OMNIMSX_BUILD_DATE={date}");
    println!("cargo:rerun-if-env-changed=OMNIMSX_GIT_SHA");
    println!("cargo:rerun-if-env-changed=OMNIMSX_BUILD_DATE");
    if let Some(dir) = git(&["rev-parse", "--absolute-git-dir"]) {
        println!("cargo:rerun-if-changed={dir}/HEAD");
        println!("cargo:rerun-if-changed={dir}/index");
        if let Some(r) = git(&["symbolic-ref", "-q", "HEAD"]) {
            println!("cargo:rerun-if-changed={dir}/{r}");
        }
    }
    tauri_build::build()
}
