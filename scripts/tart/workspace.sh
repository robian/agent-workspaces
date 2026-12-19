#!/usr/bin/env bash
# Mac host, compatible with Bash 3.2.
set -euo pipefail
source "$(dirname "$0")/names.sh"
umask 077

usage() {
  cat <<'HELP'
Usage: workspace.sh COMMAND [OPTIONS]

  list            List templates and workspaces.
  create PROJECT  Create and start a new workspace. It stays running.
  start PROJECT   Start an existing stopped workspace.
  stop PROJECT    Gracefully shut down a running workspace.

Required options for create:
  --base TEMPLATE    Name of a stopped template
  --agent-key PATH   Ed25519 public key file for agent
  --root-key PATH    Separate Ed25519 public key file for root

create and start wait for TCP port 22 to open. Neither checks SSH login.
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

  # Match both boot commands, excluding the seed cleanup shell and other VMs.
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
    [[ "$name" =~ $template_pattern ]] || continue
    printf '%-56s %s\n' "$name" "$state"
  done <<< "$rows"

  printf '\nPROJECTS\n%-24s %-12s %-16s %s\n' NAME STATE IP 'TCP/22'
  while IFS=$'\t' read -r name state; do
    [[ "$name" =~ $project_pattern ]] || continue
    select_project "${name#$project_prefix}"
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

boot() {
  local log pid
  log="$HOME/Library/Logs/agent-workspaces/$vm.log"
  mkdir -p "$(dirname "$log")"
  echo "Starting $vm (log: $log)"
  if [[ "$action" == create ]]; then
    # Keep the temporary seed until Tart releases the disk.
    nohup bash -c '
      tart run --no-graphics --disk "$1/seed.iso:ro" "$2"
      result=$?
      rm -rf "$1"
      exit "$result"
    ' bash "$work" "$vm" </dev/null >"$log" 2>&1 &
    pid=$!
    trap - EXIT
  else
    nohup tart run --no-graphics "$vm" </dev/null >"$log" 2>&1 &
    pid=$!
  fi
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
    [[ "$base" =~ $template_pattern ]] ||
      die "Supply --base with a template name like ${template_prefix}v2."
    [[ -n "$agent_key" && -n "$root_key" ]] || die 'Supply both --agent-key and --root-key.'
    [[ $(vm_state "$base") == stopped ]] || die "Expected a stopped template: $base"
    if tart get "$vm" >/dev/null 2>&1; then die "$vm already exists"; fi
    work=$(mktemp -d)
    trap 'rm -rf "$work"' EXIT
    make_seed
    tart clone "$base" "$vm"
    boot
    ;;
  start)
    [[ $# == 0 ]] || die "Unknown argument: $1"
    [[ $(vm_state "$vm") == stopped ]] || die "Expected a stopped VM: $vm"
    boot
    ;;
  stop)
    [[ $# == 0 ]] || die 'stop takes only a project name'
    stop_project
    ;;
esac
