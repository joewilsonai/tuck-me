#!/bin/bash
set -euo pipefail

# Builds a signed, notarizable website / GitHub Releases drag-to-Applications DMG for Tuck Me (Direct flavor)
REPO="$(cd "$(dirname "$0")/.." && pwd)"
VERSION="2.1.1"
DIST="$REPO/dist"
STAGE="$DIST/dmg-stage"
APP="$STAGE/Tuck Me.app"
DMG="$DIST/Tuck-Me-${VERSION}-macOS.dmg"

SIGN_ID="${TUCKME_SIGN_ID:-$(security find-identity -v -p codesigning 2>/dev/null | awk -F'"' '/Developer ID Application/{print $2; exit}')}"

rm -rf "$STAGE" "$DMG"
mkdir -p "$STAGE"

TUCKME_UNIVERSAL="${TUCKME_UNIVERSAL:-1}" TUCKME_SIGN_ID="$SIGN_ID" "$REPO/scripts/install-app.sh" --flavor direct --out "$APP"
ln -s /Applications "$STAGE/Applications"

echo "→ Creating compressed DMG: $DMG"
hdiutil create -volname "Tuck Me" -srcfolder "$STAGE" -ov -format UDZO "$DMG"
rm -rf "$STAGE"

if [[ -n "$SIGN_ID" && "$SIGN_ID" != "-" ]]; then
  echo "→ Signing DMG with: $SIGN_ID"
  codesign --force --timestamp --sign "$SIGN_ID" "$DMG"
  codesign --verify --verbose=2 "$DMG"
fi

echo "✓ Built website DMG: $DMG ($(ls -lh "$DMG" | awk '{print $5}'))"
