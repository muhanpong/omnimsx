# OmniMSX

<img src="docs/guide/img/icon.png" width="72" align="right" alt="">

OmniMSX is an MSX emulator for Android, Linux, Windows and, as an experiment,
iOS. It runs the [openMSX](https://openmsx.org/) core inside a
[Godot](https://godotengine.org/) 4.5 app, with one touch-, mouse- and
gamepad-friendly interface for the game library, machine setup and in-game menu.

**[Download](https://github.com/muhanpong/omnimsx/releases/latest)** ·
**[Guide (한국어)](https://muhanpong.github.io/omnimsx/)** ·
[All releases](https://github.com/muhanpong/omnimsx/releases)

<p>
<img src="docs/guide/img/game.webp" width="200" alt="A game on a phone held upright: picture, jog shuttle, function keys and pad">
<img src="docs/guide/img/menu.webp" width="200" alt="The in-game menu">
<img src="docs/guide/img/strip.webp" width="420" alt="A game window on a computer, with a row of buttons under the picture">
</p>

## Install

| System | File | Notes |
| --- | --- | --- |
| Android 7.0+, arm64 | `OmniMSX-…-android-arm64.apk` | Listed as "OmniMSX G". Installs next to the earlier Tauri app. |
| Linux x86_64 | `OmniMSX-…-linux-x86_64.AppImage` | `chmod +x`, then run. Needs OpenGL. |
| Windows x86_64 | `OmniMSX-…-windows-x86_64.zip` | Unzip, run `OmniMSX.exe`. Not signed, so SmartScreen may ask. |
| iOS 16.3+ | `OmniMSX-…-ios-unsigned.ipa` | **Pre-release, unsigned.** Sign it yourself, with AltStore, SideStore or Sideloadly for example. Only tried in the Simulator. |

The app is a test version in active development, and its interface is in Korean.

The iOS build has no file picker yet: put files in the app's folder with the
Files app ([how](https://muhanpong.github.io/omnimsx/#ios)). Recording and
"open with" are not there either.

## System ROMs and games

The app ships only the free C-BIOS, which starts cartridges. Disks, tapes and
hard disks need the system ROMs of a real MSX machine. Use only software and
ROMs you have the rights to; the app does not download any.

## What the app does

- **Library**: sorts game files and system ROMs that you drop on the window
  (desktop) or add, open and share from other apps (Android), and remembers the
  machine, extensions and settings of each game.
- **Media**: cartridges, disks, tapes and hard disk images, changed while
  the game runs. Slots trade places by a drag.
- **Saved states**: quick save, autosave and a list of saved states, with the
  contents of the disks in them.
- **Rewind and fast-forward**: a jog shuttle on touch screens, keys on the
  desktop.
- **Controls**: on-screen pad and MSX keyboard, Bluetooth and USB gamepads,
  Mega Drive pads (JoyMega), button assignment, turbo.
- **Picture**: TV 4:3 or whole-pixel scaling, border width, scanlines, and
  layouts for phones, tablets and foldables.
- **Recording**: the game's picture and sound to MP4 (not on iOS).

Not carried over from the Tauri app yet: cheats, choosing devices for joystick
port 2 and the other ports, and adding a dropped file "just this once" without
copying it into the library.

## What is in this repository

| Folder | What it is | State |
| --- | --- | --- |
| [`godot/`](godot/README.md) | **The OmniMSX app** (Android, Linux, Windows, iOS) | All new features go here |
| [`docs/guide/`](docs/guide/index.html) | The guide, one HTML page (Korean) | For the app in `godot/`, [published here](https://muhanpong.github.io/omnimsx/) |
| `src-tauri/`, `dist/`, `scripts/` | The earlier app: a Tauri 2 launcher with openMSX as a separate native game screen | Frozen since 2026-12-15, bug fixes only |
| [`docs/manual/`](docs/manual/README.md) | The earlier Tauri app's manual (Korean, 0.19.3) | Frozen |

The emulator core is built from the openMSX fork
[muhanpong/openMSX-maxiwamoto](https://github.com/muhanpong/openMSX-maxiwamoto),
branch `master`, as a libretro core. A small GDExtension (`godot/extension/`)
connects its picture, sound, input and saved states to Godot.

## Build

- The app: [godot/README.md](godot/README.md) (Korean). CI builds an Android
  APK, a Linux AppImage and a Windows package
  ([godot.yml](.github/workflows/godot.yml)) and an unsigned iOS app
  ([godot-ios.yml](.github/workflows/godot-ios.yml)); they are attached to each
  run as artifacts.
- Releases: [docs/RELEASE.md](docs/RELEASE.md) (Korean).
- The earlier Tauri app: [docs/BUILD-android.md](docs/BUILD-android.md) and
  [docs/BUILD-desktop.md](docs/BUILD-desktop.md).

## License

[GNU GPL 3](LICENSE). openMSX is under the GNU GPL, and every release carries
the source of the core it was built with. C-BIOS has its own license.
