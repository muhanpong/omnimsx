#!/usr/bin/env bash
# 녹화 with Android's own encoder, on a running emulator that lets adb be root
# (CI): runs OMNIMSX_TOUR=record in the installed app, fetches the videos and
# looks into them (check-recording.py).
set -uo pipefail
failed=0
app=io.github.muhanpong.omnimsx.godot
here=$(cd "$(dirname "$0")" && pwd)
adb root; sleep 3; adb wait-for-device
adb logcat -c
adb shell am start -n $app/com.godot.game.GodotApp --es omnimsx_tour record
for i in $(seq 60); do
	sleep 5
	adb logcat -d > logcat-record.txt
	if grep -qE "record done|SCRIPT ERROR|FATAL|F DEBUG" logcat-record.txt; then break; fi
done
adb exec-out screencap -p > screen-record.png || true
grep -E " record (ok|FAIL|done|dropped)|recorder|recording|in the way|OmniMSX|SCRIPT ERROR|FATAL|DEBUG|ANR in" logcat-record.txt | tail -150
adb pull /data/data/$app/files/home/videos videos
python3 "$here/check-recording.py" videos 0.03 || failed=1
# the app's own checks count too, and so does a tour that never got to its end
if grep -q " record FAIL" logcat-record.txt || ! grep -q " record done" logcat-record.txt; then failed=1; fi
exit $failed
