#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")" && pwd)"
BUILD_DIR="$ROOT_DIR/build"
APP_NAME="ColorModeLock"
APP_BUNDLE="$BUILD_DIR/${APP_NAME}.app"
CONTENTS_DIR="$APP_BUNDLE/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
RESOURCES_DIR="$CONTENTS_DIR/Resources"
MIN_MACOS="13.0"
ARCH="$(uname -m)"

rm -rf "$BUILD_DIR"
mkdir -p "$MACOS_DIR" "$RESOURCES_DIR"

echo "==> Compiling Objective-C QuartzCore bridge (${ARCH}, macOS ${MIN_MACOS}+)..."
clang -fobjc-arc -O2 -Wall -Wextra \
    -target "${ARCH}-apple-macos${MIN_MACOS}" \
    -c "$ROOT_DIR/Sources/DisplayColorBridge.m" \
    -o "$BUILD_DIR/DisplayColorBridge.o"

echo "==> Compiling Swift application (${ARCH}, macOS ${MIN_MACOS}+)..."
swiftc -O \
    -target "${ARCH}-apple-macos${MIN_MACOS}" \
    -import-objc-header "$ROOT_DIR/Sources/DisplayColorBridge.h" \
    "$ROOT_DIR/Sources/Models.swift" \
    "$ROOT_DIR/Sources/ColorModeLockManager.swift" \
    "$ROOT_DIR/Sources/LaunchAtLoginManager.swift" \
    "$ROOT_DIR/Sources/StatusBarController.swift" \
    "$ROOT_DIR/Sources/main.swift" \
    "$BUILD_DIR/DisplayColorBridge.o" \
    -framework Cocoa \
    -framework QuartzCore \
    -framework CoreGraphics \
    -o "$MACOS_DIR/$APP_NAME"

cp "$ROOT_DIR/Resources/Info.plist" "$CONTENTS_DIR/Info.plist"

echo "==> Ad-hoc code signing..."
codesign --force --deep --sign - "$APP_BUNDLE"

echo "==> Built: $APP_BUNDLE"

for arg in "$@"; do
    case "$arg" in
        --install)
            DEST="/Applications/${APP_NAME}.app"
            echo "==> Installing to $DEST..."
            pkill -x "$APP_NAME" 2>/dev/null || true
            rm -rf "$DEST"
            cp -R "$APP_BUNDLE" "$DEST"
            echo "==> Installed: $DEST"
            ;;
        --zip)
            ZIP_PATH="$BUILD_DIR/${APP_NAME}-${ARCH}-macos${MIN_MACOS}+.zip"
            echo "==> Packaging $ZIP_PATH..."
            ditto -c -k --sequesterRsrc --keepParent "$APP_BUNDLE" "$ZIP_PATH"
            echo "==> Packaged: $ZIP_PATH"
            ;;
    esac
done
