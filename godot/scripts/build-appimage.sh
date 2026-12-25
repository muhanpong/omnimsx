#!/usr/bin/env bash
# Pack the exported Linux app (godot/build/linux) into one file that runs by
# itself: godot/build/OmniMSX-<version>-x86_64.AppImage
#   godot/scripts/build-appimage.sh
# Needs mksquashfs (squashfs-tools). The AppImage runtime (static, no
# libfuse2 needed) is downloaded once and its checksum checked.
set -euo pipefail
godot=$(cd "$(dirname "$0")/.." && pwd)
app=$godot/build/linux
version=$(sed -n 's/^config\/version="\(.*\)"/\1/p' "$godot/app/project.godot")
runtime=$godot/build/appimage-runtime-x86_64
runtime_url=https://github.com/AppImage/type2-runtime/releases/download/20251108/runtime-x86_64
runtime_sha=2fca8b443c92510f1483a883f60061ad09b46b978b2631c807cd873a47ec260d
for f in omnimsx.x86_64 openmsx_libretro.so; do
	test -s "$app/$f" || { echo "missing $app/$f: export the Linux preset first" >&2; exit 1; }
done
if ! echo "$runtime_sha  $runtime" | sha256sum -c --status 2>/dev/null; then
	curl -sfL -o "$runtime" "$runtime_url"
	echo "$runtime_sha  $runtime" | sha256sum -c
fi

dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT
mkdir -p "$dir/AppDir/usr/bin"
cp "$app"/* "$dir/AppDir/usr/bin/"
chmod 755 "$dir/AppDir/usr/bin/omnimsx.x86_64"
cp "$godot/app/icon.png" "$dir/AppDir/omnimsx.png"
ln -s omnimsx.png "$dir/AppDir/.DirIcon"
cat > "$dir/AppDir/omnimsx.desktop" <<DESKTOP
[Desktop Entry]
Type=Application
Name=OmniMSX
Comment=MSX emulator (openMSX)
Exec=omnimsx.x86_64
Icon=omnimsx
Categories=Game;Emulator;
Terminal=false
StartupWMClass=OmniMSX
X-AppImage-Version=$version
DESKTOP
cat > "$dir/AppDir/AppRun" <<'APPRUN'
#!/bin/sh
here=$(dirname "$(readlink -f "$0")")
exec "$here/usr/bin/omnimsx.x86_64" "$@"
APPRUN
chmod 755 "$dir/AppDir/AppRun"

out=$godot/build/OmniMSX-$version-x86_64.AppImage
mksquashfs "$dir/AppDir" "$dir/fs" -root-owned -noappend -comp zstd -Xcompression-level 19 -b 1M -quiet -no-progress
cat "$runtime" "$dir/fs" > "$out"
chmod 755 "$out"
ls -l "$out"
