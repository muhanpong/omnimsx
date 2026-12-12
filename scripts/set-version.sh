#!/usr/bin/env bash
# Sets the app version in its one source (src-tauri/tauri.conf.json "version",
# which Tauri turns into the APK versionName and versionCode =
# major*1000000 + minor*1000 + patch) and in Cargo.toml to match.
#
#   scripts/set-version.sh 0.19.4
set -euo pipefail
V=${1:?usage: $0 X.Y.Z}
[[ $V =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo "version must be X.Y.Z" >&2; exit 1; }
cd "$(dirname "$0")/../src-tauri"
sed -i -E '0,/"version": *"[^"]*"/s//"version": "'"$V"'"/' tauri.conf.json
sed -i -E '0,/^version = "[^"]*"/s//version = "'"$V"'"/' Cargo.toml
grep -m1 '"version"' tauri.conf.json; grep -m1 '^version' Cargo.toml
