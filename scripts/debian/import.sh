#!/usr/bin/env bash
# Import an unbooted raw disk on Apple Silicon.
set -euo pipefail

usage() {
  echo "Usage: $0 tart DISK.raw | utm DISK.raw --bridge INTERFACE"
}
case "${1:-}" in
  -h|--help) usage; exit 0 ;;
  tart) [[ $# == 2 ]] || { usage >&2; exit 1; } ;;
  utm) [[ $# == 4 && $3 == --bridge && $4 =~ ^[a-zA-Z][a-zA-Z0-9]*$ ]] ||
         { usage >&2; exit 1; } ;;
  *) usage >&2; exit 1 ;;
esac
disk=$2
[[ "$disk" == /* ]] || disk="$PWD/$disk"
if [[ ! -f "$disk" || -L "$disk" || ! -r "$disk" || ! -s "$disk" ]]; then
  echo "Supply a readable raw disk file: $disk" >&2
  exit 1
fi

cd "$(dirname "$0")/.."
source ./tart/names.sh
stamp=$(date -u +%Y%m%dT%H%M%SZ)
name=$debian_template_prefix$stamp
if [[ $1 == tart ]]; then
  builder=$builder_prefix$stamp-$$
  if tart get "$name" >/dev/null 2>&1; then
    echo "Template already exists: $name" >&2
    exit 1
  fi
  tart create --linux --disk-size 40 "$builder"
  trap 'echo "Import incomplete. Inspect $builder in Tart." >&2' EXIT
  tart set "$builder" --memory 8192 --disk "$disk"
  tart rename "$builder" "$name"
  trap - EXIT
else
  ifconfig "$4" >/dev/null
  osascript ./utm/template.applescript import "$name" "$name" "$disk" "$4"
fi
echo "Stopped template ready: $name"
