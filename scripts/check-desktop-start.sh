#!/usr/bin/env bash
# Starts a desktop openMSX build the way the app does (desktop.rs,
# game_menu.rs: -control stdio, then the lines of omnimsx-start.tcl) and
# checks that the game window opens: openMSX can only take a screenshot of a
# window it has. Needs xvfb.
#
#   scripts/check-desktop-start.sh OUT     (OUT from build-openmsx-desktop.sh)
set -euo pipefail
OUT=$(cd "${1:?usage: $0 openmsx-build-folder}" && pwd)
START=$(cd "$(dirname "$0")/.." && pwd)/src-tauri/src/omnimsx-start.tcl
d=$(mktemp -d); trap 'rm -rf "$d"' EXIT
mkdir -p "$d/home" "$d/userdata"
send() { printf '<command>%s</command>\n' "$(sed 's/&/\&amp;/g; s/</\&lt;/g; s/>/\&gt;/g' <<< "$1")"; }
{
  while IFS= read -r l; do
    case $l in ''|'#'*) ;; *) send "$l" ;; esac
  done < "$START"
  sleep 8
  send "screenshot {$d/shot.png}"
  send 'set power'
  send exit
  sleep 2
} | OPENMSX_HOME="$d/home" OPENMSX_USER_DATA="$d/userdata" OPENMSX_SYSTEM_DATA="$OUT/share" \
    OPENMSX_BORDERLESS=1 OPENMSX_HIDE_MENU_BAR=1 SDL_AUDIODRIVER=dummy \
    timeout 60 xvfb-run -a "$OUT/openmsx" -machine C-BIOS_MSX2+ -control stdio > "$d/out.txt" 2> "$d/err.txt" || true
if [ -s "$d/shot.png" ]; then
  echo "::notice title=openMSX -control::the game window opens"
else
  echo "::error title=openMSX -control::no game window"
  cat "$d/out.txt"; tail -20 "$d/err.txt"
  exit 1
fi
