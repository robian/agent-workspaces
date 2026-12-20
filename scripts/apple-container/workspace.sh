#!/usr/bin/env bash
# Apple Silicon, macOS Bash 3.2.
set -euo pipefail

image=local/agent-workspaces:debian
prefix=agent-workspaces-
label=agent-workspaces.managed=true

usage() {
  cat <<'HELP'
Usage: workspace.sh COMMAND

  build                                     Build the local Debian ARM64 image.
  create PROJECT [--agent-key PATH] [--cpus N] [--memory NG]
  Create a stopped workspace (4 CPUs, 8G). Supply one OpenSSH public key for agent.
  start PROJECT                             Boot a stopped workspace with mise, SSH and an optional SOCKS tunnel.
  stop PROJECT                              Close the managed tunnel and allow 60 seconds for shutdown.
  list                                      Show all workspaces and compare their image digests.

Use a lowercase project name with letters, digits and internal hyphens.
To opt in to SOCKS, set DynamicForward for PROJECT-socks in ~/.ssh/config.
Authentication is manual. A running Tailscale daemon may still need login.
HELP
}

die() { echo "Error: $*" >&2; exit 1; }

workspaces() {
  container list --all --label "$label" --format json
}

list_workspaces() {
  local tagged
  # The local tag may have been deleted while workspaces still exist.
  tagged=$(container image inspect "$image" 2>/dev/null |
    jq -er '.[0].configuration.descriptor.digest // empty') || tagged=""

  workspaces | jq -r --arg prefix "$prefix" --arg tagged "$tagged" '
    ["PROJECT", "STATE", "DIGEST", "CURRENT", "IP"],
    (sort_by(.configuration.id)[] |
      .configuration.image.descriptor.digest as $digest |
      [
        (.configuration.id | ltrimstr($prefix)),
        .status.state,
        (($digest // "-") | split(":") | last | .[:12]),
        (if $tagged == "" or $digest == null then "unknown"
         elif $digest == $tagged then "yes" else "no" end),
        ((.status.networks[0].ipv4Address // "-") | split("/")[0])
      ])
    | @tsv
  ' | column -t
}

state() {
  workspaces | jq -r --arg name "$name" '.[] | select(.id == $name) | .status.state'
}

create_workspace() {
  local cpus=4 memory=8G key_file="" public_key
  while (( $# )); do
    case "$1" in
      --agent-key) key_file=${2:?Supply a public key path}; shift 2 ;;
      --cpus) cpus=${2:?Supply a CPU count}; shift 2 ;;
      --memory) memory=${2:?Supply memory in GiB, e.g. 8G}; shift 2 ;;
      *) die "Unknown option: $1" ;;
    esac
  done
  [[ "$cpus" =~ ^[1-9][0-9]*$ ]] || die 'Supply a positive CPU count.'
  [[ "$memory" =~ ^[1-9][0-9]*G$ ]] || die 'Supply memory in whole GiB, e.g. 8G.'
  if [[ -n "$key_file" ]]; then
    [[ -f "$key_file" && -r "$key_file" ]] || die "Cannot read public key: $key_file"
    # Strip the comment and reject private keys, options and multiple keys.
    public_key=$(awk 'NF { print $1, $2 }' < "$key_file")
    [[ "$public_key" != *$'\n'* && "$public_key" =~ ^(ssh-|ecdsa-|sk-) ]] ||
      die 'Expected one OpenSSH public key.'
    ssh-keygen -lf - <<< "$public_key" >/dev/null 2>&1 ||
      die 'Expected one OpenSSH public key.'
    set -- --env "WORKSPACE_AGENT_PUBLIC_KEY=$public_key"
  fi
  container image inspect "$image" >/dev/null || die 'Build the local image first.'

  # Docker needs writable kernel paths inside the guest. Keep the Mac home
  # directory, SSH agent and host sockets out of this VM.
  container create --name "$name" --label "$label" "$@" \
    --cpus "$cpus" --memory "$memory" \
    --cap-add ALL --masked-path NONE --read-only-path NONE --tmpfs /run \
    "$image"
  echo "Created $name (stopped). Start it with: $0 start $project"
}

wait_ready() {
  # exec can work before PID 1 has opened its system bus.
  if ! container exec "$name" timeout 60 sh -ec '
    until [ -S /run/systemd/private ]; do sleep 0.2; done
    if ! systemctl is-system-running --wait --quiet; then
      systemctl --failed --no-pager
      exit 1
    fi
    systemctl is-active --quiet tailscaled
    systemctl is-active --quiet docker
    runuser -u agent -- docker info >/dev/null
  '; then
    die "Workspace not ready. Inspect with: container logs $name"
  fi
}

wait_for_dns() {
  local host=$1 expected actual previous="" deadline remaining
  expected=$(workspaces | jq -er --arg name "$name" '
    .[] | select(.id == $name) | (.status.networks[0].ipv4Address // "")
    | split("/")[0] | select(length > 0)
  ') || die "Cannot determine the current IPv4 address of $name. Check $0 list, then stop and start $project."
  [[ "$host" == "$expected" ]] && return 0
  command -v dscacheutil >/dev/null || die "Cannot check macOS DNS without dscacheutil."

  # Apple Container can have the new address while macOS still serves the old one.
  deadline=$((SECONDS + 30))
  while (( (remaining = deadline - SECONDS) > 0 )); do
    # Bound even a stalled lookup. A blank line means no IPv4 answer yet.
    read -r -t "$remaining" actual < <(
      exec 2>/dev/null
      dscacheutil -q host -a name "$host" |
        awk '$1 == "ip_address:" {printf "%s ", $2} END {print ""}'
    ) || break
    [[ "$actual" == "$expected" ]] && return 0
    actual=${actual:-unresolved}
    if [[ "$actual" != "$previous" ]]; then
      echo "Waiting for DNS for $host (expected $expected, got $actual)..."
      previous=$actual
    fi
    sleep 0.25
  done
  die "DNS timeout after 30 seconds for $host (expected $expected, got ${previous:-no response}). The workspace is running. Check DNS, then stop and start $project."
}

start_tunnel() {
  local settings forwards host proxy_command
  # Let OpenSSH resolve Host patterns and Include files without connecting.
  settings=$(ssh -G -T "$tunnel_host") ||
    die "Cannot read SSH settings for $tunnel_host. Fix the settings, then stop and start $project."
  forwards=$(awk '$1 == "dynamicforward" {print $2}' <<< "$settings")
  if [[ -z "$forwards" ]]; then
    echo "Skipping SOCKS tunnel (no DynamicForward configured for $tunnel_host)."
    return 0
  fi

  # ProxyCommand handles the connection and may bypass the macOS resolver.
  proxy_command=$(awk '$1 == "proxycommand" {print tolower($2)}' <<< "$settings")
  if [[ -z "$proxy_command" || "$proxy_command" == none ]]; then
    host=$(awk '$1 == "hostname" {print $2}' <<< "$settings")
    [[ -n "$host" ]] || die "Cannot determine HostName for $tunnel_host."
    wait_for_dns "$host"
  fi
  if [[ -S "$tunnel_socket" ]] && ssh -S "$tunnel_socket" -O check "$tunnel_host" >/dev/null 2>&1; then
    echo "SOCKS tunnel already running for $tunnel_host."
    return 0
  fi
  echo "Starting SOCKS tunnel for $tunnel_host on $forwards..."
  # A dedicated master keeps ordinary SSH sessions independent. Auto lets
  # OpenSSH recover a stale socket after an interrupted tunnel.
  ssh -a -fN -S "$tunnel_socket" -o ControlMaster=auto -o ControlPersist=no \
    -o ConnectTimeout=5 -o ExitOnForwardFailure=yes "$tunnel_host" ||
    die "SOCKS tunnel failed. The workspace is running. Fix the SSH error, then stop and start $project."
}

stop_tunnel() {
  local message
  # The alias may have been removed since start. Only target our own master.
  if [[ ! -S "$tunnel_socket" ]]; then
    echo "No managed SOCKS tunnel to stop for $tunnel_host."
    return 0
  fi
  echo "Stopping SOCKS tunnel for $tunnel_host..."
  if ! message=$(ssh -S "$tunnel_socket" -O exit "$tunnel_host" 2>&1); then
    echo "Warning: could not close the SOCKS tunnel for $tunnel_host. $message" >&2
  fi
}

stop_workspace() {
  echo "Stopping $name..."
  stop_tunnel
  container stop --time 60 "$name" >/dev/null
  echo "Stopped."
}

start_workspace() {
  local dir config setup
  dir=$(dirname "$0")
  config="$dir/../../images/apple-container/mise.toml"
  setup=$(cat "$dir/start-tools.sh")
  echo "Starting $name..."
  container start "$name" >/dev/null
  wait_ready
  if container exec "$name" test -x /usr/local/bin/mise; then
    echo "Synchronising tools..."
    # Send the current startup script as an argument and the config over stdin.
    if ! container exec -i "$name" sh -ec "$setup" < "$config"; then
      stop_workspace
      die "Tool setup or SSH failed. Fix the error and retry start."
    fi
    start_tunnel
  else
    echo "Legacy workspace. Skipping mise, SSH and the SOCKS tunnel." >&2
  fi
  echo "Ready."
}

case "${1:-}" in
  -h|--help|help|'') usage; exit 0 ;;
  build|create|start|stop|list) action=$1; shift ;;
  *) usage >&2; exit 1 ;;
esac
command -v container >/dev/null || die 'Install Apple Container and run container system start.'
case "$action" in
  build)
    (( $# == 0 )) || die 'build takes no arguments.'
    cd "$(dirname "$0")/../../images/apple-container"
    exec container build --tag "$image" .
    ;;
  list)
    (( $# == 0 )) || die 'list takes no arguments.'
    command -v jq >/dev/null || die 'Install jq to inspect workspace state.'
    list_workspaces
    exit 0
    ;;
esac

project=${1:-}
name=$prefix$project
[[ "$project" =~ ^[a-z0-9]([a-z0-9-]*[a-z0-9])?$ && ${#name} -le 63 ]] ||
  die 'Use 1–46 lowercase letters, digits or internal hyphens for PROJECT.'
shift
if [[ "$action" == create ]]; then
  create_workspace "$@"
  exit 0
fi
(( $# == 0 )) || die "$action takes only a project name."
command -v jq >/dev/null || die 'Install jq to inspect workspace state.'
tunnel_host=$project-socks
tunnel_socket=$HOME/.ssh/$name.ctl
current=$(state)
case "$action:$current" in
  start:stopped) start_workspace ;;
  start:running) die "$name is already running. Run $0 stop $project before starting it again." ;;
  stop:running) stop_workspace ;;
  stop:stopped) stop_tunnel; echo "$name is already stopped." ;;
  *:) die "No managed workspace named $project. See $0 list." ;;
  *) die "Cannot $action $project while its state is $current." ;;
esac
