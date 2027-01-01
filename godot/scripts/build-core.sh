#!/usr/bin/env bash
# Build the openMSX libretro core (fork branch master) and copy it
# into godot/app/bin/<target>/.
#   godot/scripts/build-core.sh <linux|windows|android|ios|ios-simulator> <openMSX fork checkout>
# windows is cross-compiled with MinGW-w64 on Linux (posix threads).
# android needs ANDROID_NDK_ROOT (r27c tested). ios (devices, arm64) and
# ios-simulator (x86_64, as Godot's own Simulator library) need a Mac with
# Xcode; both go to bin/ios/, so one at a time. Third-party tarballs are
# downloaded by openMSX's build (derived/3rdparty/download).
set -euo pipefail
target=$1
src=$(cd "$2" && pwd)
app=$(cd "$(dirname "$0")/../app" && pwd)
export LIBRETRO=true
jobs=$(nproc 2>/dev/null || sysctl -n hw.ncpu)
out="$app/bin/$target"
case $target in
linux)
	cpu=x86_64; os=linux ;;
windows)
	# x86_64-w64-mingw32-gcc/g++ must be the posix-thread variants
	cpu=x86_64; os=mingw-w64; STRIP=x86_64-w64-mingw32-strip ;;
android)
	cpu=aarch64; os=android
	tc="$ANDROID_NDK_ROOT/toolchains/llvm/prebuilt/linux-x86_64"
	export PATH="$tc/bin:$PATH" CC=aarch64-linux-android24-clang CXX=aarch64-linux-android24-clang++ \
		AR="$tc/bin/llvm-ar" RANLIB="$tc/bin/llvm-ranlib" STRIP="$tc/bin/llvm-strip" ;;
ios)
	cpu=aarch64; os=ios; out="$app/bin/ios" ;;
ios-simulator)
	cpu=x86_64; os=ios; out="$app/bin/ios" ;;
*)
	echo "target: linux, windows, android, ios or ios-simulator" >&2; exit 2 ;;
esac
cd "$src"
# zlib.net answers its fossils URL with a web page now: take the same
# tarball from zlib's GitHub release (openMSX's build checks the checksum).
zv=$(sed -n "/^class ZLib/,/^class /s/^[[:space:]]*version = '\(.*\)'/\1/p" build/packages.py)
dl=derived/3rdparty/download
if [ ! -s "$dl/zlib-$zv.tar.gz" ] || [ "$(wc -c < "$dl/zlib-$zv.tar.gz")" -lt 100000 ]; then
	mkdir -p "$dl"
	curl -sfL -o "$dl/zlib-$zv.tar.gz" "https://github.com/madler/zlib/releases/download/v$zv/zlib-$zv.tar.gz"
fi
make 3rdparty OPENMSX_TARGET_CPU=$cpu OPENMSX_TARGET_OS=$os OPENMSX_FLAVOUR=opt PYTHON=python3 -j"$jobs"
make OPENMSX_TARGET_CPU=$cpu OPENMSX_TARGET_OS=$os OPENMSX_FLAVOUR=opt OPENMSX_STRIP=false \
	3RDPARTY_FLAG=true PYTHON=python3 -j"$jobs"
mkdir -p "$out"
if [ "$target" = android ]; then
	"$STRIP" -o "$out/libopenmsx_libretro.so" derived/$cpu-$os-opt-3rd/lib/openmsx_libretro.so
elif [ "$target" = windows ]; then
	"$STRIP" -o "$out/openmsx_libretro.dll" derived/$cpu-$os-opt-3rd/lib/openmsx_libretro.dll
elif [ "$os" = ios ]; then
	strip -x -o "$out/openmsx_libretro.dylib" derived/$cpu-$os-opt-3rd/lib/openmsx_libretro.dylib
else
	strip -o "$out/openmsx_libretro.so" derived/$cpu-$os-opt-3rd/lib/openmsx_libretro.so
fi
ls -l "$out"
