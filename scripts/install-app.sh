#!/bin/bash
set -euo pipefail

REPO="/Users/joewilson/CodingProjects/tuck-me"
APP="/Users/joewilson/Applications/Tuck Me.app"
SIGN_ID="CC1C3577BD558ADE1C230BCF578AD6739B48FD32"

cd "$REPO"
echo "→ Building TuckMe (release)..."
swift build -c release

BIN="$REPO/.build/release/TuckMe"
ICONSET="$REPO/.build/AppIcon.iconset"
ICNS="$REPO/.build/AppIcon.icns"

echo "→ Generating Liquid Glass AppIcon.icns..."
rm -rf "$ICONSET" "$ICNS"
swift "$REPO/scripts/make-icon.swift" "$ICONSET"
iconutil -c icns "$ICONSET" -o "$ICNS"

echo "→ Assembling $APP..."
pkill -x TuckMe 2>/dev/null || true
sleep 0.3
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/TuckMe"
chmod +x "$APP/Contents/MacOS/TuckMe"
cp "$ICNS" "$APP/Contents/Resources/AppIcon.icns"

cat > "$APP/Contents/Info.plist" << 'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleDisplayName</key>
    <string>Tuck Me</string>
    <key>CFBundleExecutable</key>
    <string>TuckMe</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>com.joewilson.tuckme</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>Tuck Me</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>1.0.0</string>
    <key>CFBundleVersion</key>
    <string>1</string>
    <key>LSMinimumSystemVersion</key>
    <string>26.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSAccessibilityUsageDescription</key>
    <string>Tuck Me uses Accessibility for 1-click auto-paste, selection wiggle actions, and scrolling capture.</string>
    <key>NSScreenCaptureUsageDescription</key>
    <string>Tuck Me uses Screen Recording for Region, Window, Scrolling Capture, and Screen-OCR text grab.</string>
</dict>
</plist>
EOF

echo "→ Signing $APP with Apple Development cert..."
codesign --force --deep --options runtime --sign "$SIGN_ID" "$APP"
codesign --verify --deep --strict --verbose=2 "$APP"
echo "✓ Built, bundled & signed: $APP"
