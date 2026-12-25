# Building OmniMSX for Windows and Linux

CI does this on every push and pull request (`.github/workflows/desktop.yml`).
Artifacts per run:

| Artifact | Contents |
|---|---|
| `omnimsx-<ver>-<sha>-windows-x64` | `.msi` and `-setup.exe` (NSIS) installers |
| `omnimsx-<ver>-<sha>-linux-x86_64` | `.AppImage` and `.deb` |

`step-openmsx-*` artifacts are the openMSX build handed from one job to the
next (kept 1 day); they are not for download. The Windows-VC openMSX package
also holds the old ZMBV codec (`codec/zmbv.dll` + `.inf`), which browsers
flagged as malware on download; it is dropped and never goes into the app.

The version comes from `src-tauri/tauri.conf.json` as on Android
(`scripts/set-version.sh`); the commit and build date are stamped by `build.rs`.
The Windows installers are not code-signed, so SmartScreen warns on install.
Both install for the current user, without administrator rights: the `.msi`
to `%LOCALAPPDATA%\Programs\OmniMSX` (custom WiX template
`src-tauri/windows/main.wxs`: Tauri's, with `ALLUSERS=2` +
`MSIINSTALLPERUSER=1`), the `-setup.exe` to `%LOCALAPPDATA%\OmniMSX`
(NSIS `installMode: currentUser`). An earlier per-machine install (0.21.0 and
before) is not replaced by them; remove it first.

## How it fits together

- openMSX is built from the fork (`muhanpong/openMSX-maxiwamoto`, branch
  `topic/mobile-gles` like Android) with `make staticbindist`: SDL3, FreeType,
  Tcl and the rest are linked into one program. Windows' `openmsx.exe` is
  built with Visual C++ (`build/3rdparty/3rdparty.sln` + `build/msvc/openmsx.sln`
  with MSBuild, packaged by `package.cmd ... ZIPONLY`), like the official
  Windows-VC releases. A MinGW cross-build from Linux still works locally.
- The program ships as a Tauri sidecar named `omnimsx-openmsx` (installed next
  to `omnimsx`; its own name so the .deb doesn't clash with a distro `openmsx`
  package). openMSX's system data (machines, extensions, C-BIOS, scripts) ships
  as resources `openmsx-share/` and is passed as `OPENMSX_SYSTEM_DATA`.
- Three places, the same split as Android (app ID `io.github.muhanpong.omnimsx`):

  | | Windows | Linux | Android |
  |---|---|---|---|
  | User folder (`OPENMSX_HOME`) | `Documents\OmniMSX` | XDG documents folder `/OmniMSX` (e.g. `~/문서/OmniMSX`; `~/Documents` if unset) | `Documents/OmniMSX` (folder grant; openMSX runs on a private mirror) |
  | openMSX settings (`OPENMSX_USER_DATA`) | `%APPDATA%\io.github.muhanpong.omnimsx\openmsx` | `~/.local/share/io.github.muhanpong.omnimsx/openmsx` | `filesDir/home/share` |
  | OmniMSX records | `%APPDATA%\io.github.muhanpong.omnimsx\ui` | `~/.local/share/io.github.muhanpong.omnimsx/ui` | `filesDir/ui` |

  - User folder: `share/systemroms`, `share/software`, `persistent/` (SRAM,
    disk work copies `persistent/disks/<game>/`, console history),
    `savestates/`, `screenshots/`, `replays/` (`videos/`, `soundlogs/` when
    used), `.omnimsx` marker (`OmniMSX layout 1`) in it and each layout folder.
  - openMSX settings: `settings.xml`, `imgui.ini`, `layouts/`, `.filecache`.
    The app keeps `__filepool` in `settings.xml` pointing at the user folder's
    `share/systemroms` and `share/software` (then the bundled data), since
    openMSX would otherwise look for them in this folder. openMSX's Tcl
    scripts save to `$env(OPENMSX_USER_DATA)/..` (savestates, screenshots,
    reverse bookmarks, sessions...), so the first `-command` points that Tcl
    variable back at the user folder's `share/`.
  - OmniMSX records: `game/<game>.json` (settings remembered per game),
    `romtype/<game>`, `openmsx-log.txt`. The launcher's own state (profiles,
    recent list) is in the webview storage under the same app ID.
- Library paths are relative to the user folder (`share/software/...`), as on
  Android. Disks run from a work copy, so library files stay unchanged.
- `src-tauri/tauri.linux.conf.json` / `tauri.windows.conf.json` add the
  sidecar, resources and a desktop-sized window. Android doesn't read them.

## Local build

```sh
# Linux: X11/GL/ALSA headers, plus mingw-w64 (posix threads) for Windows.
scripts/build-openmsx-desktop.sh ../openMSX linux out/openmsx
scripts/stage-openmsx-desktop.sh out/openmsx          # -> src-tauri/binaries, src-tauri/openmsx-desktop
npx tauri build --bundles appimage,deb
```

For a Windows build, build openMSX with Visual Studio as in the `openmsx-vc`
job (or cross-build `mingw-w64` with the script), put `openmsx.exe` and `share/`
in one folder, run the stage script on it (Git Bash), then
`npx tauri build --bundles msi,nsis`.
The Linux AppImage bundles GStreamer (WebKitGTK needs it) and starts WebKit
with `WEBKIT_DISABLE_DMABUF_RENDERER=1` unless set (blank page with some
host GPU drivers, e.g. on Arch/Manjaro).
Without staging, a developer build uses `$OPENMSX_BIN` or `openmsx` on PATH.

## What runs on the desktop today

- Launcher pages are the same web UI as Android.
- ▶ 시작 starts openMSX with the machine, extensions, cartridge / disk / tape,
  launcher settings and 이어하기 (loads `<game>_auto` if there is one).
- While a game runs the launcher window is hidden; it comes back when openMSX
  closes. A start that fails shows the end of openMSX's log as a toast
  (`ui/openmsx-log.txt`).
- openMSX's Quick Setup Editor, reverse bar, OSD icons and status bar start
  closed, as on Android. Its own menu bar stays: it is the only in-game menu
  on the desktop for now.

## Files in: drag and drop, an existing openMSX folder

- **Drop on the launcher window** (files, zips or folders): `drop_files`
  sorts them like Android's "open with" (`src-tauri/src/intake.rs`): known
  system ROMs (sha1 in `assets/sysrom-sha1.txt`, compiled in) go to
  `share/systemroms`; ROM / disk / tape / text to `share/software/roms`,
  `disks`, `tapes`, `texts` (several MSX files out of one zip into
  `<zip name>/`); `.oms` / `.omr` to `savestates` / `replays`. Same sha1 as a
  library file = that file; same name, other content = `name-2.ext`. The
  keep / once choice is `ui/openwith` as on Android: "once" keeps only the
  original's path in `ui/refs.json` (an outside file in the library).
- **Drop on openMSX's window**: openMSX inserts it itself. When openMSX
  closes, paths new in its recent lists (`imgui.ini`, `*.recent.name`) that
  are outside the user folder are sorted the same way and come back in the
  `openmsx-exit` event (`received`); the launcher asks keep / once.
- **Existing openMSX folder** (`Documents\openMSX` on Windows, `~/.openMSX`
  elsewhere; `src-tauri/src/openmsx_home.rs`, `ui/openmsx-link.json`):
  system ROMs and software are linked by default (added to `__filepool`
  after the user folder's, and the library lists the games), or copied;
  save states are copied (with their `.png`). Nothing is written into that
  folder; its settings.xml is not read.

## Still Android-only (to port)

- **Game menu over the game.** Android lays the web menu over the SDL view and
  talks to openMSX over its control socket. The desktop needs the same inside
  the one window (no second window): e.g. openMSX rendering into a child of
  the Tauri window, or the menu drawn by openMSX itself.
- **Auto save on leaving** (`<game>_auto` on pause). Per-game memory and
  the mapper are read at start, but only the in-game menu writes them.
- **Pickers**: BIOS import and 파일 열기 dialogs, file association. Files
  come in by drag and drop (above) or by hand.
- **Input**: virtual pad and hold gestures are touch-only; desktop wants
  keyboard shortcuts, right-click and gamepad mapping.
- Diagnostics, auto-save thumbnails, slow-device record.
- The Linux build needs glibc 2.39+ (built on Ubuntu 24.04).
