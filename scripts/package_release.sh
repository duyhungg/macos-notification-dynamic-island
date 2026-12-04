#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
VERSION="${1:-1.0.0}"
BUILD_DIR="$ROOT_DIR/build"
APP_BUNDLE="$BUILD_DIR/DynamicNoti.app"
ZIP_PATH="$BUILD_DIR/DynamicNoti-${VERSION}-macOS.zip"
DMG_PATH="$BUILD_DIR/DynamicNoti-${VERSION}-macOS.dmg"
STAGE_DIR="$BUILD_DIR/dmg-staging"

if [[ ! -d "$APP_BUNDLE" ]]; then
    "$ROOT_DIR/scripts/bundle_app.sh" release
fi

echo "==> Creating macOS distribution ZIP (preserves permissions & signature)..."
rm -f "$ZIP_PATH"
ditto -c -k --sequesterRsrc --keepParent "$APP_BUNDLE" "$ZIP_PATH"

echo "==> Creating macOS installer DMG..."
rm -rf "$STAGE_DIR" "$DMG_PATH"
mkdir -p "$STAGE_DIR"
cp -R "$APP_BUNDLE" "$STAGE_DIR/DynamicNoti.app"
ln -s /Applications "$STAGE_DIR/Applications"

if hdiutil create -volname "DynamicNoti" -srcfolder "$STAGE_DIR" -ov -format UDZO "$DMG_PATH" >/dev/null 2>&1; then
    echo "✅ DMG ready: $DMG_PATH"
else
    echo "⚠️  DMG creation skipped in current environment; ZIP package is ready: $ZIP_PATH"
fi

rm -rf "$STAGE_DIR"
echo "✅ ZIP ready: $ZIP_PATH"
ls -lh "$BUILD_DIR"/DynamicNoti-"${VERSION}"-macOS.* 2>/dev/null || true
