#!/usr/bin/env bash
# Build the MsxCore GDExtension into godot/app/bin/.
#   godot/scripts/build-extension.sh <linux|windows|android> [template_debug|template_release]
# Needs scons and godot-cpp 4.5 in godot/extension/godot-cpp (cloned if
# missing) or $GODOT_CPP; linux and windows build FFmpeg first (nasm); android needs ANDROID_HOME with NDK 27.2.12479018.
set -euo pipefail
target=$1
kind=${2:-template_release}
here=$(cd "$(dirname "$0")" && pwd)
ext=$(cd "$(dirname "$0")/../extension" && pwd)
cd "$ext"
if [ -z "${GODOT_CPP:-}" ] && [ ! -d godot-cpp ]; then
	git clone --depth 1 -b 4.5 https://github.com/godotengine/godot-cpp
fi
case $target in linux|windows) "$here/build-ffmpeg.sh" "$target" ;; esac
case $target in
linux) scons platform=linux target="$kind" -j"$(nproc)" ;;
windows) scons platform=windows use_mingw=yes target="$kind" -j"$(nproc)" ;;
android) scons platform=android arch=arm64 target="$kind" ndk_version=27.2.12479018 -j"$(nproc)" ;;
*) echo "target: linux, windows or android" >&2; exit 2 ;;
esac
