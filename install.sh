#!/bin/zsh
# Install without Homebrew: builds the app, copies it to ~/Applications and adds the
# "Set Folder Icon…" Finder Quick Action. No admin rights needed. Run again to update.
set -euo pipefail
cd "${0:A:h}"
BUILD="$(mktemp -d)"
trap 'rm -rf "$BUILD"' EXIT
./build.sh "$BUILD"
./folder-icon-picker setup --copy "$BUILD/Folder Icon Picker.app"
