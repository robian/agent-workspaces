#!/usr/bin/env bash
# Mac host, compatible with Bash 3.2.
set -euo pipefail
source "$(dirname "$0")/names.sh"
umask 077

usage() {
  cat <<'HELP'
Usage: workspace.sh COMMAND [OPTIONS]

  list            List templates and workspaces.
  create PROJECT  Provision a new workspace and leave it stopped.
  start PROJECT   Boot a provisioned workspace without the seed.
  stop PROJECT    Gracefully shut down a running workspace.

Required options for create:
  --base TEMPLATE    Name of a stopped template
  --agent-key PATH   Ed25519 public key file for agent
  --root-key PATH    Separate Ed25519 public key file for root

Run start after create. Only start waits for TCP port 22.
HELP
}
die() { echo "Error: $*" >&2; exit 1; }

select_project() {
  project=$1
  vm=$project_prefix$project
  [[ "$vm" =~ $project_pattern ]] ||
    die 'Use a lowercase project name starting with a letter or digit.'
}

vm_state() {
  tart get "$1" --format json | jq -er '.State'
}

stop_project() {
  local state pid pattern deadline
  state=$(vm_state "$vm") || die "Cannot determine state of $vm"
  case "$state" in
    stopped) echo "$vm is already stopped"; return ;;
    running) ;;
    *) die "Cannot request shutdown of $vm while $state" ;;
  esac

  # Include workspaces still running with a seed from an earlier release.
  pattern="^(/[^[:space:]]*/)?tart run --no-graphics( --disk .*/seed[.]iso:ro)? $vm$"
  pid=$(pgrep -u "$(id -u)" -f "$pattern") || die "Cannot find the Tart process for $vm"
  [[ "$pid" =~ ^[1-9][0-9]*$ ]] || die "Ambiguous Tart process for $vm"

  echo "Requesting graceful shutdown of $vm"
  kill -USR2 "$pid" || die "Failed to request shutdown of $vm"
  deadline=$((SECONDS + 60))
  while true; do
    state=$(vm_state "$vm") || die "Cannot verify shutdown of $vm"
    if [[ "$state" == stopped ]]; then
      echo "$vm stopped"
      return
    fi
    (( SECONDS < deadline )) || die "Timed out waiting for $vm to stop. No forced shutdown attempted."
    sleep 1
  done
}

ssh_port_open() {
  nc -z -G 1 "$1" 22 2>/dev/null
}

list_workspaces() {
  local rows name state status
  rows=$(tart list --source local --format json |
    jq -r '.[] | [.Name,.State] | @tsv')
  printf 'TEMPLATES\n%-56s %s\n' NAME STATE
  while IFS=$'\t' read -r name state; do
    [[ "$name" =~ $workspace_template_pattern ]] || continue
    printf '%-56s %s\n' "$name" "$state"
  done <<< "$rows"

  printf '\nPROJECTS\n%-24s %-12s %-16s %s\n' NAME STATE IP 'TCP/22'
  while IFS=$'\t' read -r name state; do
    [[ "$name" =~ $project_pattern ]] || continue
    select_project "${name#"$project_prefix"}"
    ip=-
    status=-
    if [[ "$state" == running ]]; then
      if ip=$(tart ip "$vm" 2>/dev/null); then
        if ssh_port_open "$ip"; then status=open; else status=unreachable; fi
      else
        ip=-
      fi
    fi
    printf '%-24s %-12s %-16s %s\n' "$project" "$state" "$ip" "$status"
  done <<< "$rows"
}

stage_key() {
  local path=$1 output=$2 type data comment
  [[ -f "$path" && -r "$path" ]] || die "Cannot read public key: $path"
  read -r type data comment < "$path" || [[ -n "$data" ]] || die "Empty public key: $path"
  [[ "$type" == ssh-ed25519 ]] || die "Expected an Ed25519 public key: $path"
  printf '%s %s\n' "$type" "$data" > "$output"
  ssh-keygen -lf "$output" >/dev/null || die "Invalid public key: $path"
}

make_seed() {
  mkdir "$work/seed"
  printf '%s\n' "$project" > "$work/seed/hostname"
  stage_key "$agent_key" "$work/seed/agent.pub"
  stage_key "$root_key" "$work/seed/root.pub"
  if cmp -s "$work/seed/agent.pub" "$work/seed/root.pub"; then
    die 'Agent and root require distinct keys.'
  fi
  hdiutil makehybrid -quiet -iso -joliet -default-volume-name AGENTSEED \
    -o "$work/seed.iso" "$work/seed"
}

cleanup_create() {
  if [[ -n "$pid" ]] && kill -0 "$pid" 2>/dev/null; then
    echo "Requesting graceful shutdown of $clone" >&2
    kill -USR2 "$pid" 2>/dev/null || true
  fi
  if [[ -n "$clone" ]]; then
    echo "Unpublished VM retained: $clone (log: $log)" >&2
  fi
  rm -rf "$work"
}

provision() {
  # Publish only a verified, stopped VM under the project name.
  work=$(mktemp -d)
  pid=
  clone=
  trap cleanup_create EXIT
  trap 'exit 130' INT
  trap 'exit 143' TERM HUP
  make_seed
  mkdir "$work/status"
  local temp="${builder_prefix}provision-${work##*/}"
  tart clone "$base" "$temp"
  clone=$temp
  echo "Provisioning $vm (log: $log)"
  nohup tart run --no-graphics --disk "$work/seed.iso:ro" \
    --dir "$work/status:tag=workspace-status" "$clone" </dev/null >"$log" 2>&1 &
  pid=$!
  local deadline=$((SECONDS + 90))
  while kill -0 "$pid" 2>/dev/null; do
    (( SECONDS < deadline )) || die "Provisioning timed out. Check that the template supports automatic shutdown."
    sleep 1
  done
  wait "$pid" || die "Tart exited with an error during provisioning."
  pid=
  [[ -f "$work/status/verified" ]] || die "Guest did not confirm the hostname and both SSH keys."
  [[ $(vm_state "$clone") == stopped ]] || die "Cannot confirm shutdown of $clone"
  tart rename "$clone" "$vm"
  clone=
  echo "Provisioned $vm (stopped). Start it with: $0 start $project"
}

start_project() {
  local pid
  echo "Starting $vm (log: $log)"
  nohup tart run --no-graphics "$vm" </dev/null >"$log" 2>&1 &
  pid=$!
  for ((i = 0; i < 60; i++)); do
    kill -0 "$pid" 2>/dev/null || die "Tart exited. See $log"
    if ip=$(tart ip "$vm" 2>/dev/null) && ssh_port_open "$ip"; then
      echo "$vm at $ip (TCP port 22 open)"
      return
    fi
    sleep 1
  done
  die "TCP port 22 did not open. Check tart list and $log"
}

action=${1:-help}
case "$action" in
  help|-h|--help) usage; exit 0 ;;
  list|create|start|stop) ;;
  *) usage >&2; exit 1 ;;
esac
for tool in tart jq; do command -v "$tool" >/dev/null || die "Missing command: $tool"; done
shift
if [[ "$action" == list ]]; then
  [[ $# == 0 ]] || die 'list takes no arguments'
  list_workspaces
  exit 0
fi
select_project "${1:?Supply a project name}"
shift
log="$HOME/Library/Logs/agent-workspaces/$vm.log"
case "$action" in
  create)
    [[ "$project" =~ ^[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?$ ]] ||
      die 'Use 1-63 lowercase letters, digits or hyphens, with no leading or trailing hyphen.'
    base=
    agent_key=
    root_key=
    while (( $# )); do
      case "$1" in
        --base) base=${2:?Supply a template name}; shift 2 ;;
        --agent-key) agent_key=${2:?Supply the agent public key path}; shift 2 ;;
        --root-key) root_key=${2:?Supply the root public key path}; shift 2 ;;
        *) die "Unknown argument: $1" ;;
      esac
    done
    [[ "$base" =~ $workspace_template_pattern ]] ||
      die "Supply --base with a template name from workspace.sh list."
    [[ -n "$agent_key" && -n "$root_key" ]] || die 'Supply both --agent-key and --root-key.'
    [[ $(vm_state "$base") == stopped ]] || die "Expected a stopped template: $base"
    if tart get "$vm" >/dev/null 2>&1; then die "$vm already exists"; fi
    mkdir -p "$(dirname "$log")"
    provision
    ;;
  start)
    [[ $# == 0 ]] || die "Unknown argument: $1"
    [[ $(vm_state "$vm") == stopped ]] || die "Expected a stopped VM: $vm"
    mkdir -p "$(dirname "$log")"
    start_project
    ;;
  stop)
    [[ $# == 0 ]] || die 'stop takes only a project name'
    stop_project
    ;;
esac
