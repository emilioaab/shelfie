#!/bin/bash
# Builds Shelfie.app and installs it to /Applications, then launches it.
set -euo pipefail
cd "$(dirname "$0")"

echo "==> Building (release)…"
swift build -c release

APP="build/Shelfie.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$(swift build -c release --show-bin-path)/Shelfie" "$APP/Contents/MacOS/Shelfie"
cp Info.plist "$APP/Contents/Info.plist"
codesign --force --deep --sign - "$APP" >/dev/null 2>&1 || true

echo "==> Installing to /Applications…"
pkill -x Shelfie 2>/dev/null || true
rm -rf /Applications/Shelfie.app
cp -R "$APP" /Applications/
open /Applications/Shelfie.app
echo "==> Done. Look for the tray icon in your menu bar."
