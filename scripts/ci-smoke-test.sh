#!/usr/bin/env bash
# CI smoke test: installs the debug APK on a running emulator, starts the
# launcher and then the game screen with C-BIOS, and checks that both
# processes are alive. Screenshots and logcat go to OUT.
#
#   scripts/ci-smoke-test.sh app.apk OUT
set -uo pipefail

APK=${1:?usage: $0 app.apk outdir}
OUT=${2:?usage: $0 app.apk outdir}
PKG=org.openmsx.mobile.debug
mkdir -p "$OUT"
fail=0

# Job logs need a GitHub sign-in; annotations show on the PR checks.
note() { echo "$1"; [ -n "${GITHUB_ACTIONS:-}" ] && echo "::$2::${1//%/%25}"; return 0; }

alive() { adb shell pidof "$1" > /dev/null 2>&1; }
shot() { adb exec-out screencap -p > "$OUT/$1.png" || true; }

note "abi: $(adb shell getprop ro.product.cpu.abilist | tr -d '\r')" notice
if ! out=$(adb install -r -g "$APK" 2>&1); then note "install failed: $(echo "$out" | tail -1)" error; exit 1; fi
adb logcat -c

echo "== launcher"
adb shell am start -W -n "$PKG/org.openmsx.mobile.MainActivity"
sleep 15
shot launcher
if alive "$PKG"; then note "launcher running" notice; else note "launcher NOT running" error; fail=1; fi

echo "== game screen (C-BIOS_MSX2+)"
# The game activity isn't exported; root (google_apis image) may start it.
note "adb root: $(adb root 2>&1 | tr -d '\r')" notice; sleep 3
out=$(adb shell am start -W -n "$PKG/org.openmsx.mobile.OpenMSXActivity" --es machine C-BIOS_MSX2+ 2>&1)
echo "$out"
echo "$out" | grep -iE 'error|exception|denial|Status' | head -3 | while IFS= read -r l; do note "am start: $l" notice; done
sleep 40 # first start extracts share.zip; ARM code runs translated

# On this x86_64 emulator libopenmsx.so (arm64) runs translated, with a libc
# of its own: the OPENMSX_SYSTEM_DATA/OPENMSX_HOME that OpenMSXActivity sets
# from Java don't reach it (real arm64 phones are fine). openMSX then falls
# back to its default user folder, so put the extracted share/ there and
# start again.
if ! alive "$PKG:game"; then
  EXT=/sdcard/Android/data/$PKG/files/openMSX
  if adb shell "mkdir -p $EXT && cp -r /data/data/$PKG/files/share $EXT/" ; then
    note "emulator: share/ copied to openMSX's default user folder, game started again" notice
    adb shell am start -W -n "$PKG/org.openmsx.mobile.OpenMSXActivity" --es machine C-BIOS_MSX2+ > /dev/null
    sleep 40
  fi
fi
shot game
if alive "$PKG:game"; then note "game process running" notice; else note "game process NOT running" error; fail=1; game_dead=1; fi

adb logcat -d > "$OUT/logcat.txt"
if grep -qE 'FATAL EXCEPTION|SIGSEGV|SIGABRT|UnsatisfiedLinkError' "$OUT/logcat.txt"; then
  fail=1
  grep -E -A3 'FATAL EXCEPTION|SIGSEGV|SIGABRT|UnsatisfiedLinkError' "$OUT/logcat.txt" | head -8 | cut -c1-300 \
    | while IFS= read -r l; do note "$l" error; done
fi
grep -iE 'openMSX' "$OUT/logcat.txt" | tail -40
if [ -n "${game_dead:-}" ]; then
  # Only what concerns the game process: its own lines, its start, its death.
  gpids=$(grep -oE 'Start proc ([0-9]+):'"$PKG"':game' "$OUT/logcat.txt" | grep -oE '[0-9]+' | tr '\n' '|')
  grep -E "${gpids:+ (${gpids%|}) +[0-9]+ [VDIWEF] |}(Fatal signal|Abort message|#0[0-9] pc|Process $PKG:game)" "$OUT/logcat.txt" \
    | grep -vE 'nativeloader|Access denied|OpenGLRenderer|Gralloc|WindowOnBackDispatcher|HWUI|EGL_emulation|libEGL' > "$OUT/game.txt"
  # Whole list on the run's summary page, the gist as annotations.
  if [ -n "${GITHUB_STEP_SUMMARY:-}" ]; then
    { echo '### Game process log'; echo '```'; tail -150 "$OUT/game.txt" | cut -c1-250; echo '```'; } >> "$GITHUB_STEP_SUMMARY"
  fi
  # openMSX's own output (NativeLog) says why it stopped; else the start.
  grep -E ' openMSX *: ' "$OUT/game.txt" | grep -iE 'could not|error|exception' | head -3 | cut -c1-300 \
    | while IFS= read -r l; do note "$l" error; done
  # (The emulator's GL driver prints s_gl... lines there too; skip those.)
  { grep ' openMSX-out' "$OUT/game.txt" | grep -v 's_gl' || head -9 "$OUT/game.txt"; } | tail -9 | cut -c1-300 | while IFS= read -r l; do note "$l" notice; done
  tail -9 "$OUT/game.txt" | cut -c1-300 | while IFS= read -r l; do note "$l" warning; done
fi

exit $fail
