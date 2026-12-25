# OmniMSX

OmniMSX is an MSX emulator app for Android, Linux and Windows. It runs the
[openMSX](https://openmsx.org/) core inside a [Godot](https://godotengine.org/)
4.5 app, with one touch-, mouse- and gamepad-friendly interface for the game
library, machine setup and in-game menu.

Status: prototype, in active development. There are no store or release
builds yet.

## What is in this repository

| Folder | What it is | State |
| --- | --- | --- |
| [`godot/`](godot/README.md) | **The OmniMSX app** (Android, Linux, Windows) | All new features go here |
| `src-tauri/`, `dist/`, `scripts/` | The earlier app: a Tauri 2 launcher with openMSX as a separate native game screen | Frozen since 2026-12-15, bug fixes only |
| [`docs/manual/`](docs/manual/README.md) | User manual (Korean) | Written for the earlier Tauri app (0.19.3) |

The emulator core is built from the openMSX fork
[muhanpong/openMSX-maxiwamoto](https://github.com/muhanpong/openMSX-maxiwamoto),
branch `master`, as a libretro core. A small GDExtension (`godot/extension/`)
connects its picture, sound, input and saved states to Godot.

## What the app does

- **Library**: sorts game files and system ROMs that you drop on the window
  (desktop) or open and share from other apps (Android), and remembers the
  machine, extensions and settings of each game.
- **Media**: cartridges, disks, tapes and hard disk images, changed while
  the game runs.
- **Saved states**: quick save, autosave and a list of saved states.
- **Rewind and fast-forward**: a jog wheel on touch screens, keys on the
  desktop.
- **Controls**: on-screen pad and MSX keyboard, Bluetooth and USB gamepads,
  button assignment, turbo.
- **Picture**: TV 4:3 or whole-pixel scaling, border width, scanlines.

Not carried over from the Tauri app yet: cheats, choosing devices for joystick
port 2 and the other ports, and adding a dropped file "just this once" without
copying it into the library.

## Build and run

- The app: [godot/README.md](godot/README.md) (Korean). CI
  ([godot.yml](.github/workflows/godot.yml)) builds an Android APK, a Linux
  AppImage and a Windows package; they are attached to each run as artifacts.
- The earlier Tauri app: [docs/BUILD-android.md](docs/BUILD-android.md) and
  [docs/BUILD-desktop.md](docs/BUILD-desktop.md).

On Android the two apps have different package names, so they install side by
side.

## System ROMs and games

The app ships only the free C-BIOS, which starts cartridges. Disks, tapes and
hard disks need the system ROMs of a real MSX machine. Use only software and
ROMs you have the rights to; the app does not download any.
