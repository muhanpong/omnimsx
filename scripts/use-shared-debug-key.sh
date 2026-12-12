#!/usr/bin/env bash
# Installs the shared OmniMSX debug signing key as ~/.android/debug.keystore,
# so every debug APK (any builder, CI) is signed with the same key and
# installs over the previous one. Android refuses an update signed with a
# different key ("앱이 설치되지 않았습니다").
#
#   scripts/use-shared-debug-key.sh [path-to-keystore]
#
# Default source: $OMNIMSX_DEBUG_KEYSTORE, else the project copy in
# /mnt/project-files/prototype/signing/omnimsx-debug.keystore. In CI, put the
# file base64-encoded in the secret OMNIMSX_DEBUG_KEYSTORE_B64 and decode it
# to a file first. Standard debug passwords: android / androiddebugkey.
# The key is not kept in this (public) repository.
set -euo pipefail
SRC=${1:-${OMNIMSX_DEBUG_KEYSTORE:-/mnt/project-files/prototype/signing/omnimsx-debug.keystore}}
[ -f "$SRC" ] || { echo "no keystore at $SRC" >&2; exit 1; }
mkdir -p "$HOME/.android"
cp "$SRC" "$HOME/.android/debug.keystore"
keytool -list -v -keystore "$HOME/.android/debug.keystore" -storepass android 2>/dev/null | grep -m1 'SHA256:' || true
echo "Debug APKs now sign with $SRC."
