# Building the earlier Tauri app for Android

> This is the Tauri app, which gets bug fixes only since 2026-12-15. The
> current OmniMSX app is the Godot one: see [godot/README.md](../godot/README.md).

The app has two parts:

- **Launcher** (this repo): Tauri 2 webview with the library and settings
  screens (`dist/`, `src-tauri/`).
- **Game screen**: openMSX itself, drawing with OpenGL ES 3.0 through SDL3,
  running in `OpenMSXActivity` (an `SDLActivity`, own `:game` process).
  `libopenmsx.so` is built from the openMSX fork
  [muhanpong/openMSX-maxiwamoto](https://github.com/muhanpong/openMSX-maxiwamoto),
  branch `topic/mobile-gles` (GLES 3.0 renderer + Android build fixes).

## Steps

1. Android SDK, NDK r27+, Rust with `aarch64-linux-android`, Node 20+.
2. Build openMSX for Android and copy it into the app:
   `NDK_HOME=... scripts/build-openmsx-android.sh /path/to/openMSX-checkout`
3. Build the APK:
   `npm install && npx tauri android build --apk --target aarch64 --debug`

## Notes

- openMSX's 3rd party step downloads SDL3, SDL3_ttf, FreeType, libpng, Tcl,
  zlib and pkgconf from their usual hosts. Where a host is blocked, put the
  same tarballs (same checksums) in `derived/3rdparty/download/` first; SDL,
  SDL_ttf and zlib publish them as GitHub release assets.
- The Gradle configuration cache is off (the Kotlin plugin fails to store
  its classpath snapshot in it).
- On the desktop the renderer can be tested on GLES with
  `make OPENMSX_GLES=true` and `SDL_VIDEO_FORCE_EGL=1`.

## Signing debug APKs with the shared key

Every debug APK must be signed with the same key, or Android refuses to
install it over the previous one. Before building, run
`scripts/use-shared-debug-key.sh` (it copies the shared key to
`~/.android/debug.keystore`). In CI, store the keystore base64-encoded in the
secret `OMNIMSX_DEBUG_KEYSTORE_B64` and decode it to `~/.android/debug.keystore`
before the Gradle build. Check a build with
`apksigner verify --print-certs <apk>`.
