#!/usr/bin/env bash
# Apple Silicon, macOS Bash 3.2.
set -euo pipefail

name=workspace-relay
image=docker.io/tailscale/tailscale:v1.106.6
port=40000
endpoint=127.0.0.1:$port

usage() {
  cat <<'HELP'
Usage: relay.sh COMMAND

  create    Create a stopped Tailscale peer relay with persistent local state.
  start     Start the existing relay without changing its configuration.
  setup     Sign in and configure the running relay once, then tag it in Tailscale.
  status    Show container state, Tailscale identity and relay sessions.
  stop      Stop the relay without logging out or stopping workspaces.
  destroy   Delete the stopped relay and its local Tailscale identity.

The Mac publishes UDP 40000 on loopback. See README.md for the tailnet grant.
HELP
}

die() { echo "Error: $*" >&2; exit 1; }

# Also recognize a relay created manually with the same image and entrypoint.
# Refuse to operate on an unrelated container that happens to share our name.
relay_state() {
  container list --all --format json | jq -r --arg name "$name" '
    .[] | select(.configuration.id == $name) |
    if (.configuration.image.reference | startswith("docker.io/tailscale/tailscale:"))
       and .configuration.initProcess.executable == "/usr/local/bin/tailscaled"
       and (.configuration.initProcess.arguments | index("--statedir=/var/lib/tailscale"))
    then .status.state
    else error("Refusing to manage an unrelated container named " + $name)
    end'
}

tailscale_cli() {
  container exec "$name" tailscale "$@"
}

start_relay() {
  echo "Starting $name..."
  container start "$name" >/dev/null
  # The container can be running before the local Tailscale API responds.
  local deadline=$((SECONDS + 30)) backend
  until backend=$(tailscale_cli status --json 2>/dev/null | jq -er '.BackendState // empty'); do
    (( SECONDS < deadline )) || die "Tailscale did not respond. Inspect with: container logs $name"
    sleep 0.5
  done
  echo "Started $name (Tailscale: $backend)."
  if [[ "$backend" == NeedsLogin ]]; then
    echo "For initial setup, run: $0 setup"
  fi
}

setup_relay() {
  tailscale_cli up --hostname="$name" --accept-dns=false
  tailscale_cli set --relay-server-port="$port" --relay-server-static-endpoints="$endpoint"
  echo "Configured $name. Assign tag:workspace-relay in Tailscale Machines."
}

relay_status() {
  echo "$name: ${current:-not created}"
  [[ "$current" == running ]] || return 0
  tailscale_cli status --json | jq -r '
    "Tailscale: \(.BackendState)",
    "Addresses: " + ((.TailscaleIPs // []) | join(", ")),
    "Tags: " + ((.Self.Tags // []) | join(", "))'
  tailscale_cli debug prefs | jq -r '
    "Static endpoints: " + ((.RelayServerStaticEndpoints // []) | join(", "))'
  tailscale_cli debug peer-relay-sessions
}

case "${1:-}" in
  -h|--help|help|'') usage; exit 0 ;;
  create|start|setup|status|stop|destroy) action=$1 ;;
  *) usage >&2; exit 1 ;;
esac
(( $# == 1 )) || die "$action takes no arguments."
command -v container >/dev/null || die 'Install Apple Container and run container system start.'
command -v jq >/dev/null || die 'Install jq to inspect relay state.'

current=$(relay_state)
case "$action:$current" in
  status:*) relay_status ;;
  create:)
    container create --name "$name" --cpus 1 --memory 512M \
      --publish "$endpoint:$port/udp" --entrypoint /usr/local/bin/tailscaled \
      "$image" --tun=userspace-networking --statedir=/var/lib/tailscale >/dev/null
    echo "Created $name (stopped). Start it with: $0 start"
    ;;
  create:*) die "$name already exists. See $0 status." ;;
  *:) die "$name does not exist. Run $0 create first." ;;
  start:stopped) start_relay ;;
  start:running) die "$name is already running." ;;
  setup:running) setup_relay ;;
  setup:stopped) die "Run $0 start before setup." ;;
  stop:running)
    echo "Stopping $name..."
    container stop "$name" >/dev/null
    echo "Stopped."
    ;;
  stop:stopped) echo "$name is already stopped." ;;
  destroy:running) die "Run $0 stop before destroying $name." ;;
  destroy:stopped)
    container delete "$name" >/dev/null
    echo "Deleted $name and its local state. Remove the old device in Tailscale Machines."
    ;;
  *) die "Cannot $action $name while its state is $current." ;;
esac
