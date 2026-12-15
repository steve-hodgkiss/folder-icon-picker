#!/bin/zsh
# Builds "Folder Icon Picker.app" into the given folder (default: ./build).
# Used by install.sh and by the Homebrew formula.
set -euo pipefail
cd "${0:A:h}"

OUT="${1:-build}"
VERSION="$(<VERSION)"
APP="$OUT/Folder Icon Picker.app"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

echo "Building Folder Icon Picker $VERSION…"
swiftc -O -swift-version 5 -o "$APP/Contents/MacOS/FolderIconPicker" main.swift

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>Folder Icon Picker</string>
  <key>CFBundleDisplayName</key><string>Folder Icon Picker</string>
  <key>CFBundleIdentifier</key><string>local.folder-icon-picker</string>
  <key>CFBundleExecutable</key><string>FolderIconPicker</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleVersion</key><string>$VERSION</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>LSMinimumSystemVersion</key><string>13.0</string>
  <key>NSHighResolutionCapable</key><true/>
</dict>
</plist>
PLIST

# Use the system folder icon as the app icon.
ICON=/System/Library/CoreServices/CoreTypes.bundle/Contents/Resources/GenericFolderIcon.icns
if [[ -f $ICON ]]; then
  cp "$ICON" "$APP/Contents/Resources/AppIcon.icns"
  /usr/libexec/PlistBuddy -c "Add :CFBundleIconFile string AppIcon" "$APP/Contents/Info.plist"
fi

# Ad-hoc signature with the hardened runtime (blocks code injection).
# Strip extended attributes first: iCloud Drive and Finder add some that codesign rejects.
xattr -cr "$APP"
codesign --force --options runtime --sign - "$APP"
echo "Built $APP"
