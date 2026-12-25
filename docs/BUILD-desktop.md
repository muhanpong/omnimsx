# Building the earlier Tauri app for Windows and Linux

> This is the Tauri app, which gets bug fixes only since 2026-12-15. The
> current OmniMSX app, on the desktop too, is the Godot one: see
> [godot/README.md](../godot/README.md).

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

- openMSX is built from the fork (`muhanpong/openMSX-maxiwamoto`; the branch
  is `OPENMSX_REF` in the workflow) with `make staticbindist`: SDL3, FreeType,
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
  closed, as on Android, and its menu bar is left out
  (`OPENMSX_HIDE_MENU_BAR=1`, fork).

## Game menu (in a game)

The same web menu as Android (`gen/android/.../assets/ingame`, one copy),
over the game window (`src-tauri/src/game_menu.rs`):

- openMSX runs with `-control stdio`: the app sends `<command>`s on its stdin
  and reads replies and updates on stdout (stdout's messages go on to
  `ui/openmsx-log.txt`). With `-control`, openMSX leaves the renderer and
  power to the controller, so the app sets them right after start.
  (Windows' socket would need SSPI; stdio works the same everywhere.)
- **F10**, or the **☰ F10** button that shows in the game window's bottom
  right corner for 3 seconds after the mouse moves
  (`src-tauri/src/omnimsx-desktop.tcl`, passed with `-script`), sets the
  setting `omni_request`; its update opens the menu. The button takes a
  click only while the mouse is over it, so an MSX mouse keeps its clicks.
- Opening: pause (메뉴를 열면 일시정지, as on Android), screenshot to
  `ui/menu-shot.png`, then a borderless always-on-top window exactly over the
  game window, the picture behind the panel. After a setting that changes the
  picture, a new screenshot shows its effect (openMSX repaints while
  paused). ✕, 계속하기, Esc at a tab root or F10 close it and resume.
  라이브러리 saves `<game>_auto` and closes openMSX; a game picked in the
  menu (받은 파일, cartridge swap) starts from the launcher via `pending_open`.
- The page is served on `127.0.0.1:<random port>/<random token>/ingame/`
  (a synchronous XHR to a custom URI scheme hangs in WebKitGTK); its
  `window.MSX` (`src-tauri/src/game_menu.js`) posts to `bridge/<method>`
  there. Methods the desktop doesn't have (rotation, on-screen controls,
  system bars, share sheet) are left out, so the page hides those items.
  화면 › 게임 창 sets the window size (1-4×) and full screen instead.
- The game window has no system title bar (`OPENMSX_BORDERLESS=1`, fork):
  **Alt + drag** moves it, the menu sets its size, F11 / Alt+Enter full
  screen. It opens where the launcher window was (`imgui.ini` `windowPos`),
  and the fork reports where it is as
  `<update type="status" name="window">x y w h</update>`, which the menu
  window follows.
- Auto save every 2 minutes while playing, and on 라이브러리 (menu switch
  자동 저장, as on Android).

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

## Android-only in the Tauri app

These will not be ported here; new work goes into the Godot app.

- **Auto save when the game window is closed directly** (its close button
  is gone, but Alt+F4 still closes it): the menu's 라이브러리 and the
  2-minute auto save cover the rest.
- **Pickers**: BIOS import and 파일 열기 dialogs, file association. Files
  come in by drag and drop (above) or by hand.
- **Input**: virtual pad and hold gestures are touch-only.
- Diagnostics, auto-save thumbnails, slow-device record.
- The Linux build needs glibc 2.39+ (built on Ubuntu 24.04).
