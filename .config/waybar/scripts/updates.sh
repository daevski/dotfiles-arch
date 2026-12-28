#!/bin/bash
# Waybar package count for official repos and the AUR.
#
# Official: fakeroot pacman -Sy into a private db, then pacman -Qu.
# AUR:      paru -Qua.
#
# Every failed query is appended to ~/.cache/waybar-pkg/check.log.
# The bar shows "Err" only when the failure is something to fix
# (missing tool, permissions, disk, keys, config, a bad mirror).
# Network, lock, and timeout failures stay off the bar. Each source
# keeps the last count it actually got, and the module shows the total.

LOG_DIR="${WAYBAR_PKG_LOG_DIR:-${XDG_CACHE_HOME:-$HOME/.cache}/waybar-pkg}"
LOG_FILE="$LOG_DIR/check.log"
LAST_FILE="$LOG_DIR/last-good"
CACHE_FILE="${WAYBAR_PKG_CACHE_FILE:-/tmp/waybar-pkg-text}"
STATE_FILE="${WAYBAR_PKG_STATE_FILE:-/tmp/waybar-pkg-state}"
LOCK_FILE="${WAYBAR_PKG_LOCK_FILE:-/tmp/waybar-pkg.lock}"
DB_PATH="${WAYBAR_PKG_DB_PATH:-${TMPDIR:-/tmp}/waybar-checkup-db-${UID}}"
RETRY_SLEEP="${WAYBAR_PKG_RETRY_SLEEP:-2}"
LOG_KEEP=300

classify() {
    local msg="$1"
    if printf '%s\n' "$msg" | grep -Eiq \
        -e 'permission denied' \
        -e 'no space left' \
        -e 'disk quota' \
        -e 'read-only file system' \
        -e 'no such file' \
        -e 'not a directory' \
        -e 'pgp signature' \
        -e 'gpgme' \
        -e 'keyring' \
        -e 'invalid or corrupted' \
        -e 'signature from' \
        -e 'config file' \
        -e 'could not parse' \
        -e 'syntax error' \
        -e 'failed to init alpm' \
        -e 'no usable mirror' \
        -e 'invalid url' \
        -e 'command not found' \
        -e 'was not found' \
        -e 'returned error: 404' \
        -e 'returned error: 403' \
        -e 'panicked at' \
        -e 'pkgnofound'
    then
        printf '%s\n' actionable
        return
    fi
    if printf '%s\n' "$msg" | grep -Eiq \
        -e 'could not resolve host' \
        -e 'temporary failure in name resolution' \
        -e 'name or service not known' \
        -e 'network is unreachable' \
        -e 'network is down' \
        -e 'no route to host' \
        -e 'connection timed out' \
        -e 'operation timed out' \
        -e 'timed out' \
        -e 'could not connect' \
        -e 'failed to connect' \
        -e 'connection refused' \
        -e 'connection reset' \
        -e 'tcp connect error' \
        -e 'error trying to connect' \
        -e 'error sending request' \
        -e 'failure when receiving data' \
        -e 'transfer closed' \
        -e 'empty reply from server' \
        -e 'ssl connection' \
        -e 'tls connect' \
        -e 'unable to lock database' \
        -e 'failed to retrieve some files' \
        -e 'failed retrieving file' \
        -e 'resource temporarily unavailable'
    then
        printf '%s\n' transient
        return
    fi
    printf '%s\n' actionable
}

count_updates() {
    local n=0 line
    while IFS= read -r line; do
        [[ "$line" == *" -> "* ]] || continue
        [[ "$line" == *"[ignored]"* ]] && continue
        n=$((n + 1))
    done <<< "$1"
    printf '%s\n' "$n"
}

error_lines() {
    printf '%s\n' "$1" | grep -E '^(error:|thread )' || true
}

brief_error() {
    local msg="$1" brief
    brief=$(printf '%s\n' "$msg" | grep -E '^(error:|thread )' | head -n 3 | tr '\n' ' ' | sed 's/[[:space:]]\+/ /g; s/ $//')
    if [[ -z "$brief" ]]; then
        brief=$(printf '%s\n' "$msg" | sed '/^$/d' | head -n 2 | tr '\n' ' ' | sed 's/[[:space:]]\+/ /g; s/ $//')
    fi
    printf '%s\n' "$brief"
}

log_failure() {
    local source="$1" class="$2" msg="$3" flat
    mkdir -p "$LOG_DIR"
    flat=$(printf '%s' "$msg" | tr '\n' ' ' | sed 's/[[:space:]]\+/ /g; s/^ //; s/ $//')
    if ((${#flat} > 500)); then
        flat="${flat:0:500}..."
    fi
    printf '%s %s %s: %s\n' "$(date -Iseconds)" "$class" "$source" "$flat" >> "$LOG_FILE"
    tail -n "$LOG_KEEP" "$LOG_FILE" > "$LOG_FILE.tmp" && mv "$LOG_FILE.tmp" "$LOG_FILE"
}

read_last() {
    repo_last=""
    aur_last=""
    repo_at=0
    aur_at=0
    [[ -r "$LAST_FILE" ]] || return 0
    local key value
    while IFS='=' read -r key value; do
        case "$key" in
            repo) [[ "$value" =~ ^[0-9]+$ ]] && repo_last=$value ;;
            aur) [[ "$value" =~ ^[0-9]+$ ]] && aur_last=$value ;;
            repo_at) [[ "$value" =~ ^[0-9]+$ ]] && repo_at=$value ;;
            aur_at) [[ "$value" =~ ^[0-9]+$ ]] && aur_at=$value ;;
        esac
    done < "$LAST_FILE"
}

write_last() {
    local tmp="$LAST_FILE.tmp"
    mkdir -p "$LOG_DIR"
    : > "$tmp"
    if [[ -n "$repo_saved" ]]; then
        printf 'repo=%s\nrepo_at=%s\n' "$repo_saved" "$repo_saved_at" >> "$tmp"
    fi
    if [[ -n "$aur_saved" ]]; then
        printf 'aur=%s\naur_at=%s\n' "$aur_saved" "$aur_saved_at" >> "$tmp"
    fi
    mv "$tmp" "$LAST_FILE"
}

fmt_time() {
    if [[ "$1" =~ ^[0-9]+$ ]] && (( $1 > 0 )); then
        date -d "@$1" '+%b %d %H:%M'
    else
        printf '%s\n' "never"
    fi
}

clear_stale_lock() {
    [[ -e "$DB_PATH/db.lck" ]] || return 0
    if command -v fuser >/dev/null 2>&1 && fuser -s "$DB_PATH/db.lck" 2>/dev/null; then
        return 0
    fi
    rm -f "$DB_PATH/db.lck"
}

prepare_db() {
    local dbroot
    dbroot=$(pacman-conf DBPath 2>/dev/null || true)
    dbroot=${dbroot:-/var/lib/pacman/}
    dbroot=${dbroot%/}
    mkdir -p "$DB_PATH"
    if [[ ! -L "$DB_PATH/local" ]]; then
        rm -rf "$DB_PATH/local"
    fi
    ln -sfn "$dbroot/local" "$DB_PATH/local"
    clear_stale_lock
}

# Sets official_count on success. On failure sets official_err and returns 1.
run_official_once() {
    local rc err out errors errfile
    official_err=""
    if ! command -v pacman >/dev/null 2>&1; then
        official_err="pacman is not installed"
        return 1
    fi
    if ! command -v fakeroot >/dev/null 2>&1; then
        official_err="fakeroot is not installed"
        return 1
    fi
    prepare_db || {
        official_err="could not prepare $DB_PATH"
        return 1
    }
    errfile=$(mktemp)
    timeout 30 fakeroot -- pacman -Sy --noconfirm \
        --disable-sandbox-filesystem --dbpath "$DB_PATH" --logfile /dev/null \
        >/dev/null 2>"$errfile"
    rc=$?
    err=$(cat "$errfile")
    rm -f "$errfile"
    clear_stale_lock
    if (( rc == 124 )) && [[ -z "$err" ]]; then
        err="pacman -Sy timed out after 30s"
    fi
    errors=$(error_lines "$err")
    if (( rc != 0 )) || [[ -n "$errors" ]]; then
        official_err=${err:-"pacman -Sy exited $rc"}
        return 1
    fi

    errfile=$(mktemp)
    out=$(pacman -Qu --color never --dbpath "$DB_PATH" 2>"$errfile")
    rc=$?
    err=$(cat "$errfile")
    rm -f "$errfile"
    errors=$(error_lines "$err")
    if [[ -n "$errors" ]] || { (( rc != 0 )) && (( rc != 1 )); }; then
        official_err=${err:-"pacman -Qu exited $rc"}
        return 1
    fi
    official_count=$(count_updates "$out")
    return 0
}

# Sets aur_count on success. On failure sets aur_err and returns 1.
run_aur_once() {
    local rc err out errors errfile
    aur_err=""
    if ! command -v paru >/dev/null 2>&1; then
        aur_err="paru is not installed"
        return 1
    fi
    errfile=$(mktemp)
    out=$(timeout 25 paru -Qua --color never 2>"$errfile")
    rc=$?
    err=$(cat "$errfile")
    rm -f "$errfile"
    if (( rc == 124 )) && [[ -z "$err" ]]; then
        err="paru -Qua timed out after 25s"
    fi
    if printf '%s\n' "$out" | grep -Eq '^(error:|thread )'; then
        err="$out"$'\n'"$err"
        out=""
        rc=1
    fi
    errors=$(error_lines "$err")
    if [[ -n "$errors" ]] || { (( rc != 0 )) && (( rc != 1 )); }; then
        aur_err=${err:-"paru -Qua exited $rc"}
        return 1
    fi
    aur_count=$(count_updates "$out")
    return 0
}

query_with_retry() {
    # $1 is "official" or "aur"
    local which="$1" attempt class runner
    if [[ "$which" == official ]]; then
        runner=run_official_once
    else
        runner=run_aur_once
    fi
    for attempt in 1 2; do
        if "$runner"; then
            if [[ "$which" == official ]]; then
                official_class=ok
            else
                aur_class=ok
            fi
            return 0
        fi
        if [[ "$which" == official ]]; then
            class=$(classify "$official_err")
        else
            class=$(classify "$aur_err")
        fi
        if [[ "$class" == transient && "$attempt" -eq 1 ]]; then
            sleep "$RETRY_SLEEP"
            continue
        fi
        if [[ "$which" == official ]]; then
            official_class=$class
        else
            aur_class=$class
        fi
        local label=$which
        [[ "$label" == official ]] && label=pacman
        log_failure "$label" "$class" "$([[ "$which" == official ]] && printf '%s' "$official_err" || printf '%s' "$aur_err")"
        return 1
    done
}

side_phrase() {
    # $1 label  $2 count  $3 stale(0/1)  $4 epoch
    local label="$1" count="$2" stale="$3" epoch="$4"
    if [[ "$stale" -eq 1 ]]; then
        printf '%s from %s (as of %s)' "$count" "$label" "$(fmt_time "$epoch")"
    else
        printf '%s from %s' "$count" "$label"
    fi
}

render_result() {
    local show_repo="" show_aur="" repo_stale=0 aur_stale=0
    local reasons=() total now
    now=$(date +%s)
    repo_saved=$repo_last
    aur_saved=$aur_last
    repo_saved_at=$repo_at
    aur_saved_at=$aur_at
    out_text=""
    out_tooltip=""
    out_class="ok"

    if [[ "$official_class" == actionable ]]; then
        reasons+=("pacman: $(brief_error "$official_err")")
    fi
    if [[ "$aur_class" == actionable ]]; then
        reasons+=("AUR: $(brief_error "$aur_err")")
    fi
    if ((${#reasons[@]} > 0)); then
        printf '%s\n' err > "$STATE_FILE"
        out_text="pkgs [ Err ]"
        out_class="error"
        out_tooltip=$(printf '%s\n' "Package check needs a fix." "${reasons[@]}" "Log: $LOG_FILE")
        return 0
    fi

    if [[ "$official_class" == ok ]]; then
        show_repo=$official_count
        repo_saved=$official_count
        repo_saved_at=$now
    elif [[ -n "$repo_last" ]]; then
        show_repo=$repo_last
        repo_stale=1
    fi
    if [[ "$aur_class" == ok ]]; then
        show_aur=$aur_count
        aur_saved=$aur_count
        aur_saved_at=$now
    elif [[ -n "$aur_last" ]]; then
        show_aur=$aur_last
        aur_stale=1
    fi

    printf '%s\n' ok > "$STATE_FILE"
    write_last

    if [[ -z "$show_repo" || -z "$show_aur" ]]; then
        # One source has never succeeded. Show the side we do know when it
        # has updates. Otherwise hide the module instead of showing Err.
        local known_label known_count known_note
        if [[ -n "$show_repo" && -z "$show_aur" ]]; then
            known_label="pacman"
            known_count=$show_repo
            known_note="The AUR has not been checked yet."
        elif [[ -z "$show_repo" && -n "$show_aur" ]]; then
            known_label="the AUR"
            known_count=$show_aur
            known_note="Pacman mirrors were unreachable, so official updates are not in this count."
        else
            return 0
        fi
        if (( known_count == 0 )); then
            return 0
        fi
        out_text="pkgs [ $known_count ]"
        out_class="stale"
        out_tooltip="$known_count from $known_label. $known_note"
        return 0
    fi

    total=$((show_repo + show_aur))
    if (( total == 0 )); then
        return 0
    fi
    out_text="pkgs [ $total ]"
    out_tooltip="$(side_phrase pacman "$show_repo" "$repo_stale" "$repo_saved_at"), $(side_phrase "the AUR" "$show_aur" "$aur_stale" "$aur_saved_at")"
    out_class="ok"
    if (( repo_stale || aur_stale )); then
        out_class="stale"
    fi
}

emit() {
    local text="$1" tooltip="$2" class="$3"
    tooltip=$(printf '%s' "$tooltip" | sed -e 's/&/\&amp;/g' -e 's/</\&lt;/g' -e 's/>/\&gt;/g')
    jq -cn --arg text "$text" --arg tooltip "$tooltip" --arg class "$class" \
        '{text: $text, tooltip: $tooltip, class: [$class]}'
}

main() {
    local json now mtime
    exec 9>"$LOCK_FILE"
    flock 9

    if ! command -v jq >/dev/null 2>&1; then
        log_failure jq actionable "jq is not installed"
        printf '%s\n' err > "$STATE_FILE"
        emit "pkgs [ Err ]" "jq is not installed. Log: $LOG_FILE" error
        return 0
    fi

    now=$(date +%s)
    mtime=0
    if [[ -f "$CACHE_FILE" ]]; then
        mtime=$(stat -c %Y "$CACHE_FILE")
    fi
    if [[ -f "$CACHE_FILE" ]] && (( now - mtime < 45 )); then
        cat "$CACHE_FILE"
        return 0
    fi

    official_class=ok
    official_count=0
    official_err=""
    aur_class=ok
    aur_count=0
    aur_err=""
    read_last
    query_with_retry official || true
    query_with_retry aur || true
    render_result
    json=$(emit "$out_text" "$out_tooltip" "$out_class")
    printf '%s\n' "$json" > "$CACHE_FILE"
    printf '%s\n' "$json"
}

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
    main "$@"
fi
