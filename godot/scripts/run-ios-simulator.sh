#!/usr/bin/env bash
# Runs OmniMSX.app (built for the iOS Simulator) through the screenshot tour
# (godot/app/scripts/tour.gd: C-BIOS, keys, menu, saved state) and once more
# as a person would start it.
#   godot/scripts/run-ios-simulator.sh <OmniMSX.app> <folder for the results> [device name]
set -euo pipefail
app=$1
mkdir -p "$2"
out=$(cd "$2" && pwd)
name=${3:-iPhone 16}
id=io.github.muhanpong.omnimsx.godot
udid=$(xcrun simctl list devices available | sed -n "s/^ *$name (\([0-9A-F-]*\)).*/\1/p" | tail -1)
[ -n "$udid" ] || { xcrun simctl list devices available; exit 1; }
echo "device: $name $udid"
xcrun simctl boot "$udid" || true
xcrun simctl bootstatus "$udid" -b
xcrun simctl install "$udid" "$app"
data=$(xcrun simctl get_app_container "$udid" "$id" data)

keep() {
	cp -R "$data/Documents/logs" "$out/" 2>/dev/null || true
	cp ~/Library/Logs/DiagnosticReports/OmniMSX* "$out/" 2>/dev/null || true
}
trap keep EXIT

# the tour; it ends the app itself
mkdir -p "$data/tmp/tour"
SIMCTL_CHILD_OMNIMSX_SHOT="$data/tmp/tour" SIMCTL_CHILD_OMNIMSX_TYPE="ios ok" \
	xcrun simctl launch --console-pty "$udid" "$id" > "$out/run.log" 2>&1 &
pid=$!
for i in $(seq 1 120); do
	kill -0 $pid 2>/dev/null || break
	[ $((i % 10)) = 1 ] && xcrun simctl io "$udid" screenshot "$out/screen-$i.png" > /dev/null 2>&1 || true
	sleep 5
done
if kill -0 $pid 2>/dev/null; then echo "the tour did not end in time"; fi
xcrun simctl terminate "$udid" "$id" 2>/dev/null || true
cp -R "$data/tmp/tour/." "$out/" 2>/dev/null || true
cat "$out/run.log" | cut -c1-400 | tail -150

# as it starts for a person: the library
xcrun simctl launch "$udid" "$id"
sleep 20
xcrun simctl io "$udid" screenshot "$out/start.png"
ls -l "$out"

grep -q "cmd machine_info config_name -> ok=true" "$out/run.log"
grep -q "load ok: true, state on disk: true" "$out/run.log"
test -s "$out/06-game.png"
