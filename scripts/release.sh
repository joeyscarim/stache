#!/bin/bash
# Builds Stache-<version>.dmg, signed with Developer ID and notarized by Apple,
# ready to attach to a GitHub release.
#
# One-time setup:
#   1. A "Developer ID Application" certificate in your keychain
#      (Xcode → Settings → Accounts → Manage Certificates → + → Developer ID Application).
#   2. A notarytool profile saved in your keychain:
#        xcrun notarytool store-credentials stache-notary \
#          --apple-id you@example.com --team-id YOURTEAMID --password <app-specific password>
#      (Create the app-specific password at account.apple.com → Sign-In and Security.)
#
# Set NOTARY_PROFILE to use a different profile name.
set -euo pipefail

cd "$(dirname "$0")/.."
NOTARY_PROFILE="${NOTARY_PROFILE:-stache-notary}"
OUT="build/release"

VERSION=$(xcodebuild -project Stache.xcodeproj -scheme Stache -configuration Release -packageAuthorizationProvider netrc -showBuildSettings 2>/dev/null \
  | awk -F' = ' '/ MARKETING_VERSION /{ print $2; exit }')
echo "→ Stache $VERSION"

rm -rf "$OUT"
mkdir -p "$OUT"

echo "→ Archiving"
xcodebuild archive -project Stache.xcodeproj -scheme Stache -configuration Release \
  -archivePath "$OUT/Stache.xcarchive" -packageAuthorizationProvider netrc -quiet

echo "→ Exporting with Developer ID"
xcodebuild -exportArchive -archivePath "$OUT/Stache.xcarchive" \
  -exportOptionsPlist scripts/ExportOptions.plist -exportPath "$OUT/export" -quiet
APP="$OUT/export/Stache.app"

echo "→ Notarizing the app"
ditto -c -k --keepParent "$APP" "$OUT/Stache.zip"
xcrun notarytool submit "$OUT/Stache.zip" --keychain-profile "$NOTARY_PROFILE" --wait
xcrun stapler staple "$APP"

echo "→ Making the DMG"
DMG="$OUT/Stache-$VERSION.dmg"
STAGING="$OUT/dmg"
mkdir -p "$STAGING"
cp -R "$APP" "$STAGING/"
ln -s /Applications "$STAGING/Applications"
hdiutil create -volname "Stache" -srcfolder "$STAGING" -ov -format UDZO "$DMG" -quiet

IDENTITY=$(security find-identity -v -p codesigning | awk -F'"' '/Developer ID Application/{ print $2; exit }')
codesign --sign "$IDENTITY" --timestamp "$DMG"
xcrun notarytool submit "$DMG" --keychain-profile "$NOTARY_PROFILE" --wait
xcrun stapler staple "$DMG"

echo
echo "Done: $DMG"
echo "Publish it with:"
echo "  gh release create v$VERSION \"$DMG\" --title \"Stache $VERSION\" --generate-notes"
