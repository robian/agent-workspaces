#!/usr/bin/env bash
set -euo pipefail

file=/etc/hostname
if [[ ! -s "$file" ]]; then
  source "$SEED_HELPER"
  file=$seed/hostname
fi

[[ -f "$file" && ! -L "$file" ]] || { echo "Invalid hostname file: $file" >&2; exit 1; }
name=$(cat "$file")
if [[ ! "$name" =~ ^[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?$ ]]; then
  echo "Invalid workspace hostname in $file" >&2
  exit 1
fi

if [[ "$file" != /etc/hostname ]]; then
  tmp=$(mktemp /etc/hostname.XXXXXX)
  printf '%s\n' "$name" > "$tmp"
  chmod 0644 "$tmp"
  mv -T "$tmp" /etc/hostname
fi
hostname "$name"
