#!/bin/bash
# Show when the running kernel does not match the installed kernel, for Waybar.
#   kernel [ reboot ]
# After a kernel package update the on-disk modules no longer match the
# running image, and things start failing until reboot. Empty text when
# running and installed are the same.

emit() { # text tooltip class...
    local text="$1" tooltip="$2"; shift 2
    jq -cn --arg text "$text" --arg tooltip "$tooltip" --args \
        '{text: $text, tooltip: $tooltip, class: $ARGS.positional}' "$@"
}

infer_pkg() {
    case "$1" in
        *-zen) echo linux-zen ;;
        *-hardened) echo linux-hardened ;;
        *-rt-lts) echo linux-rt-lts ;;
        *-rt) echo linux-rt ;;
        *-lts) echo linux-lts ;;
        *) echo linux ;;
    esac
}

installed_kver() {
    pacman -Qlq "$1" 2>/dev/null \
        | sed -n 's|^/usr/lib/modules/\([^/]\+\)/pkgbase$|\1|p' \
        | head -n1
}

running=$(uname -r)

if [ -r "/usr/lib/modules/$running/pkgbase" ]; then
    pkg=$(cat "/usr/lib/modules/$running/pkgbase")
else
    pkg=$(infer_pkg "$running")
fi

installed=$(installed_kver "$pkg")

if [ -z "$installed" ]; then
    emit "kernel [ err ]" "Could not find installed modules for $pkg (running $running)" "error"
    exit 0
fi

if [ "$running" = "$installed" ]; then
    emit "" "" "ok"
    exit 0
fi

tooltip=$(printf 'Kernel reboot needed\nRunning:    %s\nInstalled:  %s (%s)\nClick for power menu' \
    "$running" "$installed" "$pkg")
tooltip=$(printf '%s' "$tooltip" | sed -e 's/&/\&amp;/g' -e 's/</\&lt;/g' -e 's/>/\&gt;/g')

emit "kernel [ reboot ]" "$tooltip" "reboot"
