#!/bin/sh
# Copies the shared design tokens into the in-game menu assets.
cd "$(dirname "$0")/.." && cp dist/tokens.css src-tauri/gen/android/app/src/main/assets/ingame/tokens.css
