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

alive() { adb shell pidof "$1" > /dev/null 2>&1; }
shot() { adb exec-out screencap -p > "$OUT/$1.png" || true; }

adb install -r -g "$APK" || { echo "install failed"; exit 1; }
adb logcat -c

echo "== launcher"
adb shell am start -W -n "$PKG/org.openmsx.mobile.MainActivity"
sleep 15
shot launcher
if alive "$PKG"; then echo "launcher running"; else echo "launcher NOT running"; fail=1; fi

echo "== game screen (C-BIOS_MSX2+)"
# The game activity isn't exported; root (google_apis image) may start it.
adb root > /dev/null 2>&1 && sleep 3
adb shell am start -W -n "$PKG/org.openmsx.mobile.OpenMSXActivity" --es machine C-BIOS_MSX2+
sleep 40 # first start extracts share.zip; ARM code runs translated
shot game
if alive "$PKG:game"; then echo "game process running"; else echo "game process NOT running"; fail=1; fi

adb logcat -d > "$OUT/logcat.txt"
grep -E 'FATAL EXCEPTION|SIGSEGV|SIGABRT|UnsatisfiedLinkError' "$OUT/logcat.txt" && fail=1
grep -iE 'openMSX' "$OUT/logcat.txt" | tail -40

exit $fail
