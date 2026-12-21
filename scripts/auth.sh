#!/usr/bin/env bash
set -euo pipefail

usage() {
  echo 'Usage: auth.sh {codex|claude|gh} PROJECT'
}

case "${1:-}" in
  -h|--help|help) usage; exit 0 ;;
esac
(( $# == 2 )) || { usage >&2; exit 1; }
project=$2
if [[ ! "$project" =~ ^[a-z0-9]([a-z0-9-]*[a-z0-9])?$ || ${#project} -gt 60 ]]; then
  echo 'Error: Use 1–60 lowercase letters, digits or internal hyphens for PROJECT.' >&2
  exit 1
fi

ssh_args=(-a -t -S none)
case "$1" in
  codex)
    # Reserve both localhost addresses so a busy port fails before login.
    ssh_args+=(-o ExitOnForwardFailure=yes
      -L 127.0.0.1:1455:localhost:1455 -L '[::1]:1455:localhost:1455')
    login='codex login'
    ;;
  claude) login='claude auth login' ;;
  gh) login='gh auth login --hostname github.com --git-protocol https' ;;
  *) usage >&2; exit 1 ;;
esac

exec ssh "${ssh_args[@]}" "$project.vm" "$login"
