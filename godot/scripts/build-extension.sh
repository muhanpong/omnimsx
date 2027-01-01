#!/usr/bin/env bash
# Build the MsxCore GDExtension into godot/app/bin/.
#   godot/scripts/build-extension.sh <linux|windows|android|ios|ios-simulator> [template_debug|template_release]
# Needs scons and godot-cpp 4.5 in godot/extension/godot-cpp (cloned if
# missing) or $GODOT_CPP; linux and windows build FFmpeg first (nasm); android needs ANDROID_HOME with NDK 27.2.12479018.
set -euo pipefail
target=$1
kind=${2:-template_release}
here=$(cd "$(dirname "$0")" && pwd)
ext=$(cd "$(dirname "$0")/../extension" && pwd)
jobs=$(nproc 2>/dev/null || sysctl -n hw.ncpu)
cd "$ext"
if [ -z "${GODOT_CPP:-}" ] && [ ! -d godot-cpp ]; then
	git clone --depth 1 -b 4.5 https://github.com/godotengine/godot-cpp
fi
case $target in linux|windows) "$here/build-ffmpeg.sh" "$target" ;; esac
case $target in
linux) scons platform=linux target="$kind" -j"$jobs" ;;
windows) scons platform=windows use_mingw=yes target="$kind" -j"$jobs" ;;
android) scons platform=android arch=arm64 target="$kind" ndk_version=27.2.12479018 -j"$jobs" ;;
# on a Mac with Xcode; the core's iOS version (openMSX: build/platform-ios.mk)
ios) scons platform=ios arch=arm64 target="$kind" ios_min_version=16.3 -j"$jobs" ;;
ios-simulator) scons platform=ios arch=x86_64 ios_simulator=yes target="$kind" ios_min_version=16.3 -j"$jobs" ;;
*) echo "target: linux, windows, android, ios or ios-simulator" >&2; exit 2 ;;
esac
