#!/usr/bin/env bash

set -e

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

BIN_DIR="$HOME/.local/bin"
PNG_DIR="$HOME/.local/share/keroro-search/png"
MENU_DIR="$HOME/.local/share/keroro-search/menu"
CONFIG_DIR="$HOME/.config/keroro-search"

echo "Installing keroro-search..."

# Create target directories
mkdir -p "$BIN_DIR"
mkdir -p "$PNG_DIR"
mkdir -p "$MENU_DIR"
mkdir -p "$CONFIG_DIR"

# Copy executable
cp "$SCRIPT_DIR/keroro-search.sh" "$BIN_DIR/keroro-search"
chmod +x "$BIN_DIR/keroro-search"
cp "$SCRIPT_DIR/keroro-notifications.py" "$BIN_DIR/keroro-notifications.py"
chmod +x "$BIN_DIR/keroro-notifications.py"
cp "$SCRIPT_DIR/keroro-albums.py" "$BIN_DIR/keroro-albums.py"

# Copy UI & notification PNG assets
cp "$SCRIPT_DIR/png/"*.png "$PNG_DIR/"

# Copy main menu thumbnail assets
if [ -d "$SCRIPT_DIR/menu" ]; then
    cp "$SCRIPT_DIR/menu/"*.png "$MENU_DIR/"
fi

# copy patched hook so mpv handles youtube available_at stream gating
MPV_SCRIPTS_DIR="$HOME/.config/mpv/scripts"
if [ -f "$SCRIPT_DIR/mpv/ytdl_hook.lua" ]; then
    mkdir -p "$MPV_SCRIPTS_DIR"
    cp "$SCRIPT_DIR/mpv/ytdl_hook.lua" "$MPV_SCRIPTS_DIR/"
    echo "Installed patched ytdl_hook.lua to $MPV_SCRIPTS_DIR/"
fi

# Copy config if not already present
if [ ! -f "$CONFIG_DIR/keroro-search.conf" ]; then
    cp "$SCRIPT_DIR/config/keroro-search.conf" "$CONFIG_DIR/keroro-search.conf"
    echo "Created default config at $CONFIG_DIR/keroro-search.conf"
else
    echo "Existing config found at $CONFIG_DIR/keroro-search.conf (kept untouched)"
fi

echo "Installation complete!"
echo "Make sure $BIN_DIR is in your PATH, then run 'keroro-search'."
echo "Tip: remember to add 'no-ytdl' to ~/.config/mpv/mpv.conf so mpv uses the updated hook script."
