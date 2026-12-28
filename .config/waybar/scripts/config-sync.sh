#!/bin/bash
# Show whether the $HOME config repo (dotfiles) needs syncing, for Waybar.
#   config [ ●3 ↑2 ↓2 ? ]
#     ●N  tracked files changed locally (modified, staged, deleted)
#     ↑N  local commits not pushed      ↓N  remote commits not pulled
#     ?   fetch failed in a way that needs a fix, or the branch has no upstream
# Network and timeout failures are logged and not shown. The behind count
# can be old until the next fetch; the tooltip says so when the module is up.
# Untracked files in $HOME are ignored on purpose: there are always some
# (new scripts, app folders) and counting them would keep the module lit.
# Output is Waybar JSON; empty text when clean, synced, and nothing needs a fix.
# --fetch forces a fetch now. A good fetch waits 15 minutes. A network
# failure is tried again after 2 minutes.
# Reasons go to ~/.cache/waybar-config-sync/fetch.log

REPO="${WAYBAR_CONFIG_REPO:-$HOME}"
FETCH_INTERVAL=900
TRANSIENT_INTERVAL=120
CACHE_DIR="${WAYBAR_CONFIG_CACHE:-${XDG_CACHE_HOME:-$HOME/.cache}/waybar-config-sync}"
STATE_FILE="$CACHE_DIR/fetch-state"
LOG_FILE="$CACHE_DIR/fetch.log"
LOG_KEEP=300
MAX_FILES=15

classify_fetch() {
    local msg="$1"
    if printf '%s\n' "$msg" | grep -Eiq \
        -e 'permission denied' \
        -e 'publickey' \
        -e 'host key verification failed' \
        -e 'remote host identification has changed' \
        -e 'repository not found' \
        -e 'access rights' \
        -e 'unprotected private key' \
        -e 'bad permissions' \
        -e 'bad owner' \
        -e 'identity file' \
        -e 'no such identity' \
        -e 'not a git repository' \
        -e 'could not read from remote repository' \
        -e 'error connecting to .* agent' \
        -e 'agent refused'
    then
        # "could not read from remote" is the line git prints for auth
        # failures. Network failures also print it, after a connect error,
        # so a connect/timeout match below must win when both are present.
        if printf '%s\n' "$msg" | grep -Eiq \
            -e 'timed out' \
            -e 'timeout' \
            -e 'could not resolve' \
            -e 'temporary failure in name resolution' \
            -e 'name or service not known' \
            -e 'network is unreachable' \
            -e 'no route to host' \
            -e 'connection refused' \
            -e 'connection reset' \
            -e 'connection timed out' \
            -e 'connection closed' \
            -e 'could not connect' \
            -e 'operation timed out' \
            -e 'kex_exchange_identification' \
            -e 'ssh_exchange_identification' \
            -e 'the remote end hung up'
        then
            printf '%s\n' transient
            return
        fi
        printf '%s\n' actionable
        return
    fi
    if printf '%s\n' "$msg" | grep -Eiq \
        -e 'timed out' \
        -e 'timeout' \
        -e 'could not resolve' \
        -e 'temporary failure in name resolution' \
        -e 'name or service not known' \
        -e 'network is unreachable' \
        -e 'no route to host' \
        -e 'connection refused' \
        -e 'connection reset' \
        -e 'connection timed out' \
        -e 'connection closed' \
        -e 'could not connect' \
        -e 'operation timed out' \
        -e 'kex_exchange_identification' \
        -e 'ssh_exchange_identification' \
        -e 'the remote end hung up' \
        -e 'resource temporarily unavailable'
    then
        printf '%s\n' transient
        return
    fi
    printf '%s\n' actionable
}

log_line() {
    local class="$1" msg="$2" flat last
    mkdir -p "$CACHE_DIR"
    flat=$(printf '%s' "$msg" | tr '\n' ' ' | sed 's/[[:space:]]\+/ /g; s/^ //; s/ $//')
    if ((${#flat} > 500)); then
        flat="${flat:0:500}..."
    fi
    last=$(tail -n 1 "$LOG_FILE" 2>/dev/null || true)
    local suffix=" $class $flat"
    [[ "$last" == *"$suffix" ]] && return 0
    printf '%s %s %s\n' "$(date -Iseconds)" "$class" "$flat" >> "$LOG_FILE"
    tail -n "$LOG_KEEP" "$LOG_FILE" > "$LOG_FILE.tmp" && mv "$LOG_FILE.tmp" "$LOG_FILE"
}

use_live_agent() {
    local runtime="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}" current="${SSH_AUTH_SOCK:-}"
    if [[ -n "$current" && -S "$current" ]]; then
        return 0
    fi
    if [[ -S "$runtime/ssh-agent.socket" ]]; then
        export SSH_AUTH_SOCK="$runtime/ssh-agent.socket"
        log_line note "SSH_AUTH_SOCK ${current:-unset} is not a socket; using $SSH_AUTH_SOCK"
    elif [[ -S "$runtime/ssh-agent.sock" ]]; then
        export SSH_AUTH_SOCK="$runtime/ssh-agent.sock"
        log_line note "SSH_AUTH_SOCK ${current:-unset} is not a socket; using $SSH_AUTH_SOCK"
    fi
}

emit() { # text tooltip class...
    local text="$1" tooltip="$2"; shift 2
    jq -cn --arg text "$text" --arg tooltip "$tooltip" --args '{text: $text, tooltip: $tooltip, class: $ARGS.positional}' "$@"
}

fmt_time() {
    if [[ "${1:-0}" =~ ^[0-9]+$ ]] && (( $1 > 0 )); then
        date -d "@$1" '+%b %d %H:%M'
    else
        printf '%s\n' never
    fi
}

main() {
    local force_fetch=0
    [[ "${1:-}" == "--fetch" ]] && force_fetch=1

    if ! git -C "$REPO" rev-parse --git-dir >/dev/null 2>&1; then
        emit "config [ err ]" "$REPO is not a git repository" "error"
        return 0
    fi

    mkdir -p "$CACHE_DIR"

    local now last_attempt=0 last_status=never last_ok=0 last_class="" last_error="" interval
    now=$(date +%s)
    if [[ -r "$STATE_FILE" ]]; then
        read -r last_attempt last_status last_ok last_class < <(head -n1 "$STATE_FILE")
        last_error=$(tail -n +2 "$STATE_FILE")
        [[ "$last_attempt" =~ ^[0-9]+$ ]] || last_attempt=0
        [[ "$last_ok" =~ ^[0-9]+$ ]] || last_ok=0
    fi

    interval=$FETCH_INTERVAL
    if [[ "$last_status" == failed && "$last_class" == transient ]]; then
        interval=$TRANSIENT_INTERVAL
    elif [[ "$last_status" == failed && -z "$last_class" ]]; then
        interval=0
    fi

    if [[ "$force_fetch" -eq 1 || $((now - last_attempt)) -ge "$interval" ]]; then
        exec 9>"$CACHE_DIR/fetch.lock"
        if flock -w 15 9; then
            use_live_agent
            local err rc
            err=$(timeout 10 git -C "$REPO" -c core.sshCommand="ssh -F $HOME/.ssh/config -o BatchMode=yes -o ConnectTimeout=5" fetch --quiet 2>&1)
            rc=$?
            last_attempt=$(date +%s)
            if [[ "$rc" -eq 0 ]]; then
                last_status=ok
                last_ok=$last_attempt
                last_class=ok
                last_error=""
            else
                [[ "$rc" -eq 124 ]] && err="fetch timed out after 10s${err:+: $err}"
                last_error=$(printf '%s' "$err" | head -n 3)
                last_class=$(classify_fetch "$last_error")
                last_status=failed
                log_line "$last_class" "fetch: $last_error"
            fi
            { printf '%s %s %s %s\n' "$last_attempt" "$last_status" "$last_ok" "$last_class"; printf '%s\n' "$last_error"; } > "$STATE_FILE.tmp" \
                && mv "$STATE_FILE.tmp" "$STATE_FILE"
        fi
        exec 9>&-
    fi

    local branch upstream ahead=0 behind=0 dirty line i
    branch=$(git -C "$REPO" branch --show-current)
    [[ -z "$branch" ]] && branch="detached HEAD"
    upstream=$(git -C "$REPO" rev-parse --abbrev-ref --symbolic-full-name '@{upstream}' 2>/dev/null || true)

    if [[ -n "$upstream" ]]; then
        read -r ahead behind < <(git -C "$REPO" rev-list --left-right --count "HEAD...@{upstream}" 2>/dev/null || true)
        [[ "$ahead" =~ ^[0-9]+$ ]] || ahead=0
        [[ "$behind" =~ ^[0-9]+$ ]] || behind=0
    fi

    local changes=()
    mapfile -t changes < <(git -C "$REPO" status --porcelain --untracked-files=no)
    dirty=${#changes[@]}

    # ? is only for a failure someone can fix, or a branch with nowhere to pull.
    local show_stale=0
    if [[ -z "$upstream" ]]; then
        show_stale=1
        log_line actionable "branch ${branch} has no upstream"
    elif [[ "$last_class" == actionable ]]; then
        show_stale=1
    fi

    local parts=() classes=()
    [[ "$dirty" -gt 0 ]] && { parts+=("●$dirty"); classes+=(dirty); }
    [[ "$ahead" -gt 0 ]] && { parts+=("↑$ahead"); classes+=(ahead); }
    [[ "$behind" -gt 0 ]] && { parts+=("↓$behind"); classes+=(behind); }
    [[ "$ahead" -gt 0 && "$behind" -gt 0 ]] && classes+=(diverged)
    [[ "$show_stale" -eq 1 ]] && { parts+=("?"); classes+=(stale); }

    local tooltip="Config repo (~): $branch"
    if [[ -n "$upstream" ]]; then
        tooltip+=" → $upstream"
    else
        tooltip+=" (no upstream)"
    fi
    tooltip+=$(printf '\nAhead: %d   Behind: %d   Changed: %d' "$ahead" "$behind" "$dirty")
    case "$last_status" in
        ok)
            tooltip+=$(printf '\nLast fetch: %s (ok)' "$(fmt_time "$last_attempt")")
            ;;
        failed)
            if [[ "$last_class" == transient ]]; then
                tooltip+=$(printf '\nLast fetch: %s did not reach the remote. Behind count may be old.' "$(fmt_time "$last_attempt")")
            else
                tooltip+=$(printf '\nLast fetch: %s needs a fix (last ok: %s)' "$(fmt_time "$last_attempt")" "$(fmt_time "$last_ok")")
            fi
            [[ -n "$last_error" ]] && tooltip+=$(printf '\n  %s' "$last_error")
            tooltip+=$(printf '\nLog: %s' "$LOG_FILE")
            ;;
        *)
            tooltip+=$'\nLast fetch: never'
            ;;
    esac
    if [[ "$dirty" -gt 0 ]]; then
        tooltip+=$'\nChanged tracked files:'
        i=0
        for line in "${changes[@]}"; do
            i=$((i + 1))
            [[ "$i" -gt "$MAX_FILES" ]] && { tooltip+=$(printf '\n  … and %d more' $((dirty - MAX_FILES))); break; }
            tooltip+=$(printf '\n  %s' "$line")
        done
    fi
    tooltip+=$'\nClick to fetch now'
    tooltip=$(printf '%s' "$tooltip" | sed -e 's/&/\&amp;/g' -e 's/</\&lt;/g' -e 's/>/\&gt;/g')

    if [[ ${#parts[@]} -eq 0 ]]; then
        emit "" "" "clean"
        return 0
    fi

    local text="config [ $(IFS=' '; echo "${parts[*]}") ]"
    emit "$text" "$tooltip" "${classes[@]}"
}

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
    main "$@"
fi
