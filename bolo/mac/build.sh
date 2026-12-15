#!/bin/bash
# Builds Bolo.app (native macOS) into bolo/mac/build/. Needs Xcode or the Command Line Tools.
set -euo pipefail
cd "$(dirname "$0")"
MAC="$(pwd)"; ROOT="$(cd .. && pwd)"
APP="$MAC/build/Bolo.app"
rm -rf "$MAC/build"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources/engine"

echo "→ Compiling…"
swiftc -O -swift-version 5 -target "$(uname -m)-apple-macos13.0" \
  -framework AppKit -framework SwiftUI -framework AVFoundation -framework ApplicationServices -framework Carbon \
  -o "$APP/Contents/MacOS/Bolo" "$MAC"/Sources/*.swift

cp "$MAC/Info.plist" "$APP/Contents/Info.plist"

echo "→ Icon…"
ICONSET="$MAC/build/AppIcon.iconset"; mkdir -p "$ICONSET"
for s in 16 32 128 256 512; do
  sips -z $s $s "$ROOT/assets/logo.png" --out "$ICONSET/icon_${s}x${s}.png" >/dev/null
  sips -z $((s*2)) $((s*2)) "$ROOT/assets/logo.png" --out "$ICONSET/icon_${s}x${s}@2x.png" >/dev/null
done
iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"
rm -rf "$ICONSET"

echo "→ Speech engine…"
rsync -a --exclude '__pycache__' --exclude '*.pyc' "$ROOT/bolo" "$APP/Contents/Resources/engine/"
cp "$ROOT/requirements.txt" "$APP/Contents/Resources/engine/"

# Sign with a stable private certificate so macOS keeps Bolo's permissions across updates.
bash "$MAC/sign.sh" "$APP" > "$MAC/build/signature.txt"
echo "✓ Built $APP ($(cat "$MAC/build/signature.txt" | cut -d: -f1) signature)"
