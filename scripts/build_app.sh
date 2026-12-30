#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
BUILD_DIR="$ROOT_DIR/build"
APP_DIR="$BUILD_DIR/Mechmac.app"
CONTENTS_DIR="$APP_DIR/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
RES_DIR="$CONTENTS_DIR/Resources"
DMG_PATH="$BUILD_DIR/Mechmac.dmg"

SIGN_IDENTITY="${MECHMAC_SIGN_IDENTITY:--}"
MODCACHE_DIR="${SWIFT_MODCACHE_DIR:-/tmp/modcache}"
mkdir -p "$MODCACHE_DIR"

echo "==> Building Mechmac (arm64 release)..."
cd "$ROOT_DIR"
CLANG_MODULE_CACHE_PATH="$MODCACHE_DIR" TMPDIR=/tmp swift build \
    --disable-sandbox \
    --scratch-path "$ROOT_DIR/.build" \
    -c release \
    --arch arm64 \
    -Xswiftc -module-cache-path -Xswiftc "$MODCACHE_DIR"

BIN_PATH="$(CLANG_MODULE_CACHE_PATH="$MODCACHE_DIR" TMPDIR=/tmp swift build --disable-sandbox --scratch-path "$ROOT_DIR/.build" -c release --arch arm64 --show-bin-path)/Mechmac"
RES_BUNDLE="$(dirname "$BIN_PATH")/Mechmac_Mechmac.bundle"

if [[ ! -f "$BIN_PATH" ]]; then
    echo "Error: Binary not found at $BIN_PATH" >&2
    exit 1
fi

echo "==> Assembling Mechmac.app..."
rm -rf "$APP_DIR" "$DMG_PATH"
mkdir -p "$MACOS_DIR" "$RES_DIR"

cp "$BIN_PATH" "$MACOS_DIR/Mechmac"
chmod +x "$MACOS_DIR/Mechmac"
cp "$ROOT_DIR/Packaging/Info.plist" "$CONTENTS_DIR/Info.plist"
printf "APPL????" > "$CONTENTS_DIR/PkgInfo"

if [[ -f "$ROOT_DIR/Packaging/AppIcon.icns" ]]; then
    cp "$ROOT_DIR/Packaging/AppIcon.icns" "$RES_DIR/AppIcon.icns"
fi

if [[ -d "$RES_BUNDLE/SoundPacks" ]]; then
    cp -R "$RES_BUNDLE/SoundPacks" "$RES_DIR/SoundPacks"
elif [[ -d "$RES_BUNDLE/Contents/Resources/SoundPacks" ]]; then
    cp -R "$RES_BUNDLE/Contents/Resources/SoundPacks" "$RES_DIR/SoundPacks"
elif [[ -d "$ROOT_DIR/Sources/Mechmac/Resources/SoundPacks" ]]; then
    cp -R "$ROOT_DIR/Sources/Mechmac/Resources/SoundPacks" "$RES_DIR/SoundPacks"
fi

echo "==> Code signing ($SIGN_IDENTITY)..."
codesign --force --deep --sign "$SIGN_IDENTITY" "$APP_DIR"

if [[ "${SKIP_DMG:-0}" != "1" ]]; then
    echo "==> Creating Mechmac.dmg..."
    STAGING="$BUILD_DIR/dmg_staging"
    trap 'rm -rf "$STAGING"' EXIT
    rm -rf "$STAGING"
    mkdir -p "$STAGING"
    cp -R "$APP_DIR" "$STAGING/"
    ln -s /Applications "$STAGING/Applications"
    hdiutil create -volname "Mechmac" -srcfolder "$STAGING" -ov -format UDZO "$DMG_PATH" >/dev/null
fi

echo "==> Done!"
echo "App: $APP_DIR"
echo "DMG: $DMG_PATH"
