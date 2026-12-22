#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
icons="$work/Cliplet.iconset"
mkdir "$icons"
for n in 16 32 128 256 512; do
    sips -z "$n" "$n" Art/Cliplet.png --out "$icons/icon_${n}x${n}.png" >/dev/null
    sips -z "$((2*n))" "$((2*n))" Art/Cliplet.png --out "$icons/icon_${n}x${n}@2x.png" >/dev/null
done
app='Cliplet.app/Contents'
mkdir -p "$app/MacOS" "$app/Resources"
iconutil -c icns "$icons" -o "$app/Resources/Cliplet.icns"
cat > "$app/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleIconFile</key><string>Cliplet.icns</string>
<key>CFBundleName</key><string>Cliplet</string>
<key>CFBundleIdentifier</key><string>com.baketnk.cliplet</string>
<key>CFBundleExecutable</key><string>Cliplet</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleVersion</key><string>1</string>
<key>CFBundleShortVersionString</key><string>0.1.0</string>
<key>LSMinimumSystemVersion</key><string>15.0</string>
<key>NSAudioCaptureUsageDescription</key><string>Include system sound in clips when System audio is selected.</string>
<key>NSScreenCaptureUsageDescription</key><string>Record the region inside the Cliplet frame when you press Record.</string>
</dict></plist>
PLIST
swiftc -O -target arm64-apple-macos15.0 -swift-version 5 main.swift -o "$app/MacOS/Cliplet"
codesign --force --timestamp=none --sign "${CODE_SIGN_IDENTITY:--}" Cliplet.app
codesign --verify --strict Cliplet.app
