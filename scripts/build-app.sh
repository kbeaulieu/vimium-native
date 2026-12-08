#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
OUT_DIR="${1:-"$ROOT_DIR/.build/dist"}"
APP_BUNDLE="$OUT_DIR/VimiumNative.app"

cd "$ROOT_DIR"
swift build -c release --product VimiumNative
BIN_DIR="$(swift build -c release --show-bin-path)"
BIN_PATH="$BIN_DIR/VimiumNative"

if [ ! -x "$BIN_PATH" ]; then
  echo "Built binary not found at $BIN_PATH" >&2
  exit 1
fi

rm -rf "$APP_BUNDLE"
mkdir -p "$APP_BUNDLE/Contents/MacOS" "$APP_BUNDLE/Contents/Resources"
cp "$ROOT_DIR/Packaging/Info.plist" "$APP_BUNDLE/Contents/Info.plist"
cp "$BIN_PATH" "$APP_BUNDLE/Contents/MacOS/VimiumNative"
chmod +x "$APP_BUNDLE/Contents/MacOS/VimiumNative"

# Sign the bundle so Info.plist and bundle identifier are bound into the signature.
# Pass CODESIGN_IDENTITY="<your cert>" to preserve macOS TCC permissions across rebuilds.
CODESIGN_IDENTITY="${CODESIGN_IDENTITY:--}"
codesign --force --deep --sign "$CODESIGN_IDENTITY" "$APP_BUNDLE"

echo "Built $APP_BUNDLE"
