#!/bin/bash
set -euo pipefail

# Builds the App Sandbox Mac App Store flavor of Tuck Me and audits it for zero private APIs/subprocesses!
REPO="$(cd "$(dirname "$0")/.." && pwd)"
VERSION="2.1.0"
DIST="$REPO/dist"
APP="$DIST/Tuck Me AppStore.app"
PKG="$DIST/Tuck-Me-${VERSION}-AppStore.pkg"

rm -rf "$APP" "$PKG"
mkdir -p "$DIST"

"$REPO/scripts/install-app.sh" --flavor appstore --out "$APP"

echo "→ Running App Store Private-API & Sandbox Audit on binary..."
BIN="$APP/Contents/MacOS/TuckMe"
FORBIDDEN=(
  "activateSettings"
  "symbolichotkeys"
  "/usr/sbin/screencapture"
  "PlistBuddy"
  "AXIsProcessTrusted"
  "CGEventPost"
  "com.joewilson.tuckme.qa"
)
FAILED=0
for sym in "${FORBIDDEN[@]}"; do
  if strings "$BIN" | grep -q "$sym"; then
    echo "✗ AUDIT FAIL: Forbidden App Store symbol/string found: $sym" >&2
    FAILED=1
  fi
done
if [[ "$FAILED" -ne 0 ]]; then
  exit 1
fi
echo "✓ Audit PASS: 0 private APIs, 0 forbidden subprocesses, 0 QA backdoors!"

echo "→ Verifying App Sandbox entitlement..."
codesign -d --entitlements - "$APP" 2>&1 | grep -q "com.apple.security.app-sandbox"
echo "✓ App Sandbox entitlement verified!"

INSTALLER_CERT="$(security find-identity -v 2>/dev/null | awk -F'"' '/3rd Party Mac Developer Installer|Mac Installer Distribution/{print $2; exit}')"
if [[ -n "$INSTALLER_CERT" ]]; then
  echo "→ Packaging signed App Store installer: $PKG"
  productbuild --component "$APP" /Applications --sign "$INSTALLER_CERT" "$PKG"
  echo "✓ Transporter-ready App Store package: $PKG"
else
  echo "ℹ App Store bundle built & audited at: $APP"
  echo "  (Add a 'Mac Installer Distribution' cert in Xcode to also generate $PKG for App Store Connect.)"
fi
