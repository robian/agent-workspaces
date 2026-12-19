#!/usr/bin/env bash
# Apple Silicon host, macOS Bash 3.2.
set -euo pipefail

usage() {
  cat <<HELP
Usage: scripts/utm/build.sh --bridge INTERFACE [--iso PATH] [--name NAME]

  --bridge INTERFACE  Mac interface for the second adapter (e.g. en0)
  --iso PATH          NixOS minimal ARM64 ISO (or set NIXOS_ISO)
  --name NAME         New stopped template (default: ${prefix}<UTC timestamp>)
  -h, --help          Show this help
HELP
}

die() { echo "Error: $*" >&2; exit 1; }

prefix=AGENT-WORKSPACES-TEMPLATE-nixos-arm64-
name=$prefix$(date -u +%Y%m%dT%H%M%SZ)
iso=${NIXOS_ISO:-}
bridge=
while (( $# )); do
  case "$1" in
    --iso) iso=${2:?--iso requires a path}; shift 2 ;;
    --bridge) bridge=${2:?--bridge requires an interface}; shift 2 ;;
    --name) name=${2:?--name requires a name}; shift 2 ;;
    -h|--help) usage; exit 0 ;;
    *) usage >&2; die "Unknown argument: $1" ;;
  esac
done

[[ -n "$iso" ]] || die 'Supply --iso PATH or set NIXOS_ISO.'
[[ "$iso" = /* ]] || iso="$PWD/$iso"
[[ -f "$iso" && -r "$iso" && -s "$iso" ]] || die "Cannot read ISO: $iso"
[[ "$bridge" =~ ^[a-zA-Z][a-zA-Z0-9]*$ ]] || die 'Supply --bridge INTERFACE (e.g. --bridge en0).'
[[ "$name" =~ ^${prefix}[a-zA-Z0-9][a-zA-Z0-9._-]*$ ]] || die "Expected a name like ${prefix}v2"
ctl=$(command -v utmctl || echo /Applications/UTM.app/Contents/MacOS/utmctl)
[[ -x "$ctl" ]] || die 'Install UTM in /Applications or put utmctl on PATH.'
ifconfig "$bridge" >/dev/null || die "Unknown interface: $bridge"

cd "$(dirname "$0")/../.."
work=$(mktemp -d)
builder=AGENT-WORKSPACES-BUILD-$(date -u +%Y%m%dT%H%M%SZ)-$$
uuid=
cleanup() {
  if [[ -n "$uuid" ]]; then
    echo "Build incomplete. Inspect $builder ($uuid) in UTM." >&2
    "$ctl" stop --request "$uuid" >/dev/null 2>&1 || true
  fi
  rm -f "$work/source.tar" "$work/known_hosts"
  rmdir "$work"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM HUP

COPYFILE_DISABLE=1 tar --no-xattrs -cf "$work/source.tar" \
  flake.nix flake.lock vm/*.nix vm/provisioning/*.nix vm/provisioning/*.sh \
  vm/utm/*.nix scripts/install.sh

template() {
  osascript scripts/utm/template.applescript "$1" "$2" "$name" "$iso" "$bridge"
}

echo "Creating temporary VM $builder"
uuid=$(template create "$builder")
[[ -n "$uuid" ]] || die 'UTM did not return a VM identifier.'
template attach "$uuid"
"$ctl" start "$uuid"
echo '1. In the UTM installer window, run passwd and set a temporary password.'
echo '2. Return here and enter that password at the SSH prompt.'
echo 'Waiting for the shared network address...'
ip=
for ((i = 0; i < 120; i++)); do
  ip=$("$ctl" ip-address "$uuid" 2>/dev/null || true)
  if [[ "$ip" =~ ^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$ ]]; then break; fi
  if (( i == 30 )); then echo 'If the installer is ready, run ip -4 addr in UTM to check networking.'; fi
  sleep 1
done
(( i < 120 )) || die 'UTM could not resolve the installer IPv4 address.'

ssh -F /dev/null -a -T -o IdentityAgent=none -o PubkeyAuthentication=no \
  -o ClearAllForwardings=yes -o ConnectionAttempts=30 -o ConnectTimeout=15 \
  -o StrictHostKeyChecking=accept-new -o UserKnownHostsFile="$work/known_hosts" \
  "nixos@$ip" 'set -e; cd "$(mktemp -d)"; tar -xf -; bash scripts/install.sh agent-utm' \
  < "$work/source.tar"

echo 'Waiting for clean shutdown...'
for ((i = 0; i < 120; i++)); do
  if [[ $("$ctl" status "$uuid") == stopped ]]; then break; fi
  sleep 1
done
(( i < 120 )) || die 'Timed out waiting for shutdown.'
template finish "$uuid"
uuid=
echo "Stopped template ready: $name (shared + bridged on $bridge)"
