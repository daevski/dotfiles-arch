#!/bin/bash
# Validate hibernate prerequisites before attempting hibernation.

errors=()

_is_systemd() { [ "$(ps -o comm= -p 1 2>/dev/null)" = "systemd" ]; }

# Check 1: Active disk-backed swap (partition or swapfile, excluding zram)
if ! swapon --noheadings --raw --output=NAME 2>/dev/null | grep -vq '^/dev/zram'; then
    errors+=("No active disk-backed swap (partition or swapfile)")
fi

# Check 2: Swap entry in /etc/fstab
if ! awk '$1 !~ /^#/ && $3 == "swap" { found=1 } END { exit !found }' /etc/fstab 2>/dev/null; then
    errors+=("No swap entry registered in /etc/fstab")
fi

# Check 3: Kernel resume parameter
if _is_systemd; then
    if ! grep -rq 'resume=' /boot/loader/entries/ 2>/dev/null; then
        errors+=("No resume= kernel parameter in boot loader entries")
    fi
else
    if ! grep -q 'resume=' /etc/default/grub 2>/dev/null; then
        errors+=("No resume= kernel parameter in /etc/default/grub")
    fi
fi

if [ ${#errors[@]} -gt 0 ]; then
    msg="Hibernate is not configured:\n"
    for e in "${errors[@]}"; do
        msg+="• $e\n"
    done
    notify-send -u critical "Hibernate Unavailable" "$msg"
    exit 1
fi

if _is_systemd; then systemctl hibernate; else loginctl hibernate; fi
