#!/usr/bin/env bash
# Android export with the Gradle build (needed for the OmniMSX Android
# plugin): builds the plugin AAR into app/addons/omnimsx_android/bin and
# installs Godot's Android build template into app/android/build (what the
# editor's "Install Android Build Template" does), with Maven Central by its
# repo1 name (mavenCentral() answers 429 to bursts).
#   godot/scripts/prepare-android-build.sh [export templates folder]
# Needs ANDROID_HOME, Java 17 and gradle on PATH.
set -euo pipefail
here=$(cd "$(dirname "$0")/.." && pwd)
templates=${1:-$HOME/.local/share/godot/export_templates/4.5.stable}

cd "$here/android/plugin"
echo "sdk.dir=$ANDROID_HOME" > local.properties
for i in 1 2 3 4 5; do
	if gradle --no-daemon -q --max-workers=1 copyAar; then break; fi
	[ "$i" = 5 ] && exit 1
	sleep $((i * 15))
done
ls -l "$here/app/addons/omnimsx_android/bin"

build="$here/app/android/build"
rm -rf "$build"
mkdir -p "$build"
unzip -q "$templates/android_source.zip" -d "$build"
touch "$build/.gdignore"
cp "$templates/version.txt" "$here/app/android/.build_version"
sed -i "s#mavenCentral()#maven { url 'https://repo1.maven.org/maven2/' }#" "$build/build.gradle" "$build/settings.gradle"
