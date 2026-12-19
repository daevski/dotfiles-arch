#!/bin/sh
# One-shot: keep openrc from putting agetty back on tty2 (lemurs owns that VT).
set -eu

if [ "$(id -u)" -ne 0 ]; then
    echo "re-run as: sudo $0" >&2
    exit 1
fi

src="/home/david/system-configs/pacman.conf"
if [ ! -f "$src" ]; then
    echo "missing $src" >&2
    exit 1
fi

cp "$src" /etc/pacman.conf
rc-service agetty.tty2 stop || true
rc-update del agetty.tty2 default || true
rc-service lemurs restart

echo
echo "done. Ctrl+Alt+F2 should show lemurs."
echo "NoExtract is now in /etc/pacman.conf:"
grep -n '^NoExtract' /etc/pacman.conf
echo "agetty.tty2 in default runlevel:"
ls /etc/runlevels/default/agetty.tty2 2>/dev/null && echo "STILL PRESENT" || echo "removed"
