#!/bin/bash
command -v checkupdates >/dev/null 2>&1 || exit 0

STATE_FILE=/tmp/waybar-pkg-state
CACHE_FILE=/tmp/waybar-pkg-text
LOCK_FILE=/tmp/waybar-pkg.lock

# One waybar process draws both monitors; each bar runs this exec.
# Without a lock, the second checkupdates hits db.lck and prints Err.
exec 9>"$LOCK_FILE"
flock 9

now=$(date +%s)
mtime=0
if [[ -f $CACHE_FILE ]]; then
    mtime=$(stat -c %Y "$CACHE_FILE")
fi
if [[ -f $CACHE_FILE ]] && (( now - mtime < 45 )); then
    cat "$CACHE_FILE"
    exit 0
fi

output=$(checkupdates 2>/dev/null)
exit_code=$?

if [ $exit_code -eq 1 ]; then
    echo "err" > "$STATE_FILE"
    text="Err"
elif [ $exit_code -eq 0 ]; then
    echo "ok" > "$STATE_FILE"
    text=$(printf '%s\n' "$output" | wc -l)
else
    echo "ok" > "$STATE_FILE"
    text=""
fi

printf '%s' "$text" > "$CACHE_FILE"
printf '%s' "$text"
