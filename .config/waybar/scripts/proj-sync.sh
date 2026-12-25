#!/bin/bash
# Count git repos at ~/code/<owner>/<repo> that are out of sync, for Waybar.
#   proj [ N ]
# Hover lists owner/repo. A repo counts if tracked files changed, or it is
# ahead/behind its upstream. Untracked files are ignored.
# --fetch forces a fetch of every repo now; otherwise fetch at most every 15 minutes.

CODE_ROOT="$HOME/code"
FETCH_INTERVAL=900
CACHE_DIR="${XDG_CACHE_HOME:-$HOME/.cache}/waybar-proj-sync"
STATE_FILE="$CACHE_DIR/fetch-state"

force_fetch=0
[ "${1:-}" = "--fetch" ] && force_fetch=1

[ -z "${SSH_AUTH_SOCK:-}" ] && export SSH_AUTH_SOCK="/run/user/$(id -u)/ssh-agent.sock"

emit() { # text tooltip class...
    local text="$1" tooltip="$2"; shift 2
    jq -cn --arg text "$text" --arg tooltip "$tooltip" --args \
        '{text: $text, tooltip: $tooltip, class: $ARGS.positional}' "$@"
}

mkdir -p "$CACHE_DIR"

now=$(date +%s)
last_attempt=0 last_status=never last_ok=0 last_error=""
if [ -r "$STATE_FILE" ]; then
    read -r last_attempt last_status last_ok < <(head -n1 "$STATE_FILE")
    last_error=$(tail -n +2 "$STATE_FILE")
    [[ "$last_attempt" =~ ^[0-9]+$ ]] || last_attempt=0
    [[ "$last_ok" =~ ^[0-9]+$ ]] || last_ok=0
fi

shopt -s nullglob
repos=()
for dir in "$CODE_ROOT"/*/*/; do
    dir="${dir%/}"
    git -C "$dir" rev-parse --is-inside-work-tree >/dev/null 2>&1 || continue
    repos+=("$dir")
done

if [ "$force_fetch" -eq 1 ] || [ $((now - last_attempt)) -ge "$FETCH_INTERVAL" ]; then
    exec 9>"$CACHE_DIR/fetch.lock"
    if flock -w 15 9; then
        err=""
        rc=0
        for dir in "${repos[@]}"; do
            out=$(timeout 10 git -C "$dir" -c core.sshCommand="ssh -F $HOME/.ssh/config -o BatchMode=yes -o ConnectTimeout=5" fetch --quiet 2>&1) || {
                fetch_rc=$?
                [ "$fetch_rc" -eq 124 ] && out="fetch timed out after 10s${out:+: $out}"
                err+=$(printf '%s: %s\n' "${dir#"$CODE_ROOT"/}" "$out")
                rc=1
            }
        done
        last_attempt=$(date +%s)
        if [ "$rc" -eq 0 ]; then
            last_status=ok last_ok=$last_attempt last_error=""
        else
            last_status=failed
            last_error=$(printf '%s' "$err" | head -n 8)
        fi
        { printf '%s %s %s\n' "$last_attempt" "$last_status" "$last_ok"; printf '%s\n' "$last_error"; } > "$STATE_FILE.tmp" \
            && mv "$STATE_FILE.tmp" "$STATE_FILE"
    fi
    exec 9>&-
fi

names=()
for dir in "${repos[@]}"; do
    owner=$(basename "$(dirname "$dir")")
    repo=$(basename "$dir")
    slug="$owner/$repo"

    dirty=0
    mapfile -t changes < <(git -C "$dir" status --porcelain --untracked-files=no)
    dirty=${#changes[@]}

    ahead=0 behind=0
    if git -C "$dir" rev-parse --abbrev-ref --symbolic-full-name '@{upstream}' >/dev/null 2>&1; then
        read -r ahead behind < <(git -C "$dir" rev-list --left-right --count "HEAD...@{upstream}" 2>/dev/null)
        [[ "$ahead" =~ ^[0-9]+$ ]] || ahead=0
        [[ "$behind" =~ ^[0-9]+$ ]] || behind=0
    fi

    if [ "$dirty" -gt 0 ] || [ "$ahead" -gt 0 ] || [ "$behind" -gt 0 ]; then
        names+=("$slug")
    fi
done

fmt_time() {
    if [ "$1" -gt 0 ]; then date -d "@$1" '+%b %d %H:%M'; else echo "never"; fi
}

n=${#names[@]}
if [ "$n" -eq 0 ]; then
    tooltip="All ~/code/*/* repos in sync"
else
    tooltip=$(printf '%s\n' "${names[@]}")
fi
case "$last_status" in
    ok)     tooltip+=$(printf '\nLast fetch: %s (ok)' "$(fmt_time "$last_attempt")") ;;
    failed) tooltip+=$(printf '\nLast fetch: %s (failed; last ok: %s)' "$(fmt_time "$last_attempt")" "$(fmt_time "$last_ok")")
            [ -n "$last_error" ] && tooltip+=$(printf '\n  %s' "$last_error") ;;
    *)      tooltip+=$'\nLast fetch: never' ;;
esac
tooltip+=$'\nClick to fetch now'
tooltip=$(printf '%s' "$tooltip" | sed -e 's/&/\&amp;/g' -e 's/</\&lt;/g' -e 's/>/\&gt;/g')

if [ "$n" -eq 0 ]; then
    emit "" "$tooltip" "clean"
    exit 0
fi

emit "$n" "$tooltip" "dirty"
