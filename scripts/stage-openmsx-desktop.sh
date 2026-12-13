#!/usr/bin/env bash
# Puts an openMSX desktop build (scripts/build-openmsx-desktop.sh) where
# `tauri build` takes it from (tauri.linux.conf.json / tauri.windows.conf.json):
#
#   src-tauri/binaries/omnimsx-openmsx-<target triple>[.exe]   sidecar, installed next to the app
#   src-tauri/openmsx-desktop/share/                   resources openmsx-share
#
#   scripts/stage-openmsx-desktop.sh OUT [target triple, default: rustc's host]
set -euo pipefail
SRC=$(cd "${1:?usage: $0 openmsx-build-folder [triple]}" && pwd)
TRIPLE=${2:-$(rustc -vV | sed -n 's/^host: //p')}
APP=$(cd "$(dirname "$0")/.." && pwd)/src-tauri
mkdir -p "$APP/binaries"
rm -rf "$APP/openmsx-desktop"; mkdir -p "$APP/openmsx-desktop"
if [ -f "$SRC/openmsx.exe" ]; then
  cp "$SRC/openmsx.exe" "$APP/binaries/omnimsx-openmsx-$TRIPLE.exe"
else
  cp "$SRC/openmsx" "$APP/binaries/omnimsx-openmsx-$TRIPLE"
  chmod +x "$APP/binaries/omnimsx-openmsx-$TRIPLE"
fi
cp -r "$SRC/share" "$APP/openmsx-desktop/share"
echo "Staged openMSX for $TRIPLE:"; ls -l "$APP/binaries"
