# Android CI

`.github/workflows/android.yml` runs on pushes to `main`, on pull requests
and by hand (Actions → Android → Run workflow).

1. **apk**: builds `libopenmsx.so` and `share.zip` from
   `muhanpong/openMSX-maxiwamoto` (default `topic/mobile-gles`) with NDK r27c
   through `scripts/build-openmsx-android.sh`, then the Tauri debug APK
   (aarch64). The APK is uploaded as the run's artifact
   `omnimsx-<version>-<commit>-debug-apk` (kept 30 days).
2. **smoke-test**: installs the APK on an x86_64 API 34 emulator (ARM
   translation), opens the launcher, then the game screen with C-BIOS, and
   uploads screenshots and logcat. It fails when the APK doesn't install, the
   launcher doesn't stay up, or a Java crash shows in logcat. Results and the
   game's log lines show as annotations on the PR checks (job logs need a
   GitHub sign-in).

   The game screen can't run on this emulator: `libopenmsx.so` (arm64) runs
   under ARM translation with its own libc, so the `OPENMSX_SYSTEM_DATA` /
   `OPENMSX_HOME` variables that `OpenMSXActivity` sets from Java never reach
   it, and openMSX stops with "Couldn't find machines/C-BIOS_MSX2+.xml". This
   is reported as a warning only. Checking the game screen in CI needs an
   x86_64 build of openMSX or an arm64 emulator.

## Caching

- openMSX outputs are cached by fork commit + NDK version + build script, so
  the long openMSX build only runs when the fork moves.
- 3rd party tarballs, Rust (`rust-cache`), npm and Gradle (setup-java) are cached too.
- To build another fork branch or commit: Run workflow → `openmsx_ref`.

## Notes

- No system ROMs are used in CI; only C-BIOS from openMSX's share/.
- Signing: with the repo secret `OMNIMSX_DEBUG_KEYSTORE` (base64 of the
  shared OmniMSX debug keystore) CI signs with the same key as local builds,
  so its APKs install over them. Without it each runner uses a throwaway
  debug key (uninstall first). Never commit the keystore.
- CI APKs are smaller than local ones (~49 MB vs ~90 MB) with the same
  contents: Gradle's incremental packaging leaves the old copy of a
  replaced native library as dead space in a local APK; CI builds clean.
- openMSX's own messages (stdout/stderr) go to logcat with the tag
  `openMSX-out` (`NativeLog.java`), on phones as well as in CI.
