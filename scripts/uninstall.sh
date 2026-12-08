#!/usr/bin/env bash
set -euo pipefail

INSTALL_DIR="${INSTALL_DIR:-/Applications}"
APP_DEST="$INSTALL_DIR/VimiumNative.app"
CLI_LINK="${CLI_BIN_DIR:-$HOME/.local/bin}/vimium-native"

if [ -x "$APP_DEST/Contents/MacOS/VimiumNative" ]; then
  "$APP_DEST/Contents/MacOS/VimiumNative" service uninstall || true
  "$APP_DEST/Contents/MacOS/VimiumNative" kill >/dev/null 2>&1 || true
else
  LABEL="com.kbeaulieu.vimium-native"
  PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"
  /bin/launchctl bootout "gui/$(id -u)/$LABEL" 2>/dev/null || true
  rm -f "$PLIST"
fi

rm -rf "$APP_DEST"

if [ -L "$CLI_LINK" ] && [ "$(readlink "$CLI_LINK")" = "$APP_DEST/Contents/MacOS/VimiumNative" ]; then
  rm -f "$CLI_LINK"
fi

echo "Uninstalled VimiumNative.app and LaunchAgent"
