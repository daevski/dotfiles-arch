#!/bin/sh
# Open a clicked image in imv, plus sibling images in the same folder.
# Stock imv-dir passes the whole directory, so camera .avi files join the
# playlist and imv blocks in disk I/O trying to decode them as images.

set -eu

is_image() {
  name=${1##*/}
  ext=${name##*.}
  [ "$ext" != "$name" ] || return 1
  case $(printf '%s' "$ext" | tr '[:upper:]' '[:lower:]') in
    jpg|jpeg|png|gif|webp|tif|tiff|bmp|svg|heif|heic|avif|jxl|qoi|ff|farbfeld)
      return 0
      ;;
    *)
      return 1
      ;;
  esac
}

if [ $# -eq 0 ]; then
  exec imv
fi

if [ $# -eq 1 ] && [ -f "$1" ]; then
  target=$(realpath -- "$1")
  dir=$(dirname -- "$target")
  set --
  for f in "$dir"/*; do
    [ -f "$f" ] || continue
    is_image "$f" || continue
    set -- "$@" "$f"
  done
  if [ $# -eq 0 ]; then
    exec imv "$target"
  fi
  exec imv -n "$target" "$@"
fi

if [ $# -eq 1 ] && [ -d "$1" ]; then
  dir=$(realpath -- "$1")
  set --
  for f in "$dir"/*; do
    [ -f "$f" ] || continue
    is_image "$f" || continue
    set -- "$@" "$f"
  done
  if [ $# -eq 0 ]; then
    echo "imv-dir: no images in $dir" >&2
    exit 1
  fi
  exec imv "$@"
fi

{
  for f in "$@"; do
    if [ -f "$f" ] && is_image "$f"; then
      printf '%s\0' "$(realpath -- "$f")"
    elif [ -d "$f" ]; then
      dir=$(realpath -- "$f")
      for g in "$dir"/*; do
        [ -f "$g" ] || continue
        is_image "$g" || continue
        printf '%s\0' "$g"
      done
    fi
  done
} | xargs -0 -r imv
