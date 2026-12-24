#!/bin/bash
set -euo pipefail

# Universal build, bundle & code-sign script for Tuck Me (Direct or App Store flavor)
# Usage:
#   ./scripts/install-app.sh [--flavor direct|appstore] [--out /path/to/Tuck\ Me.app] [--qa]

REPO="$(cd "$(dirname "$0")/.." && pwd)"
FLAVOR="direct"
OUT_APP="${TUCKME_OUT_APP:-$HOME/Applications/Tuck Me.app}"
QA_FLAG=""
VERSION="2.1.1"
BUILD_NUM="23"

while [[ $# -gt 0 ]]; do
  case "$1" in
    --flavor) FLAVOR="$2"; shift 2 ;;
    --out) OUT_APP="$2"; shift 2 ;;
    --qa) QA_FLAG="-Xswiftc -DTUCKME_QA"; shift ;;
    *) echo "Unknown arg: $1" >&2; exit 1 ;;
  esac
done

SWIFT_FLAGS=()
ENTITLEMENTS="$REPO/Packaging/TuckMe-Direct.entitlements"
if [[ "$FLAVOR" == "appstore" ]]; then
  SWIFT_FLAGS+=("-Xswiftc" "-DMAC_APP_STORE")
  ENTITLEMENTS="$REPO/Packaging/TuckMe-AppStore.entitlements"
fi
if [[ -n "$QA_FLAG" ]]; then
  SWIFT_FLAGS+=("-Xswiftc" "-DTUCKME_QA")
fi

# Resolve code-signing identity (env override -> Developer ID Application -> Apple Distribution/Development -> ad-hoc '-')
SIGN_ID="${TUCKME_SIGN_ID:-}"
if [[ -z "$SIGN_ID" ]]; then
  if [[ "$FLAVOR" == "appstore" ]]; then
    SIGN_ID="$(security find-identity -v -p codesigning 2>/dev/null | awk -F'"' '/Apple Distribution/{print $2; exit}')"
  else
    SIGN_ID="$(security find-identity -v -p codesigning 2>/dev/null | awk -F'"' '/Developer ID Application/{print $2; exit}')"
  fi
  if [[ -z "$SIGN_ID" ]]; then
    SIGN_ID="$(security find-identity -v -p codesigning 2>/dev/null | awk -F'"' '/Apple Development/{print $2; exit}')"
  fi
  if [[ -z "$SIGN_ID" ]]; then
    SIGN_ID="-"
  fi
fi

cd "$REPO"
if [[ "${TUCKME_UNIVERSAL:-0}" == "1" ]]; then
  echo "→ Building TuckMe ($FLAVOR, universal arm64 + x86_64 release)..."
  swift build -c release --arch arm64 --arch x86_64 ${SWIFT_FLAGS[@]+"${SWIFT_FLAGS[@]}"}
  BIN_DIR="$(swift build -c release --arch arm64 --arch x86_64 ${SWIFT_FLAGS[@]+"${SWIFT_FLAGS[@]}"} --show-bin-path)"
else
  echo "→ Building TuckMe ($FLAVOR, release)..."
  swift build -c release ${SWIFT_FLAGS[@]+"${SWIFT_FLAGS[@]}"}
  BIN_DIR="$(swift build -c release ${SWIFT_FLAGS[@]+"${SWIFT_FLAGS[@]}"} --show-bin-path)"
fi
BIN="$BIN_DIR/TuckMe"
ICONSET="$REPO/.build/AppIcon.iconset"
ICNS="$REPO/.build/AppIcon.icns"

echo "→ Generating Liquid Glass AppIcon.icns..."
rm -rf "$ICONSET" "$ICNS"
swift "$REPO/scripts/make-icon.swift" "$ICONSET"
iconutil -c icns "$ICONSET" -o "$ICNS"

echo "→ Assembling $OUT_APP..."
if [[ "$OUT_APP" == "$HOME/Applications/Tuck Me.app" ]]; then
  pkill -x TuckMe 2>/dev/null || true
  sleep 0.3
fi
mkdir -p "$OUT_APP/Contents/MacOS" "$OUT_APP/Contents/Resources"
cp "$BIN" "$OUT_APP/Contents/MacOS/TuckMe"
chmod +x "$OUT_APP/Contents/MacOS/TuckMe"
cp "$ICNS" "$OUT_APP/Contents/Resources/AppIcon.icns"

ACCESSIBILITY_PLIST=""
if [[ "$FLAVOR" != "appstore" ]]; then
  ACCESSIBILITY_PLIST="    <key>NSAccessibilityUsageDescription</key>
    <string>Tuck Me uses Accessibility for 1-click auto-paste, selection wiggle actions, and optional auto-scrolling capture.</string>"
fi

cat > "$OUT_APP/Contents/Info.plist" << EOF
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
    <string>${VERSION}</string>
    <key>CFBundleVersion</key>
    <string>${BUILD_NUM}</string>
    <key>LSApplicationCategoryType</key>
    <string>public.app-category.productivity</string>
    <key>LSMinimumSystemVersion</key>
    <string>26.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSHumanReadableCopyright</key>
    <string>Copyright © 2026 Joe Wilson. MIT License.</string>
    <key>ITSAppUsesNonExemptEncryption</key>
    <false/>
${ACCESSIBILITY_PLIST}
    <key>NSScreenCaptureUsageDescription</key>
    <string>Tuck Me uses Screen Recording for Region, Window, Live Scrolling Capture, and local Apple Vision Screen-OCR.</string>
</dict>
</plist>
EOF

echo "→ Signing $OUT_APP ($FLAVOR) with: $SIGN_ID"
TIMESTAMP_FLAG=()
if [[ "$SIGN_ID" != "-" ]]; then
  TIMESTAMP_FLAG+=("--timestamp")
fi
codesign --force --deep --options runtime ${TIMESTAMP_FLAG[@]+"${TIMESTAMP_FLAG[@]}"} --entitlements "$ENTITLEMENTS" --sign "$SIGN_ID" "$OUT_APP"
codesign --verify --deep --strict --verbose=2 "$OUT_APP"
echo "✓ Ready ($FLAVOR): $OUT_APP"
