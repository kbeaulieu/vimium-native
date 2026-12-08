#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
INSTALL_DIR="${INSTALL_DIR:-/Applications}"
APP_DEST="$INSTALL_DIR/VimiumNative.app"
CLI_BIN_DIR="${CLI_BIN_DIR:-$HOME/.local/bin}"
CLI_LINK="$CLI_BIN_DIR/vimium-native"
BUNDLE_ID="com.kbeaulieu.vimium-native"
CODESIGN_IDENTITY="${CODESIGN_IDENTITY:--}"

get_cdhash() {
  codesign -dvvv "$1" 2>&1 | awk -F= '/^CDHash=/{print $2; exit}'
}

OLD_CDHASH=""
if [ -d "$APP_DEST" ]; then
  OLD_CDHASH="$(get_cdhash "$APP_DEST" || true)"
fi

"$ROOT_DIR/scripts/build-app.sh" "$ROOT_DIR/.build/dist"

if [ -x "$APP_DEST/Contents/MacOS/VimiumNative" ]; then
  "$APP_DEST/Contents/MacOS/VimiumNative" service uninstall >/dev/null 2>&1 || true
  "$APP_DEST/Contents/MacOS/VimiumNative" kill >/dev/null 2>&1 || true
fi

mkdir -p "$INSTALL_DIR"
rm -rf "$APP_DEST"
ditto "$ROOT_DIR/.build/dist/VimiumNative.app" "$APP_DEST"
codesign --force --deep --sign "$CODESIGN_IDENTITY" "$APP_DEST"

NEW_CDHASH="$(get_cdhash "$APP_DEST" || true)"
if [ "$CODESIGN_IDENTITY" = "-" ] && [ "$OLD_CDHASH" != "$NEW_CDHASH" ]; then
  # Ad-hoc signing binds TCC permissions to CDHash; reset stale entries so macOS prompts cleanly
  tccutil reset Accessibility "$BUNDLE_ID" >/dev/null 2>&1 || true
  tccutil reset ListenEvent "$BUNDLE_ID" >/dev/null 2>&1 || true
  echo "Reset stale TCC permissions for $BUNDLE_ID (new CDHash: ${NEW_CDHASH:-unknown})"
fi

mkdir -p "$CLI_BIN_DIR"
ln -sf "$APP_DEST/Contents/MacOS/VimiumNative" "$CLI_LINK"

"$APP_DEST/Contents/MacOS/VimiumNative" service install

echo "Installed $APP_DEST"
echo "Linked CLI at $CLI_LINK"
"$APP_DEST/Contents/MacOS/VimiumNative" service status
