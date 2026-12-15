#!/bin/bash
# Installs (or updates) Bolo for Mac:
#   ~/Applications/Bolo.app   the app (in your Dock)
#   ~/.bolo/                  settings (config.yaml), speech engine (venv), speech model (models/), log
# Run:  bash ~/bolo-src/bolo/mac/install.sh
set -euo pipefail
cd "$(dirname "$0")"
MAC="$(pwd)"; ROOT="$(cd .. && pwd)"
HOME_DIR="$HOME/.bolo"; VENV="$HOME_DIR/venv"; DEST="$HOME/Applications/Bolo.app"
# Never write .pyc files into the app: anything added after signing breaks its seal,
# and macOS then treats it as a different (untrusted) app.
export PYTHONDONTWRITEBYTECODE=1

# The signature identity macOS checks permissions against (its "designated requirement"):
# with Bolo's certificate it stays the same across builds; with an ad-hoc signature it changes.
designated() { codesign -d -r- "$1" 2>/dev/null | sed -n 's/^#* *designated => //p' || true; }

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
OLD_REQ=""
[ -d "$DEST" ] && OLD_REQ="$(designated "$DEST")"
[ -z "$OLD_REQ" ] && [ -f "$HOME_DIR/.requirement" ] && OLD_REQ="$(cat "$HOME_DIR/.requirement")"
find "$MAC/build/Bolo.app" -name __pycache__ -type d -prune -exec rm -rf {} + 2>/dev/null || true
[ -d "$DEST" ] && chmod -R u+w "$DEST" 2>/dev/null || true   # the old copy's engine folder is read-only
rm -rf "$DEST"
ditto "$MAC/build/Bolo.app" "$DEST"   # Apple's copier for signed apps (keeps the signature intact)
# Make the engine's code folder read-only, so no Python run (Bolo's own, or a script of yours that
# imports bolo from here) can write __pycache__ into the signed app and break its seal.
chmod a-w "$DEST/Contents/Resources/engine/bolo"

# 6) let macOS know about the new build (fresh icon, fresh signature)
LSREGISTER=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
"$LSREGISTER" -f "$DEST" >/dev/null 2>&1 || true
touch "$DEST"

# 7) permissions: macOS remembers them for one signature identity. Only when that identity really
#    changed (e.g. the first build signed with Bolo's certificate, or an ad-hoc rebuild) are the old
#    entries stale: they look switched on but no longer work, so clear them and Settings asks cleanly.
#    Same identity as before → your permissions are left alone.
NEW_REQ="$(designated "$DEST")"
if [ -n "$OLD_REQ" ] && [ -n "$NEW_REQ" ] && [ "$OLD_REQ" != "$NEW_REQ" ]; then
  echo "→ Bolo's signature changed: clearing its old permission entries (allow them once in Settings)"
  echo "    before: $OLD_REQ"
  echo "    now:    $NEW_REQ"
  for svc in Microphone Accessibility ListenEvent; do tccutil reset "$svc" com.bolo.dictation >/dev/null 2>&1 || true; done
elif [ -n "$NEW_REQ" ] && [ "$OLD_REQ" = "$NEW_REQ" ]; then
  echo "→ Signature unchanged: your permissions are kept"
fi
[ -n "$NEW_REQ" ] && printf '%s\n' "$NEW_REQ" > "$HOME_DIR/.requirement"
rm -f "$HOME_DIR/.signature"   # replaced by .requirement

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
if ! (cd "$DEST/Contents/Resources/engine" && "$VENV/bin/python" -B -m bolo.prepare); then
  echo "! Couldn't get the speech model right now (offline?). Run this installer again later,"
  echo "  or Bolo will fetch it the first time you dictate."
fi

open "$DEST"
sleep 3   # let Bolo and its engine start, then check nothing touched the signed app

# 10) final check: signed with Bolo's certificate? seal intact?
echo "→ Checking the installed app…"
bash "$MAC/sign.sh" --verify "$DEST" || echo "  (Bolo still works; paste the lines above if you want this fixed)"
echo "✓ Bolo installed. Open Bolo from the Dock › Permissions shows anything still missing."
