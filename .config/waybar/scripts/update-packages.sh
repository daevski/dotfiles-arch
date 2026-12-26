#!/bin/bash
STATE_FILE=/tmp/waybar-pkg-state

run_upgrade() {
    local mode="$1"
    alacritty -e bash -c '
        echo "Checking pending updates..."
        tmpdb=$(mktemp -d /tmp/checkup-upgrade-XXXXXX)
        trap "rm -rf \"$tmpdb\"" EXIT

        repo_out=$(CHECKUPDATES_DB="$tmpdb" checkupdates 2>&1)
        repo_rc=$?
        if [ "$repo_rc" -eq 0 ]; then
            repo_count=$(printf "%s\n" "$repo_out" | wc -l)
        elif [ "$repo_rc" -eq 2 ]; then
            repo_count=0
        else
            repo_count="err"
        fi

        aur_out=$(paru -Qua 2>/dev/null)
        if [ -n "$aur_out" ]; then
            aur_count=$(printf "%s\n" "$aur_out" | wc -l)
        else
            aur_count=0
        fi

        echo "Pending updates: ${repo_count} from pacman, ${aur_count} from AUR"
        [ "$repo_count" = "err" ] && echo "  (checkupdates error: $repo_out)"
        echo

        if [ "$1" = "err" ]; then
            paru -Syu --noconfirm --skipreview
            echo "Done — press enter to close"
            read -r
        else
            paru -Syu --noconfirm --skipreview
        fi
    ' _ "$mode"
}

if [ "$(cat "$STATE_FILE" 2>/dev/null)" = "err" ]; then
    run_upgrade err
else
    run_upgrade ok
fi

rm -f /tmp/waybar-pkg-text
pkill -SIGRTMIN+8 waybar
pkill -SIGRTMIN+12 waybar
