#!/bin/zsh
# Makes dist/Velieko.dmg: open it and drag Velieko to Applications.
#
# Optional, with an Apple Developer account, so the app opens without a warning:
#   SIGN_IDENTITY="Developer ID Application: …" NOTARY_PROFILE="…" ./Scripts/make-dmg.sh
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
"$ROOT/Scripts/build-app.sh"

STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT
ditto "$ROOT/Velieko.app" "$STAGE/Velieko.app"
xattr -cr "$STAGE/Velieko.app"
codesign --verify --deep --strict "$STAGE/Velieko.app"
ln -s /Applications "$STAGE/Applications"

# The name has no version number, so one download link always gives the newest.
DMG="$ROOT/dist/Velieko.dmg"
mkdir -p "$ROOT/dist"
rm -f "$DMG"
hdiutil create -volname "Velieko" -srcfolder "$STAGE" -fs HFS+ -format UDZO -quiet "$DMG"

if [ -n "${SIGN_IDENTITY:-}" ]; then
  codesign --timestamp --sign "$SIGN_IDENTITY" "$DMG"
  if [ -n "${NOTARY_PROFILE:-}" ]; then
    xcrun notarytool submit "$DMG" --keychain-profile "$NOTARY_PROFILE" --wait
    xcrun stapler staple "$DMG"
  fi
fi
(cd "$ROOT/dist" && shasum -a 256 Velieko.dmg > Velieko.dmg.sha256)
echo "Created $DMG"
