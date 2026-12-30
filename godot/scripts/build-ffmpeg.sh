#!/usr/bin/env bash
# The video encoder of the desktop app's recorder (extension/src/recorder_ffmpeg.cpp):
# x264 and the few parts of FFmpeg it takes to write H.264 + AAC into an MP4,
# as static libraries in godot/extension/ffmpeg/<target>/{include,lib}.
#   godot/scripts/build-ffmpeg.sh <linux|windows>
# Needs nasm; windows: MinGW-w64 (posix). Android has its own encoder
# (OmniRecorder.java) and needs none of this. Both are GPL here, as the app is.
set -euo pipefail
target=$1
ext=$(cd "$(dirname "$0")/../extension" && pwd)
out=$ext/ffmpeg/$target
recipe=$(sha256sum < "$0")
if [ "$(cat "$out/recipe" 2>/dev/null)" = "$recipe" ]; then
	echo "$out is there already"
	exit 0
fi

# the source packages of Ubuntu 24.04, checked by their sums
base=http://archive.ubuntu.com/ubuntu/pool/universe
get() {   # <url> <file> <sha512>
	if ! echo "$3  $2" | sha512sum -c --status 2>/dev/null; then
		curl -sfL --retry 5 --retry-delay 10 -o "$2" "$1"
		echo "$3  $2" | sha512sum -c --quiet
	fi
}
mkdir -p "$ext/ffmpeg/src"
cd "$ext/ffmpeg/src"
get "$base/x/x264/x264_0.164.3108%2bgit31e19f9.orig.tar.gz" x264.tar.gz \
	46228746e7b4250324bc0e201b3b644ceeb5af374a3b664cdb15b63f2e8e8625a0d6cdd55f52550c835e5c0bef7c0e474112bb8d0cb153696941cb8ff47035ac
get "$base/f/ffmpeg/ffmpeg_6.1.1.orig.tar.xz" ffmpeg.tar.xz \
	fca3f8635f29182e3ae0fe843a8a53614e4b47e22c11508df3ff7cdbafbb4b5ee0d82d9b3332871f7c1032033b1cad2f67557d7c5f7f7d85e2adadca122965d5

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
mkdir -p "$work/x264" "$work/ffmpeg"
tar xf x264.tar.gz -C "$work/x264" --strip-components=1
tar xf ffmpeg.tar.xz -C "$work/ffmpeg" --strip-components=1

x264_cross=()
ff_cross=()
case $target in
linux) ;;
windows)
	x264_cross=(--host=x86_64-w64-mingw32 --cross-prefix=x86_64-w64-mingw32-)
	ff_cross=(--enable-cross-compile --cross-prefix=x86_64-w64-mingw32- --arch=x86_64 --target-os=mingw32) ;;
*) echo "target: linux or windows" >&2; exit 2 ;;
esac

cd "$work/x264"
./configure --prefix="$out" --enable-static --enable-pic --disable-cli --disable-opencl \
	--disable-interlaced --bit-depth=8 --chroma-format=420 "${x264_cross[@]}" > /dev/null
make -j"$(nproc)" > make.log 2>&1 || { tail -30 make.log >&2; exit 1; }
make install > /dev/null

cd "$work/ffmpeg"
PKG_CONFIG_PATH="$out/lib/pkgconfig" PKG_CONFIG_LIBDIR="$out/lib/pkgconfig" ./configure --prefix="$out" \
	--enable-gpl --enable-static --disable-shared --enable-pic --pkg-config=pkg-config --pkg-config-flags=--static \
	--disable-everything --disable-autodetect --disable-programs --disable-doc --disable-network --disable-debug \
	--disable-avdevice --disable-avfilter --disable-postproc --disable-swscale --disable-swresample \
	--enable-libx264 --enable-encoder=libx264 --enable-encoder=aac --enable-muxer=mp4 --enable-protocol=file \
	"${ff_cross[@]}" > configure.log 2>&1 || { tail -30 configure.log ffbuild/config.log >&2; exit 1; }
make -j"$(nproc)" > make.log 2>&1 || { tail -30 make.log >&2; exit 1; }
make install > /dev/null
echo "$recipe" > "$out/recipe"
ls -l "$out/lib"/*.a
