#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP_NAME="快捷虾"
EXECUTABLE_NAME="keyharbor"
APP_DIR="$ROOT_DIR/dist/$APP_NAME.app"
CONTENTS_DIR="$APP_DIR/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
RESOURCES_DIR="$CONTENTS_DIR/Resources"
SIGNING_IDENTITY="${KEYHARBOR_SIGNING_IDENTITY:--}"

# Version comes from the latest `vX.Y.Z` tag (override with KEYHARBOR_VERSION);
# the build number is the commit count, so every commit gets a larger one.
DEFAULT_VERSION="0.1.0"
GIT_TAG="$(git -C "$ROOT_DIR" describe --tags --abbrev=0 2>/dev/null || true)"
VERSION="${KEYHARBOR_VERSION:-${GIT_TAG#v}}"
VERSION="${VERSION:-$DEFAULT_VERSION}"
BUILD_NUMBER="${KEYHARBOR_BUILD:-$(git -C "$ROOT_DIR" rev-list --count HEAD 2>/dev/null || echo 1)}"

cd "$ROOT_DIR"
swift build -c release

rm -rf "$APP_DIR"
mkdir -p "$MACOS_DIR" "$RESOURCES_DIR"
cp "$ROOT_DIR/.build/release/$EXECUTABLE_NAME" "$MACOS_DIR/$EXECUTABLE_NAME"

if [[ -f "$ROOT_DIR/Assets/AppIcon.icns" ]]; then
    cp "$ROOT_DIR/Assets/AppIcon.icns" "$RESOURCES_DIR/AppIcon.icns"
fi

sed -e "s/__VERSION__/$VERSION/" -e "s/__BUILD__/$BUILD_NUMBER/" \
    "$ROOT_DIR/Packaging/Info.plist" > "$CONTENTS_DIR/Info.plist"
plutil -lint "$CONTENTS_DIR/Info.plist" >/dev/null

if command -v codesign >/dev/null 2>&1; then
    codesign --force --deep --sign "$SIGNING_IDENTITY" "$APP_DIR" >/dev/null
fi

echo "$APP_DIR"
