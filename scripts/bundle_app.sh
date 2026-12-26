#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CONFIG="${1:-release}"
APP_NAME="Notch Space"
BUILD_DIR="$ROOT_DIR/build"
APP_BUNDLE="$BUILD_DIR/${APP_NAME}.app"
CONTENTS_DIR="$APP_BUNDLE/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
RESOURCES_DIR="$CONTENTS_DIR/Resources"

CACHE_ROOT="${TMPDIR:-/tmp}/dynamicnoti-build-cache"
mkdir -p "$CACHE_ROOT/clang" "$CACHE_ROOT/swiftpm" "$CACHE_ROOT/tmp"

export CLANG_MODULE_CACHE_PATH="$CACHE_ROOT/clang"
export TMPDIR="$CACHE_ROOT/tmp"

echo "==> Building ${APP_NAME} (${CONFIG})..."
cd "$ROOT_DIR"
swift build -c "$CONFIG" --disable-sandbox --cache-path "$CACHE_ROOT/swiftpm" --scratch-path "$ROOT_DIR/.build"

BIN_DIR="$(swift build -c "$CONFIG" --disable-sandbox --cache-path "$CACHE_ROOT/swiftpm" --scratch-path "$ROOT_DIR/.build" --show-bin-path)"
BIN_PATH="$BIN_DIR/DynamicNotiApp"
HELPER_BIN_PATH="$BIN_DIR/DynamicNotiFanHelper"
if [[ ! -f "$BIN_PATH" ]]; then
    echo "Error: Binary not found at $BIN_PATH" >&2
    exit 1
fi

echo "==> Assembling ${APP_BUNDLE}..."
rm -rf "$APP_BUNDLE"
mkdir -p "$MACOS_DIR" "$RESOURCES_DIR" "$CONTENTS_DIR/Helpers"

cp "$BIN_PATH" "$MACOS_DIR/DynamicNotiApp"
chmod +x "$MACOS_DIR/DynamicNotiApp"
if [[ -f "$HELPER_BIN_PATH" ]]; then
    cp "$HELPER_BIN_PATH" "$CONTENTS_DIR/Helpers/DynamicNotiFanHelper"
    chmod +x "$CONTENTS_DIR/Helpers/DynamicNotiFanHelper"
fi
cp "$ROOT_DIR/Resources/Info.plist" "$CONTENTS_DIR/Info.plist"
cp "$ROOT_DIR/Resources/claude-notify.sh" "$RESOURCES_DIR/claude-notify.sh"
chmod +x "$RESOURCES_DIR/claude-notify.sh"

if [[ -f "$ROOT_DIR/scripts/generate_icon.swift" ]]; then
    echo "==> Generating AppIcon.icns..."
    swift "$ROOT_DIR/scripts/generate_icon.swift" "$RESOURCES_DIR/AppIcon.icns"
fi

# Sign with the certificate from setup_signing.sh when there is one, so macOS keeps permissions between builds
KEYCHAIN="$HOME/Library/Keychains/notchspace-signing.keychain-db"
if [[ -f "$KEYCHAIN" ]]; then
    echo "==> Code signing ${APP_BUNDLE} with the local certificate..."
    PASSWORD="$(security find-generic-password -s com.duyhung.notchspace.signing -w)"
    security unlock-keychain -p "$PASSWORD" "$KEYCHAIN"
    IDENTITY="$(security find-certificate -c "Notch Space Local Signing" -Z "$KEYCHAIN" | awk '/SHA-1/ {print $NF}')"
    codesign --force --deep --sign "$IDENTITY" --keychain "$KEYCHAIN" "$APP_BUNDLE"
    security lock-keychain "$KEYCHAIN"
else
    echo "==> Ad-hoc code signing ${APP_BUNDLE} (run scripts/setup_signing.sh to keep permissions between builds)..."
    codesign --force --deep --sign - "$APP_BUNDLE"
fi

echo "==> Verifying signature..."
codesign --verify --verbose=2 "$APP_BUNDLE"

echo "✅ Built successfully: $APP_BUNDLE"
