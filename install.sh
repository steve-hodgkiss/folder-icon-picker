#!/bin/zsh
# Builds "Folder Icon Picker.app" into ~/Applications and installs the
# "Set Folder Icon…" Finder Quick Action into ~/Library/Services.
# No admin rights needed. Run again after editing main.swift to rebuild.
set -euo pipefail
cd "${0:A:h}"

APP="$HOME/Applications/Folder Icon Picker.app"
BUILD="$(mktemp -d)"
trap 'rm -rf "$BUILD"' EXIT

echo "Building…"
swiftc -O -swift-version 5 -o "$BUILD/FolderIconPicker" main.swift

mkdir -p "$BUILD/app/Contents/MacOS" "$BUILD/app/Contents/Resources"
mv "$BUILD/FolderIconPicker" "$BUILD/app/Contents/MacOS/"
cat > "$BUILD/app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>Folder Icon Picker</string>
  <key>CFBundleDisplayName</key><string>Folder Icon Picker</string>
  <key>CFBundleIdentifier</key><string>local.folder-icon-picker</string>
  <key>CFBundleExecutable</key><string>FolderIconPicker</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleVersion</key><string>1.0</string>
  <key>CFBundleShortVersionString</key><string>1.0</string>
  <key>CFBundleIconName</key><string>AppIcon</string>
  <key>LSMinimumSystemVersion</key><string>13.0</string>
  <key>NSHighResolutionCapable</key><true/>
</dict>
</plist>
PLIST

# Use the system folder icon as the app icon.
ICON=/System/Library/CoreServices/CoreTypes.bundle/Contents/Resources/GenericFolderIcon.icns
[[ -f $ICON ]] && cp "$ICON" "$BUILD/app/Contents/Resources/AppIcon.icns" \
  && /usr/libexec/PlistBuddy -c "Add :CFBundleIconFile string AppIcon" "$BUILD/app/Contents/Info.plist"

codesign --force --options runtime --sign - "$BUILD/app" >/dev/null 2>&1

mkdir -p "$HOME/Applications"
rm -rf "$APP"
mv "$BUILD/app" "$APP"
echo "Installed $APP"

mkdir -p "$HOME/Library/Services"
rm -rf "$HOME/Library/Services/Set Folder Icon.workflow"
cp -R "Set Folder Icon.workflow" "$HOME/Library/Services/"
# Show it in Finder's right-click Quick Actions menu and preview pane.
defaults write pbs NSServicesStatus -dict-add '"(null) - Set Folder Icon… - runWorkflowAsService"' \
  '<dict><key>presentation_modes</key><dict><key>ContextMenu</key><true/><key>FinderPreview</key><true/><key>ServicesMenu</key><true/><key>TouchBar</key><true/></dict></dict>'
/System/Library/CoreServices/pbs -update 2>/dev/null || true
echo "Installed Quick Action: right-click a folder → Quick Actions → Set Folder Icon…"
