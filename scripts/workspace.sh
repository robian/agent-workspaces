#!/usr/bin/env bash
# Apple Silicon, macOS Bash 3.2.
set -euo pipefail

image=local/agent-workspaces:debian
prefix=ws-
label=agent-workspaces.managed=true

usage() {
  cat <<'HELP'
Usage: workspace.sh COMMAND

  build                                     Build the Debian ARM64 image and stop BuildKit only if this build started it.
  create PROJECT [--agent-key PATH] [--cpus N] [--memory NG]
  Create ws-PROJECT (stopped, 4 CPUs, 8G) with DNS alias PROJECT.vm.internal.
  Supply one OpenSSH public key for agent to connect with ssh PROJECT.vm.
  start PROJECT                             Boot a stopped workspace, sync from GitHub, then start SSH.
  stop PROJECT                              Allow 60 seconds for shutdown.
  list                                      Show all workspaces and compare their image digests.

Use 1–60 lowercase letters, digits or internal hyphens for PROJECT.
Authentication is manual. A running Tailscale daemon may still need login.
HELP
}

die() { echo "Error: $*" >&2; exit 1; }

stop_buildkit() {
  local builder
  # A build can fail before Apple Container starts the builder.
  if ! builder=$(container builder status --quiet); then
    echo "Warning: could not check BuildKit after the build." >&2
  elif [[ "$builder" == buildkit ]]; then
    echo "Stopping BuildKit..." >&2
    container builder stop || echo "Warning: could not stop BuildKit." >&2
  fi
}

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
      select(.configuration.id | startswith($prefix)) |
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
    --network "default,mtu=1500,alias=$project.vm.internal" \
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

stop_workspace() {
  echo "Stopping $name..."
  container stop --time 60 "$name" >/dev/null
  echo "Stopped."
}

start_workspace() {
  local setup
  setup=$(cat "$(dirname "$0")/start-tools.sh")
  echo "Starting $name..."
  container start "$name" >/dev/null
  wait_ready
  if ! container exec "$name" sh -ec "$setup"; then
    stop_workspace
    die "Workspace configuration or SSH failed. Fix the error and retry start."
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
    cd "$(dirname "$0")/../image"
    # BuildKit is shared. Only arrange cleanup if it was stopped or absent.
    if ! builder=$(container builder status --quiet); then
      echo "Warning: could not check BuildKit. Skipping builder cleanup." >&2
    elif [[ -z "$builder" ]]; then
      trap stop_buildkit EXIT
    fi
    container build --tag "$image" .
    exit 0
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
  die 'Use 1–60 lowercase letters, digits or internal hyphens for PROJECT.'
shift
if [[ "$action" == create ]]; then
  create_workspace "$@"
  exit 0
fi
(( $# == 0 )) || die "$action takes only a project name."
command -v jq >/dev/null || die 'Install jq to inspect workspace state.'
current=$(state)
case "$action:$current" in
  start:stopped) start_workspace ;;
  start:running) die "$name is already running. Run $0 stop $project before starting it again." ;;
  stop:running) stop_workspace ;;
  stop:stopped) echo "$name is already stopped." ;;
  *:) die "No managed workspace named $project. See $0 list." ;;
  *) die "Cannot $action $project while its state is $current." ;;
esac
