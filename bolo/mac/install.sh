#!/bin/bash
# Installs (or updates) Bolo for Mac:
#   ~/Applications/Bolo.app   the app (in your Dock)
#   ~/.bolo/                  settings (config.yaml), speech engine (venv), speech model (models/), log
# Run:  bash ~/bolo-src/bolo/mac/install.sh
set -euo pipefail
cd "$(dirname "$0")"
MAC="$(pwd)"; ROOT="$(cd .. && pwd)"
HOME_DIR="$HOME/.bolo"; VENV="$HOME_DIR/venv"; DEST="$HOME/Applications/Bolo.app"

mkdir -p "$HOME_DIR"; chmod 700 "$HOME_DIR"

# 1) speech engine (Python is only used inside Bolo, hidden; you never run it yourself)
if [ ! -x "$VENV/bin/python" ]; then
  PY="$(command -v python3.12 || command -v python3.13 || command -v python3)"
  echo "→ Creating speech engine with $PY"
  "$PY" -m venv "$VENV"
fi
"$VENV/bin/pip" install -q --upgrade pip
"$VENV/bin/pip" install -q -r "$ROOT/requirements.txt"

# 2) keep the speech model inside ~/.bolo/models (move it there if an older Bolo downloaded it elsewhere)
mkdir -p "$HOME_DIR/models"
for m in "$HOME"/.cache/huggingface/hub/models--Systran--faster-whisper-*; do
  [ -d "$m" ] && [ ! -e "$HOME_DIR/models/$(basename "$m")" ] && mv "$m" "$HOME_DIR/models/" && echo "→ Moved $(basename "$m") into ~/.bolo/models"
done

# 3) build the native app
bash "$MAC/build.sh"

# 4) first native install: use the fn key, as chosen
if [ ! -f "$HOME_DIR/.native" ]; then
  (cd "$MAC/build/Bolo.app/Contents/Resources/engine" && "$VENV/bin/python" -c \
    "from bolo.config import Config; c=Config(); c.set_and_save('hotkeys.hold_to_talk','fn')")
  touch "$HOME_DIR/.native"
fi
[ -f "$HOME_DIR/config.yaml" ] && chmod 600 "$HOME_DIR/config.yaml"

# 5) replace the app (quit the running one first)
osascript -e 'tell application id "com.bolo.dictation" to quit' >/dev/null 2>&1 || true
pkill -f "bolo.engine" >/dev/null 2>&1 || true
pkill -f "python -m bolo$" >/dev/null 2>&1 || true
sleep 1
mkdir -p "$HOME/Applications"
rm -rf "$DEST"
cp -R "$MAC/build/Bolo.app" "$DEST"

# 6) Dock icon (only added once)
if ! defaults read com.apple.dock persistent-apps 2>/dev/null | grep -q "Applications/Bolo.app"; then
  defaults write com.apple.dock persistent-apps -array-add \
    "<dict><key>tile-data</key><dict><key>file-data</key><dict><key>_CFURLString</key><string>file://$DEST/</string><key>_CFURLStringType</key><integer>15</integer></dict></dict></dict>"
  killall Dock || true
fi

open "$DEST"
echo "✓ Bolo installed. If it asks, allow Microphone, Accessibility and Input Monitoring."
