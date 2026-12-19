#!/usr/bin/env bash
# Host side. Compatible with macOS Bash 3.2.
set -euo pipefail
source "$(dirname "$0")/names.sh"

usage() {
  cat <<HELP
Usage: scripts/tart/build.sh [--iso PATH] [--name NAME]

  --iso PATH   Official NixOS minimal ARM64 ISO (or set NIXOS_ISO)
  --name NAME  New stopped template (default: ${template_prefix}<UTC timestamp>)
  -h, --help   Show this help
HELP
}

die() { echo "Error: $*" >&2; exit 1; }

iso=${NIXOS_ISO:-}
name=${template_prefix}$(date -u +%Y%m%dT%H%M%SZ)
while (( $# )); do
  case "$1" in
    --iso)  iso=${2:?--iso requires a path}; shift 2 ;;
    --name) name=${2:?--name requires a name}; shift 2 ;;
    -h|--help) usage; exit 0 ;;
    *) usage >&2; die "Unknown argument: $1" ;;
  esac
done

[[ -n "$iso" ]] || die 'Supply --iso PATH or set NIXOS_ISO.'
[[ "$iso" = /* ]] || iso="$PWD/$iso"
[[ -f "$iso" && -r "$iso" && -s "$iso" ]] || die "Cannot read ISO: $iso"
[[ "$iso" != *:* ]] || die "Tart disk paths cannot contain a colon."
[[ "$name" =~ $template_pattern ]] || die "Expected a template name like ${template_prefix}v2"
for tool in tart ssh tar; do
  command -v "$tool" >/dev/null || die "Missing command: $tool"
done
if tart get "$name" >/dev/null 2>&1; then
  die "VM already exists: $name. Choose another --name."
fi

cd "$(dirname "$0")/../.."
work=$(mktemp -d)
builder="${builder_prefix}$(date -u +%Y%m%dT%H%M%SZ)-$$"
created=false
pid=

cleanup() {
  if [[ "$created" == true ]]; then
    if [[ -n "$pid" ]] && kill -0 "$pid" 2>/dev/null; then
      tart stop "$builder" || true
    fi
    echo "Unpublished VM retained. To discard: tart delete $builder" >&2
  fi
  rm -f "$work/source.tar" "$work/known_hosts"
  rmdir "$work"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM HUP

# Snapshot working files before boot. Never send .local, .git, or the ISO.
COPYFILE_DISABLE=1 tar --no-xattrs -cf "$work/source.tar" \
  flake.nix flake.lock vm/*.nix vm/provisioning/*.nix vm/provisioning/*.sh \
  vm/tart/*.nix scripts/tart/install.sh

echo "Creating temporary VM $builder"
tart create --linux --disk-size 40 "$builder"
created=true
tart set "$builder" --memory 8192
tart run --disk "$iso:ro" "$builder" </dev/null &
pid=$!

echo 'In the Tart window, run passwd as nixos and set a temporary password.'
echo 'Back on the Mac, wait for the SSH password prompt before entering it again.'
# Suppress echo in case someone types the password at the pause.
read -rs -p 'Do not type your password here. Just press Enter to start SSH.' pause_input
unset pause_input
printf '\n'
kill -0 "$pid" 2>/dev/null || die 'The installer VM exited.'
ip=$(tart ip --wait 60 "$builder")
[[ -n "$ip" ]] || die "No IP address for $builder"

# Use only the temporary installer password, never the developer's SSH agent.
ssh -F /dev/null -a -T -o IdentityAgent=none -o PubkeyAuthentication=no \
  -o ClearAllForwardings=yes -o ConnectTimeout=15 \
  -o StrictHostKeyChecking=accept-new -o UserKnownHostsFile="$work/known_hosts" \
  "nixos@$ip" 'set -e; cd "$(mktemp -d)"; tar -xf -; bash scripts/tart/install.sh' \
  < "$work/source.tar"

echo "Waiting for clean shutdown..."
for ((i = 0; i < 120; i++)); do
  if ! kill -0 "$pid" 2>/dev/null; then break; fi
  sleep 1
done
if kill -0 "$pid" 2>/dev/null; then die 'Timed out waiting for shutdown.'; fi
wait "$pid"
pid=
tart rename "$builder" "$name"
created=false
echo "Stopped template ready: $name"
