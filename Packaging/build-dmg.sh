#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
DIST_DIR="$ROOT_DIR/dist"
APP_NAME="CleanMyMac"
APP_BUNDLE="$DIST_DIR/$APP_NAME.app"
DMG_PATH="$DIST_DIR/$APP_NAME.dmg"
STAGING_DIR="$DIST_DIR/dmg-staging"

echo "==> Building $APP_NAME (Release)..."
cd "$ROOT_DIR"
swift build -c release

BIN_DIR="$(swift build -c release --show-bin-path)"
EXECUTABLE="$BIN_DIR/CleanMyMacApp"
RESOURCE_BUNDLE="$BIN_DIR/CleanMyMac_CleanMyMacApp.bundle"

echo "==> Assembling $APP_BUNDLE..."
rm -rf "$APP_BUNDLE" "$DMG_PATH" "$STAGING_DIR"
mkdir -p "$APP_BUNDLE/Contents/MacOS" "$APP_BUNDLE/Contents/Resources"

cp "$EXECUTABLE" "$APP_BUNDLE/Contents/MacOS/CleanMyMacApp"
cp "$ROOT_DIR/Packaging/Info.plist" "$APP_BUNDLE/Contents/Info.plist"

if [ -d "$RESOURCE_BUNDLE" ]; then
    cp -R "$RESOURCE_BUNDLE" "$APP_BUNDLE/Contents/Resources/"
fi

# Ad-hoc sign (or use SIGN_IDENTITY env var for Developer ID signing)
SIGN_ID="${SIGN_IDENTITY:--}"
echo "==> Signing with identity: $SIGN_ID"
codesign --force --deep --sign "$SIGN_ID" \
    --entitlements "$ROOT_DIR/Packaging/CleanMyMac.entitlements" \
    "$APP_BUNDLE"

echo "==> Creating DMG installer at $DMG_PATH..."
mkdir -p "$STAGING_DIR"
cp -R "$APP_BUNDLE" "$STAGING_DIR/"
ln -s /Applications "$STAGING_DIR/Applications"

hdiutil create \
    -volname "$APP_NAME" \
    -srcfolder "$STAGING_DIR" \
    -ov \
    -format UDZO \
    "$DMG_PATH"

rm -rf "$STAGING_DIR"

echo ""
echo "Done!"
echo "  App bundle: $APP_BUNDLE"
echo "  DMG image:  $DMG_PATH"
