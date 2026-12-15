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

# 2) speech model: handled at the end by `python -m bolo.prepare` (no moving of caches:
#    a moved Hugging Face cache folder loses its model.bin, which lives in a shared blob store)
mkdir -p "$HOME_DIR/models"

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

# 6) let macOS know about the new build (fresh icon, fresh signature)
LSREGISTER=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
"$LSREGISTER" -f "$DEST" >/dev/null 2>&1 || true
touch "$DEST"

# 7) permissions: when the signature changed (first stable-signed build, or an ad-hoc build),
#    macOS's old Bolo entries are stale: they look switched on but no longer work. Clear them so
#    Settings asks cleanly. With the stable certificate this happens once, then never again.
SIG="$(cat "$MAC/build/signature.txt" 2>/dev/null || echo adhoc)"
OLD_SIG="$(cat "$HOME_DIR/.signature" 2>/dev/null || echo none)"
if [ "$SIG" != "$OLD_SIG" ] || [ "$SIG" = "adhoc" ]; then
  echo "→ Signature changed: clearing Bolo's old permission entries (you'll allow them once in Settings)"
  for svc in Microphone Accessibility ListenEvent; do tccutil reset "$svc" com.bolo.dictation >/dev/null 2>&1 || true; done
fi
echo "$SIG" > "$HOME_DIR/.signature"

# 8) Dock: remove EVERY existing Bolo tile (old pink one included), then add one fresh tile
PB=/usr/libexec/PlistBuddy
DOCK_PLIST="$(mktemp -d)/dock.plist"
defaults export com.apple.dock "$DOCK_PLIST"
n=0
while "$PB" -c "Print :persistent-apps:$n" "$DOCK_PLIST" >/dev/null 2>&1; do n=$((n + 1)); done
removed=0
i=$((n - 1))
while [ "$i" -ge 0 ]; do
  url="$("$PB" -c "Print :persistent-apps:$i:tile-data:file-data:_CFURLString" "$DOCK_PLIST" 2>/dev/null || true)"
  bid="$("$PB" -c "Print :persistent-apps:$i:tile-data:bundle-identifier" "$DOCK_PLIST" 2>/dev/null || true)"
  case "$url" in
    */Bolo.app|*/Bolo.app/) match=1 ;;
    *) [ "$bid" = "com.bolo.dictation" ] && match=1 || match=0 ;;
  esac
  if [ "$match" = 1 ]; then "$PB" -c "Delete :persistent-apps:$i" "$DOCK_PLIST"; removed=$((removed + 1)); fi
  i=$((i - 1))
done
defaults import com.apple.dock "$DOCK_PLIST"
rm -rf "$(dirname "$DOCK_PLIST")"
defaults write com.apple.dock persistent-apps -array-add \
  "<dict><key>tile-data</key><dict><key>bundle-identifier</key><string>com.bolo.dictation</string><key>file-label</key><string>Bolo</string><key>file-data</key><dict><key>_CFURLString</key><string>file://$DEST/</string><key>_CFURLStringType</key><integer>15</integer></dict></dict><key>tile-type</key><string>file-tile</string></dict>"
killall Dock >/dev/null 2>&1 || true
echo "→ Dock: replaced $removed old Bolo tile(s) with a fresh one"

# 9) speech model: download once (with progress) if needed, and load it once,
#    so your first dictation doesn't freeze while ~460 MB downloads in the background
echo "→ Getting the speech model ready…"
if ! (cd "$DEST/Contents/Resources/engine" && "$VENV/bin/python" -m bolo.prepare); then
  echo "! Couldn't get the speech model right now (offline?). Run this installer again later,"
  echo "  or Bolo will fetch it the first time you dictate."
fi

open "$DEST"
echo "✓ Bolo installed. Open Bolo from the Dock › Permissions shows anything still missing."
