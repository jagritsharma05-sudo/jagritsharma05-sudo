#!/usr/bin/env bash
# Installs Bolo for Linux (X11) with an app-menu entry.   bash scripts/install_linux.sh
set -euo pipefail
cd "$(dirname "$0")/.."
SRC="$(pwd)"; HOME_DIR="$HOME/.bolo"; VENV="$HOME_DIR/venv"
python3 -c "import tkinter" 2>/dev/null || { echo "Install Tk first, e.g.: sudo apt install python3-tk python3-venv libportaudio2 xclip xdotool"; exit 1; }
mkdir -p "$HOME_DIR"; python3 -m venv "$VENV"
"$VENV/bin/pip" install -q --upgrade pip && "$VENV/bin/pip" install -q -r requirements.txt
mkdir -p "$HOME/.local/share/applications" "$HOME/.local/share/icons"
cp assets/logo.png "$HOME/.local/share/icons/bolo.png"
cat > "$HOME/.local/share/applications/bolo.desktop" <<DESK
[Desktop Entry]
Name=Bolo
Comment=Private voice dictation (English / Hindi / Hinglish)
Exec=sh -c 'cd "$SRC" && "$VENV/bin/python" -m bolo'
Icon=$HOME/.local/share/icons/bolo.png
Terminal=false
Type=Application
Categories=Utility;Accessibility;
DESK
echo "✅ Installed. Find 'Bolo' in your app menu (right-click › Add to favorites / dock)."
