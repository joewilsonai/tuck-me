#!/bin/bash
set -euo pipefail

# Builds a website / GitHub Releases drag-to-Applications DMG for Tuck Me (Direct flavor)
REPO="$(cd "$(dirname "$0")/.." && pwd)"
VERSION="2.1.0"
DIST="$REPO/dist"
STAGE="$DIST/dmg-stage"
APP="$STAGE/Tuck Me.app"
DMG="$DIST/Tuck-Me-${VERSION}-macOS.dmg"

rm -rf "$STAGE" "$DMG"
mkdir -p "$STAGE"

"$REPO/scripts/install-app.sh" --flavor direct --out "$APP"
ln -s /Applications "$STAGE/Applications"

echo "→ Creating compressed DMG: $DMG"
hdiutil create -volname "Tuck Me" -srcfolder "$STAGE" -ov -format UDZO "$DMG"
rm -rf "$STAGE"

echo "✓ Built website DMG: $DMG ($(du -h "$DMG" | awk '{print $1}'))"
echo "  To notarize with a Developer ID Application cert:"
echo "    TUCKME_SIGN_ID='Developer ID Application: ...' ./scripts/build-dmg.sh"
echo "    xcrun notarytool submit '$DMG' --keychain-profile 'AC_PASSWORD' --wait && xcrun stapler staple '$DMG'"
