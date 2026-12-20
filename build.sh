#!/bin/zsh
# Builds MemoryWidget.app (menu bar app, no Dock icon) next to this script.
set -euo pipefail
cd "$(dirname "$0")"

# Universal binary: Apple silicon and Intel MacBooks.
swift build -c release --arch arm64 --arch x86_64
BIN="$(swift build -c release --arch arm64 --arch x86_64 --show-bin-path)/MemoryWidget"

APP="MemoryWidget.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"
cp "$BIN" "$APP/Contents/MacOS/MemoryWidget"

cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key><string>Memory Widget</string>
    <key>CFBundleDisplayName</key><string>Memory Widget</string>
    <key>CFBundleIdentifier</key><string>dev.local.MemoryWidget</string>
    <key>CFBundleExecutable</key><string>MemoryWidget</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>1.0.0</string>
    <key>CFBundleVersion</key><string>1</string>
    <key>LSMinimumSystemVersion</key><string>14.0</string>
    <key>LSUIElement</key><true/>
    <key>NSHighResolutionCapable</key><true/>
</dict>
</plist>
PLIST

# Ad-hoc signature so Launch at Login and Gatekeeper treat it as a stable bundle.
codesign --force --sign - "$APP"
echo "Built $(pwd)/$APP"
