#!/usr/bin/env bash
# Builds libopenmsx.so (arm64, OpenGL ES 3.0) and share.zip from an openMSX
# checkout and copies them into the Tauri Android project.
#
#   scripts/build-openmsx-android.sh /path/to/openMSX-checkout
#
# The checkout must contain the mobile changes (branch topic/mobile-gles of
# muhanpong/openMSX-maxiwamoto). Needs ANDROID_HOME and NDK_HOME (NDK r27+).
set -euo pipefail

OPENMSX=${1:?usage: $0 /path/to/openMSX-checkout}
APP=$(cd "$(dirname "$0")/.." && pwd)
: "${NDK_HOME:?set NDK_HOME to the Android NDK}"
API=26
export PATH="$NDK_HOME/toolchains/llvm/prebuilt/linux-x86_64/bin:$PATH"

# Only CXX: openMSX derives the C compiler from it. CC on the make command
# line would reach the host-built pkgconf too (make passes command-line
# variables down), which then fails to build with the Android compiler.
MAKEARGS=(
  OPENMSX_TARGET_CPU=aarch64 OPENMSX_TARGET_OS=android OPENMSX_FLAVOUR=opt
  CXX=aarch64-linux-android$API-clang++
  "CMAKE_TARGET_FLAGS=-DCMAKE_TOOLCHAIN_FILE=$NDK_HOME/build/cmake/android.toolchain.cmake -DANDROID_ABI=arm64-v8a -DANDROID_PLATFORM=$API -DCMAKE_FIND_ROOT_PATH_MODE_PACKAGE=BOTH -DCMAKE_FIND_ROOT_PATH_MODE_LIBRARY=BOTH -DCMAKE_FIND_ROOT_PATH_MODE_INCLUDE=BOTH"
)

cd "$OPENMSX"
make 3rdparty "${MAKEARGS[@]}" -j"$(nproc)"
make "${MAKEARGS[@]}" 3RDPARTY_FLAG=true -j"$(nproc)"

LIBS="$APP/src-tauri/gen/android/openmsx-libs/arm64-v8a"
ASSETS="$APP/src-tauri/gen/android/app/src/main/assets"
mkdir -p "$LIBS" "$ASSETS"
cp derived/aarch64-android-opt-3rd/lib/openmsx.so "$LIBS/libopenmsx.so"
cp "$NDK_HOME/toolchains/llvm/prebuilt/linux-x86_64/sysroot/usr/lib/aarch64-linux-android/libc++_shared.so" "$LIBS/"

# share/ (machines incl. C-BIOS, scripts, shaders) as openMSX installs it.
STAGE=$(mktemp -d)
make install "${MAKEARGS[@]}" 3RDPARTY_FLAG=true INSTALL_BASE="$STAGE" SYMLINK_FOR_BINARY=false >/dev/null
(cd "$STAGE" && rm -f "$ASSETS/share.zip" && zip -qr "$ASSETS/share.zip" share)
rm -rf "$STAGE"
echo "Updated $LIBS and $ASSETS/share.zip."
echo "If share/ changed, bump SHARE_VERSION in OpenMSXActivity.java."
