#!/bin/bash
# Show whether the $HOME config repo (dotfiles) needs syncing, for Waybar.
#   config [ ●3 ↑2 ↓2 ? ]
#     ●N  tracked files changed locally (modified, staged, deleted)
#     ↑N  local commits not pushed      ↓N  remote commits not pulled
#     ?   last fetch failed, so ↓ may be out of date
# Untracked files in $HOME are ignored on purpose: there are always some
# (new scripts, app folders) and counting them would keep the module lit.
# Output is Waybar JSON; empty text when clean, synced and fetch OK.
# --fetch forces a fetch now; otherwise fetch at most every 15 minutes.

REPO="$HOME"
FETCH_INTERVAL=900
CACHE_DIR="${XDG_CACHE_HOME:-$HOME/.cache}/waybar-config-sync"
STATE_FILE="$CACHE_DIR/fetch-state"
MAX_FILES=15

force_fetch=0
[ "${1:-}" = "--fetch" ] && force_fetch=1

[ -z "${SSH_AUTH_SOCK:-}" ] && export SSH_AUTH_SOCK="/run/user/$(id -u)/ssh-agent.sock"

emit() { # text tooltip class...
    local text="$1" tooltip="$2"; shift 2
    jq -cn --arg text "$text" --arg tooltip "$tooltip" --args '{text: $text, tooltip: $tooltip, class: $ARGS.positional}' "$@"
}

if ! git -C "$REPO" rev-parse --git-dir >/dev/null 2>&1; then
    emit "config [ err ]" "$HOME is not a git repository" "error"
    exit 0
fi

mkdir -p "$CACHE_DIR"

now=$(date +%s)
last_attempt=0 last_status=never last_ok=0 last_error=""
if [ -r "$STATE_FILE" ]; then
    read -r last_attempt last_status last_ok < <(head -n1 "$STATE_FILE")
    last_error=$(tail -n +2 "$STATE_FILE")
    [[ "$last_attempt" =~ ^[0-9]+$ ]] || last_attempt=0
    [[ "$last_ok" =~ ^[0-9]+$ ]] || last_ok=0
fi

if [ "$force_fetch" -eq 1 ] || [ $((now - last_attempt)) -ge "$FETCH_INTERVAL" ]; then
    # flock keeps overlapping runs (poll + click) from fetching at once.
    exec 9>"$CACHE_DIR/fetch.lock"
    if flock -w 15 9; then
        err=$(timeout 10 git -C "$REPO" -c core.sshCommand="ssh -F $HOME/.ssh/config -o BatchMode=yes -o ConnectTimeout=5" fetch --quiet 2>&1)
        rc=$?
        last_attempt=$(date +%s)
        if [ "$rc" -eq 0 ]; then
            last_status=ok last_ok=$last_attempt last_error=""
        else
            last_status=failed
            [ "$rc" -eq 124 ] && err="fetch timed out after 10s${err:+: $err}"
            last_error=$(printf '%s' "$err" | head -n 3)
        fi
        { printf '%s %s %s\n' "$last_attempt" "$last_status" "$last_ok"; printf '%s\n' "$last_error"; } > "$STATE_FILE.tmp" \
            && mv "$STATE_FILE.tmp" "$STATE_FILE"
    fi
    exec 9>&-
fi

branch=$(git -C "$REPO" branch --show-current)
[ -z "$branch" ] && branch="detached HEAD"
upstream=$(git -C "$REPO" rev-parse --abbrev-ref --symbolic-full-name '@{upstream}' 2>/dev/null)

ahead=0 behind=0
if [ -n "$upstream" ]; then
    read -r ahead behind < <(git -C "$REPO" rev-list --left-right --count "HEAD...@{upstream}" 2>/dev/null)
    [[ "$ahead" =~ ^[0-9]+$ ]] || ahead=0
    [[ "$behind" =~ ^[0-9]+$ ]] || behind=0
fi

mapfile -t changes < <(git -C "$REPO" status --porcelain --untracked-files=no)
dirty=${#changes[@]}

stale=0
[ "$last_status" = failed ] && stale=1
[ -z "$upstream" ] && stale=1

parts=()
classes=()
[ "$dirty" -gt 0 ] && { parts+=("●$dirty"); classes+=(dirty); }
[ "$ahead" -gt 0 ] && { parts+=("↑$ahead"); classes+=(ahead); }
[ "$behind" -gt 0 ] && { parts+=("↓$behind"); classes+=(behind); }
[ "$ahead" -gt 0 ] && [ "$behind" -gt 0 ] && classes+=(diverged)
[ "$stale" -eq 1 ] && { parts+=("?"); classes+=(stale); }

fmt_time() { # epoch -> human
    if [ "$1" -gt 0 ]; then date -d "@$1" '+%b %d %H:%M'; else echo "never"; fi
}

tooltip="Config repo (~): $branch"
if [ -n "$upstream" ]; then
    tooltip+=" → $upstream"
else
    tooltip+=" (no upstream)"
fi
tooltip+=$(printf '\nAhead: %d   Behind: %d   Changed: %d' "$ahead" "$behind" "$dirty")
case "$last_status" in
    ok)     tooltip+=$(printf '\nLast fetch: %s (ok)' "$(fmt_time "$last_attempt")") ;;
    failed) tooltip+=$(printf '\nLast fetch: %s (failed; last ok: %s)' "$(fmt_time "$last_attempt")" "$(fmt_time "$last_ok")")
            [ -n "$last_error" ] && tooltip+=$(printf '\n  %s' "$last_error")
            tooltip+=$'\nRemote status may be stale: run ssh-add if the key is locked, or check the network.' ;;
    *)      tooltip+=$'\nLast fetch: never' ;;
esac
if [ "$dirty" -gt 0 ]; then
    tooltip+=$'\nChanged tracked files:'
    i=0
    for line in "${changes[@]}"; do
        i=$((i + 1))
        [ "$i" -gt "$MAX_FILES" ] && { tooltip+=$(printf '\n  … and %d more' $((dirty - MAX_FILES))); break; }
        tooltip+=$(printf '\n  %s' "$line")
    done
fi
tooltip+=$'\nClick to fetch now'
tooltip=$(printf '%s' "$tooltip" | sed -e 's/&/\&amp;/g' -e 's/</\&lt;/g' -e 's/>/\&gt;/g')

if [ ${#parts[@]} -eq 0 ]; then
    emit "" "" "clean"
    exit 0
fi

text="config [ $(IFS=' '; echo "${parts[*]}") ]"
emit "$text" "$tooltip" "${classes[@]}"

