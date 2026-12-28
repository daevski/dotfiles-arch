#!/bin/bash
# Capture with niri window-rule opacity forced off, then open satty.
# Usage: screenshot.sh region|screen|window

set -euo pipefail

mode=${1:-}

case "$mode" in
  region|screen|window) ;;
  *)
    echo "usage: screenshot.sh region|screen|window" >&2
    exit 2
    ;;
esac

toggled=0
ids=()

load_visible_ids() {
  local active_json id
  ids=()
  active_json=$(niri msg -j workspaces | jq -c '[.[] | select(.is_active) | .id]')
  while read -r id; do
    [[ -n "$id" ]] && ids+=("$id")
  done < <(niri msg -j windows | jq -r --argjson active "$active_json" '
    .[] | select(.workspace_id as $id | $active | index($id) != null) | .id
  ')
}

toggle_ids() {
  local id
  for id in "${ids[@]}"; do
    niri msg action toggle-window-rule-opacity --id "$id" >/dev/null || true
  done
}

restore() {
  if (( toggled )); then
    toggle_ids || true
    toggled=0
  fi
}

opaque() {
  load_visible_ids
  if ((${#ids[@]})); then
    toggle_ids
    toggled=1
  fi
}

tmp=$(mktemp --suffix=.png)

finish() {
  local status=$?
  trap - EXIT
  restore
  rm -f "$tmp"
  exit "$status"
}
trap finish EXIT

wait_png() {
  local i
  for i in $(seq 1 100); do
    if [[ -s "$tmp" ]] && tail -c 24 "$tmp" | grep -aq IEND; then
      return 0
    fi
    sleep 0.05
  done
  echo "screenshot: timed out waiting for the image" >&2
  return 1
}

open_satty() {
  satty --filename "$tmp"
}

case "$mode" in
  region)
    geom=$(slurp) || exit 0
    opaque
    grim -g "$geom" "$tmp"
    restore
    open_satty
    ;;
  screen)
    output=$(niri msg -j focused-output | jq -r '.name')
    opaque
    # Match the old screenshot-screen bind, which included the pointer.
    grim -c -o "$output" "$tmp"
    restore
    open_satty
    ;;
  window)
    focused=$(niri msg -j focused-window | jq -r '.id // empty')
    if [[ -z "$focused" ]]; then
      echo "screenshot: no focused window" >&2
      exit 1
    fi
    ids=("$focused")
    toggle_ids
    toggled=1
    niri msg action screenshot-window --id "$focused" --path "$tmp" --write-to-disk true
    # Pixels are already captured when this returns. Restore before satty opens.
    restore
    wait_png
    open_satty
    ;;
esac
