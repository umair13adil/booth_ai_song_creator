#!/bin/sh
# Builds Booth Studio for release on a Mac.
#
#   ./scripts/build-appstore.sh appstore     Mac App Store: sandboxed, signed .pkg ready for Transporter
#   ./scripts/build-appstore.sh developer-id Direct download: hardened runtime, notarized and stapled .zip
#
# Settings (environment variables):
#   BUNDLE_ID        bundle identifier registered in your Apple Developer account (default app.booth.Booth)
#   VERSION          marketing version shown in the App Store (default 1.0.0)
#   BUILD            build number, must go up with every upload (default: date and time, e.g. 202612291430)
#   TEAM_ID          your 10-character Apple team ID (appstore)
#   PROFILE          path to the "Mac App Store Connect" provisioning profile for BUNDLE_ID (appstore)
#   APP_CERT         default "3rd Party Mac Developer Application" (appstore) or "Developer ID Application" (developer-id)
#   INSTALLER_CERT   default "3rd Party Mac Developer Installer" (appstore)
#   NOTARY_PROFILE   keychain profile made once with `xcrun notarytool store-credentials` (developer-id)
#
# Nothing is uploaded. Upload build/BoothStudio.pkg with Apple's Transporter app.
set -e
cd "$(dirname "$0")/.."

MODE=${1:-appstore}
BUNDLE_ID=${BUNDLE_ID:-app.booth.Booth}
VERSION=${VERSION:-1.0.0}
BUILD=${BUILD:-$(date +%Y%m%d%H%M)}
PKG=packaging/macos
OUT=build
APP="$OUT/Booth Studio.app"

case "$MODE" in
  appstore)
    : "${TEAM_ID:?Set TEAM_ID to your Apple team ID}"
    : "${PROFILE:?Set PROFILE to the Mac App Store provisioning profile for $BUNDLE_ID}"
    APP_CERT=${APP_CERT:-3rd Party Mac Developer Application}
    INSTALLER_CERT=${INSTALLER_CERT:-3rd Party Mac Developer Installer}
    SWIFT_FLAGS="-Xswiftc -DAPPSTORE"
    ;;
  developer-id)
    : "${NOTARY_PROFILE:?Set NOTARY_PROFILE (make one with: xcrun notarytool store-credentials)}"
    APP_CERT=${APP_CERT:-Developer ID Application}
    SWIFT_FLAGS=""
    ;;
  *) echo "Usage: $0 appstore|developer-id" >&2; exit 2 ;;
esac

echo "Building Booth Studio $VERSION ($BUILD), $MODE, for Apple silicon and Intel"
ARCHS="--arch arm64 --arch x86_64"
# shellcheck disable=SC2086
swift build -c release $ARCHS $SWIFT_FLAGS
# shellcheck disable=SC2086
BIN=$(swift build -c release $ARCHS $SWIFT_FLAGS --show-bin-path)

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN/Booth" "$APP/Contents/MacOS/Booth"
cp Sources/Booth/Resources/booth_drums.lua "$APP/Contents/Resources/"
cp "$PKG/PrivacyInfo.xcprivacy" "$APP/Contents/Resources/"

ICONSET="$OUT/Booth.iconset"
rm -rf "$ICONSET"; mkdir -p "$ICONSET"
for s in 16 32 128 256 512; do
  cp "docs/brand/icon_$s.png" "$ICONSET/icon_${s}x${s}.png"
  d=$((s * 2)); cp "docs/brand/icon_$d.png" "$ICONSET/icon_${s}x${s}@2x.png"
done
iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/Booth.icns"
rm -rf "$ICONSET"

sed -e "s/__BUNDLE_ID__/$BUNDLE_ID/" -e "s/__VERSION__/$VERSION/" -e "s/__BUILD__/$BUILD/" \
  "$PKG/Info.plist" > "$APP/Contents/Info.plist"
plutil -lint "$APP/Contents/Info.plist" >/dev/null

if [ "$MODE" = appstore ]; then
  cp "$PROFILE" "$APP/Contents/embedded.provisionprofile"
  ENT="$OUT/Booth-AppStore.entitlements"
  cp "$PKG/Booth-AppStore.entitlements" "$ENT"
  /usr/libexec/PlistBuddy -c "Add :com.apple.application-identifier string $TEAM_ID.$BUNDLE_ID" "$ENT"
  /usr/libexec/PlistBuddy -c "Add :com.apple.developer.team-identifier string $TEAM_ID" "$ENT"
  codesign --force --sign "$APP_CERT" --entitlements "$ENT" "$APP"
  codesign --verify --strict --verbose=2 "$APP"
  productbuild --component "$APP" /Applications --sign "$INSTALLER_CERT" "$OUT/BoothStudio.pkg"
  pkgutil --check-signature "$OUT/BoothStudio.pkg" >/dev/null
  echo "Built $OUT/BoothStudio.pkg. Open Transporter, sign in, and drag it in to upload."
else
  codesign --force --options runtime --timestamp --sign "$APP_CERT" \
    --entitlements "$PKG/Booth-DeveloperID.entitlements" "$APP"
  codesign --verify --strict --verbose=2 "$APP"
  ZIP="$OUT/BoothStudio-$VERSION.zip"
  rm -f "$ZIP"
  ditto -c -k --keepParent "$APP" "$ZIP"
  xcrun notarytool submit "$ZIP" --keychain-profile "$NOTARY_PROFILE" --wait
  xcrun stapler staple "$APP"
  rm -f "$ZIP"; ditto -c -k --keepParent "$APP" "$ZIP"
  spctl --assess --type execute --verbose "$APP"
  echo "Built $ZIP, notarized and stapled."
fi
