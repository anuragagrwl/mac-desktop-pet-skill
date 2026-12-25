#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"

APP="$HOME/Applications/DesktopPuppy.app"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

echo "Building DesktopPuppy..."
xcrun swiftc -O -swift-version 5 -target "$(uname -m)-apple-macosx13.0" \
    Brain.swift DownloadsWatcher.swift DownloadsFan.swift SpriteRig.swift main.swift -o "$TMP/DesktopPuppy"

pkill -x DesktopPuppy 2>/dev/null || true
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources/poses"
mv "$TMP/DesktopPuppy" "$APP/Contents/MacOS/DesktopPuppy"
cp -f Resources/poses/*.png "$APP/Contents/Resources/poses/"

cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleName</key><string>DesktopPuppy</string>
<key>CFBundleIdentifier</key><string>local.desktop.puppy</string>
<key>CFBundleExecutable</key><string>DesktopPuppy</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>1.0</string>
<key>CFBundleVersion</key><string>1</string>
<key>LSMinimumSystemVersion</key><string>13.0</string>
<key>LSUIElement</key><true/>
<key>NSHighResolutionCapable</key><true/>
<key>NSDownloadsFolderUsageDescription</key><string>DesktopPuppy watches your Downloads folder to show your recent downloads in a fan and bring new files to you. It is read-only and never modifies or uploads your files.</string>
</dict></plist>
PLIST

codesign --force --sign - "$APP" >/dev/null
sleep 0.3
open "$APP"
echo "Done. Your Shih Tzu puppy is at the bottom of your screen, and his menu is 🐶 in the menu bar."
