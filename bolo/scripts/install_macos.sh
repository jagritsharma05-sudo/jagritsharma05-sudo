#!/usr/bin/env bash
# Installs Bolo as a normal Mac app (~/Applications/Bolo.app) and puts it in your Dock.
# Run from the bolo folder:   bash scripts/install_macos.sh
set -euo pipefail
cd "$(dirname "$0")/.."
SRC="$(pwd)"
HOME_DIR="$HOME/.bolo"
VENV="$HOME_DIR/venv"
APP="$HOME/Applications/Bolo.app"

# 1) a Python that has tkinter (needed for the floating button)
PY=""
for c in python3.12 python3.13 python3.11 python3 /Library/Frameworks/Python.framework/Versions/Current/bin/python3; do
  if command -v "$c" >/dev/null 2>&1 && "$c" -c "import tkinter" >/dev/null 2>&1; then PY="$(command -v "$c")"; break; fi
done
if [ -z "$PY" ]; then
  if command -v brew >/dev/null 2>&1; then
    echo "→ Installing Python + Tk with Homebrew…"; brew install python@3.12 python-tk@3.12
    PY="$(brew --prefix)/bin/python3.12"
  else
    echo "✗ Need Python 3.10+ with Tk. Install it from https://www.python.org/downloads/ and run this again."; exit 1
  fi
fi
echo "→ Using $PY"

# 2) private virtual environment with the dependencies
mkdir -p "$HOME_DIR"
"$PY" -m venv "$VENV"
"$VENV/bin/pip" install -q --upgrade pip
"$VENV/bin/pip" install -q -r "$SRC/requirements.txt"

# 3) the .app bundle
rm -rf "$APP"; mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
ICONSET="$(mktemp -d)/Bolo.iconset"; mkdir -p "$ICONSET"
for s in 16 32 128 256 512; do
  sips -z $s $s "$SRC/assets/logo.png" --out "$ICONSET/icon_${s}x${s}.png" >/dev/null
  sips -z $((s*2)) $((s*2)) "$SRC/assets/logo.png" --out "$ICONSET/icon_${s}x${s}@2x.png" >/dev/null
done
iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/Bolo.icns"

cat > "$APP/Contents/MacOS/Bolo" <<LAUNCH
#!/bin/bash
cd "$SRC"
exec "$VENV/bin/python" -m bolo >> "$HOME_DIR/bolo.log" 2>&1
LAUNCH
chmod +x "$APP/Contents/MacOS/Bolo"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleName</key><string>Bolo</string>
  <key>CFBundleDisplayName</key><string>Bolo</string>
  <key>CFBundleIdentifier</key><string>com.bolo.dictation</string>
  <key>CFBundleVersion</key><string>0.1.0</string>
  <key>CFBundleExecutable</key><string>Bolo</string>
  <key>CFBundleIconFile</key><string>Bolo</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>LSMinimumSystemVersion</key><string>11.0</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSMicrophoneUsageDescription</key><string>Bolo listens only while you hold the hotkey or click the button, to turn your voice into text on this Mac.</string>
  <key>NSAppleEventsUsageDescription</key><string>Bolo checks which app/tab is in front so it only types into chat and writing apps.</string>
</dict></plist>
PLIST

# 4) Dock icon
if ! defaults read com.apple.dock persistent-apps 2>/dev/null | grep -q "Bolo.app"; then
  defaults write com.apple.dock persistent-apps -array-add \
    "<dict><key>tile-data</key><dict><key>file-data</key><dict><key>_CFURLString</key><string>file://$APP/</string><key>_CFURLStringType</key><integer>15</integer></dict></dict></dict>"
  killall Dock || true
fi

# 5) download the speech model once now, so the first dictation is instant
echo "→ Downloading the speech model (one time)…"
(cd "$SRC" && "$VENV/bin/python" -c "from bolo.config import Config; from bolo.transcriber import Transcriber; Transcriber().load(Config().data)")

cat <<DONE

✅ Bolo is installed and in your Dock.

First launch — macOS will ask for 3 permissions (one time):
  • Microphone           → Allow
  • Accessibility        → System Settings › Privacy & Security › Accessibility › turn on Bolo
                           (lets Bolo paste text and see your hotkey)
  • Input Monitoring     → same place, turn on Bolo (lets Bolo notice the hotkey)
  If Bolo isn't listed, click "+" and add  $APP
  and also  $(readlink -f "$VENV/bin/python" 2>/dev/null || echo "$VENV/bin/python")

Use it:  hold Right ⌥ Option and talk · tap it (or click the floating button) for hands-free.
Settings: $HOME_DIR/config.yaml   (right-click the floating button › Open settings)
DONE
open "$APP"
