#!/bin/bash
# Select a WiFi network via rofi and connect via NetworkManager.

WAYBAR_SIGNAL=9
DISCONNECT="Disconnect"

notify() {
    notify-send -a "WiFi" "$@" 2>/dev/null || true
}

refresh_bar() {
    pkill -SIGRTMIN+"$WAYBAR_SIGNAL" waybar 2>/dev/null || true
}

# Split an nmcli terse line into _fields, unescaping \: and \\.
_fields=()
split_nmcli() {
    local line="$1"
    local field="" c
    local escaped=0
    local i
    _fields=()
    for ((i = 0; i < ${#line}; i++)); do
        c="${line:i:1}"
        if ((escaped)); then
            field+="$c"
            escaped=0
        elif [[ "$c" == '\' ]]; then
            escaped=1
        elif [[ "$c" == ':' ]]; then
            _fields+=("$field")
            field=""
        else
            field+="$c"
        fi
    done
    _fields+=("$field")
}

wifi_dev=$(nmcli -t -f DEVICE,TYPE device status 2>/dev/null | awk -F: '$2=="wifi"{print $1; exit}')
if [[ -z "$wifi_dev" ]]; then
    notify "No WiFi device found"
    exit 1
fi

if [[ "$(nmcli -g WIFI radio 2>/dev/null)" != "enabled" ]]; then
    chosen=$(printf 'Enable WiFi\n' | rofi -dmenu -p "WiFi")
    if [[ "$chosen" == "Enable WiFi" ]]; then
        nmcli radio wifi on
        notify "WiFi enabled"
        refresh_bar
    fi
    exit 0
fi

# Refresh the scan in the background; show the cached list so the menu is instant.
nmcli device wifi rescan >/dev/null 2>&1 &

declare -A saved=()
while IFS= read -r cline; do
    [[ -z "$cline" ]] && continue
    split_nmcli "$cline"
    name="${_fields[0]}"
    type="${_fields[1]}"
    [[ "$type" == "802-11-wireless" ]] || continue
    ssid=$(nmcli -g 802-11-wireless.ssid connection show "$name" 2>/dev/null)
    [[ -n "$ssid" ]] && saved["$ssid"]="$name"
done < <(nmcli -t -f NAME,TYPE connection show 2>/dev/null)

list=$(nmcli -t -f IN-USE,SSID,SIGNAL,SECURITY device wifi list --rescan no 2>/dev/null)
if [[ -z "$list" ]]; then
    nmcli device wifi rescan >/dev/null 2>&1
    list=$(nmcli -t -f IN-USE,SSID,SIGNAL,SECURITY device wifi list --rescan no 2>/dev/null)
fi

declare -A ssid_of=()
declare -A security_of=()
menu=""
current_ssid=""
connected=0

while IFS= read -r wline; do
    [[ -z "$wline" ]] && continue
    split_nmcli "$wline"
    in_use="${_fields[0]}"
    ssid="${_fields[1]}"
    signal="${_fields[2]}"
    security="${_fields[3]}"
    [[ -z "$ssid" ]] && continue

    sec_disp="$security"
    [[ "$security" == "--" || -z "$security" ]] && sec_disp="open"

    if [[ "$in_use" == "*" || "$in_use" == "yes" ]]; then
        current_ssid="$ssid"
        connected=1
        display=$(printf '* %s (%s%%) %s' "$ssid" "$signal" "$sec_disp")
    else
        display=$(printf '  %s (%s%%) %s' "$ssid" "$signal" "$sec_disp")
    fi

    # Keep the first (strongest) row if an SSID appears more than once.
    [[ -n "${ssid_of[$display]:-}" ]] && continue
    ssid_of["$display"]="$ssid"
    security_of["$display"]="$security"
    menu+="$display"$'\n'
done <<< "$list"

if ((connected)); then
    menu+="$DISCONNECT"$'\n'
fi

if [[ -z "$menu" ]]; then
    notify "No WiFi networks found"
    exit 1
fi

chosen=$(printf '%s' "$menu" | rofi -dmenu -p "WiFi")
[[ -z "$chosen" ]] && exit 0

if [[ "$chosen" == "$DISCONNECT" ]]; then
    if nmcli device disconnect "$wifi_dev"; then
        notify "Disconnected"
    else
        notify -u critical "Failed to disconnect"
    fi
    refresh_bar
    exit 0
fi

ssid="${ssid_of[$chosen]:-}"
security="${security_of[$chosen]:-}"
[[ -n "$ssid" ]] || exit 0

if [[ "$ssid" == "$current_ssid" ]]; then
    exit 0
fi

is_open=0
[[ "$security" == "--" || -z "$security" ]] && is_open=1

ask_password() {
    rofi -dmenu -password -p "Password for $ssid"
}

do_connect() {
    notify "Connecting to $ssid…"
    if [[ -n "${saved[$ssid]:-}" ]]; then
        nmcli -w 25 connection up "${saved[$ssid]}"
    elif ((is_open)); then
        nmcli -w 25 device wifi connect "$ssid"
    else
        nmcli -w 25 device wifi connect "$ssid" password "$1"
    fi
}

if [[ -z "${saved[$ssid]:-}" && "$security" == *802.1X* ]]; then
    notify "Enterprise network" "Configure $ssid in nmtui"
    alacritty --title nmtui -e nmtui-connect
    refresh_bar
    exit 0
fi

password=""
if [[ -z "${saved[$ssid]:-}" ]] && ! ((is_open)); then
    password=$(ask_password)
    [[ -z "$password" ]] && exit 0
fi

if do_connect "$password"; then
    notify "Connected to $ssid"
    refresh_bar
    exit 0
fi

# Saved profile may have a stale secret — prompt and retry once.
if [[ -n "${saved[$ssid]:-}" ]] && ! ((is_open)); then
    password=$(ask_password)
    if [[ -n "$password" ]] && nmcli -w 25 device wifi connect "$ssid" password "$password"; then
        notify "Connected to $ssid"
        refresh_bar
        exit 0
    fi
fi

notify -u critical "Failed to connect to $ssid"
refresh_bar
