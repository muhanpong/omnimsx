#!/usr/bin/env bash
# Builds openMSX for the desktop app from an openMSX checkout, with its
# libraries (SDL3, FreeType, Tcl, ...) linked in, and puts the program and
# its system data (machines, extensions, C-BIOS, scripts) in OUT:
#
#   scripts/build-openmsx-desktop.sh /path/to/openMSX linux     OUT
#   scripts/build-openmsx-desktop.sh /path/to/openMSX mingw-w64 OUT   (Windows, cross-built on Linux)
#
#   OUT/openmsx (or openmsx.exe)   -> Tauri sidecar   (scripts/stage-openmsx-desktop.sh)
#   OUT/share/                     -> Tauri resources openmsx-share
#
# Linux needs the X11/GL/ALSA headers, Windows needs mingw-w64 with POSIX
# threads; see .github/workflows/desktop.yml.
set -euo pipefail

OPENMSX=$(cd "${1:?usage: $0 /path/to/openMSX linux|mingw-w64 OUT}" && pwd)
OS=${2:?target os: linux or mingw-w64}
OUT=${3:?output folder}
CPU=${CPU:-x86_64}
case $OS in linux|mingw-w64) ;; *) echo "unknown target $OS" >&2; exit 1 ;; esac
mkdir -p "$OUT"; OUT=$(cd "$OUT" && pwd)

cd "$OPENMSX"
# zlib.net answers CI runners with an HTML page; zlib publishes the same
# tarball (checked by openMSX's checksum) as a GitHub release asset.
v=$(python3 -c "import sys; sys.path.insert(0, 'build'); import packages; print(packages.ZLib.version)")
f=derived/3rdparty/download/zlib-$v.tar.gz
mkdir -p "$(dirname "$f")"
[ -s "$f" ] || curl -fsSL -o "$f" "https://github.com/madler/zlib/releases/download/v$v/zlib-$v.tar.gz"

make -j"$(nproc)" OPENMSX_TARGET_CPU="$CPU" OPENMSX_TARGET_OS="$OS" OPENMSX_FLAVOUR=opt staticbindist

INSTALL=derived/$CPU-$OS-opt-3rd/bindist/install
rm -rf "$OUT/share"
if [ "$OS" = mingw-w64 ]; then
  cp "$INSTALL/openmsx.exe" "$OUT/"
else
  cp "$INSTALL/bin/openmsx" "$OUT/"
fi
cp -r "$INSTALL/share" "$OUT/share"
git rev-parse HEAD > "$OUT/openmsx-commit.txt" 2>/dev/null || true
echo "openMSX for $OS in $OUT:"; ls -l "$OUT"; du -sh "$OUT/share"
