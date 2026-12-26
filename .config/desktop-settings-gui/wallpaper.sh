#!/bin/bash
# Start swaybg from the settings wallpaper path. Niri spawn-sh-at-startup calls this.
set -euo pipefail

file="${XDG_CONFIG_HOME:-$HOME/.config}/desktop-settings-gui/wallpaper"
if [[ ! -s "$file" ]]; then
    echo "desktop-settings-gui: missing $file" >&2
    exit 1
fi
path=$(<"$file")
if [[ ! -f "$path" ]]; then
    echo "desktop-settings-gui: wallpaper not found: $path" >&2
    exit 1
fi
pkill -x swaybg 2>/dev/null || true
exec swaybg -i "$path" -m fill
