#!/usr/bin/env bash
# Mac host, compatible with Bash 3.2.
set -euo pipefail
source "$(dirname "$0")/names.sh"
umask 077

usage() {
  cat <<'HELP'
Usage: workspace.sh list
       workspace.sh create PROJECT --base TEMPLATE [--generate-keys]
       workspace.sh start PROJECT [--seed]
       workspace.sh stop PROJECT
       workspace.sh ssh PROJECT [--root] [COMMAND ...]

Keys default to ~/.ssh/agent-workspaces/PROJECT/{agent,root} and their .pub files.
Set WORKSPACE_KEY_DIR to use an existing key directory instead.
--generate-keys creates two passphrase-free test keys in a new directory.
--seed retries an incomplete first boot. It cannot replace installed keys.
HELP
}
die() { echo "Error: $*" >&2; exit 1; }

select_project() {
  project=$1
  vm=$project_prefix$project
  [[ "$vm" =~ $project_pattern ]] ||
    die 'Use a lowercase project name starting with a letter or digit.'
  keys=${WORKSPACE_KEY_DIR:-"$HOME/.ssh/agent-workspaces/$project"}
}

vm_state() {
  tart get "$1" --format json | jq -er '.State'
}

login() {
  local user=$1 mode=$2
  local policy=accept-new batch=no
  [[ -f "$keys/$user" ]] || die "Missing identity: $keys/$user"
  shift 2
  if [[ "$mode" == probe ]]; then policy=yes; batch=yes; fi
  ssh -F /dev/null -a -o IdentitiesOnly=yes -o PreferredAuthentications=publickey \
    -o "HostKeyAlias=$vm" -o "StrictHostKeyChecking=$policy" -o ConnectTimeout=3 \
    -o "BatchMode=$batch" -i "$keys/$user" "$user@$ip" "$@"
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

  printf '\nPROJECTS\n%-24s %-12s %-16s %s\n' NAME STATE IP SSH
  while IFS=$'\t' read -r name state; do
    [[ "$name" =~ $project_pattern ]] || continue
    select_project "${name#$project_prefix}"
    ip=-
    status=-
    if [[ "$state" == running ]]; then
      ip=$(tart ip "$vm" 2>/dev/null) || ip=-
      status=unverified
      if [[ "$ip" != - && -f "$keys/agent" ]] &&
         login agent probe true </dev/null >/dev/null 2>&1; then
        status=ready
      fi
    fi
    printf '%-24s %-12s %-16s %s\n' "$project" "$state" "$ip" "$status"
  done <<< "$rows"
}

make_seed() {
  local user type data comment
  mkdir "$work/seed"
  for user in agent root; do
    [[ -f "$keys/$user" && -r "$keys/$user.pub" ]] || die "Missing key pair: $keys/$user"
    read -r type data comment < "$keys/$user.pub"
    [[ "$type" == ssh-ed25519 ]] || die "Expected Ed25519 in $keys/$user.pub"
    printf '%s %s\n' "$type" "$data" > "$work/seed/$user.pub"
    ssh-keygen -lf "$work/seed/$user.pub" >/dev/null
  done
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
  # The detached process owns the temporary seed until Tart releases the disk.
  nohup bash -c '
    work=$1
    shift
    tart run --no-graphics "$@"
    result=$?
    rm -rf "$work"
    exit "$result"
  ' bash "$work" "$@" "$vm" </dev/null >"$log" 2>&1 &
  pid=$!
  trap - EXIT
  for ((i = 0; i < 60; i++)); do
    kill -0 "$pid" 2>/dev/null || die "Tart exited. See $log"
    if ip=$(tart ip "$vm" 2>/dev/null) && nc -z -G 1 "$ip" 22 2>/dev/null; then
      login agent connect true || die "Agent login failed. Check $keys and the seed."
      if [[ "$seed" == yes ]]; then
        login root connect true || die "Root login failed. Check $keys/root."
      fi
      echo "$vm ready at $ip"
      echo "Connect with: $0 ssh $project"
      return
    fi
    sleep 1
  done
  die "SSH did not become ready. Check tart list and $log"
}

action=${1:-help}
case "$action" in
  help|-h|--help) usage; exit 0 ;;
  list|create|start|stop|ssh) ;;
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
seed=no
generate=no
case "$action" in
  create)
    base=
    while (( $# )); do
      case "$1" in
        --base) base=${2:?Supply a template name}; shift 2 ;;
        --generate-keys) generate=yes; shift ;;
        *) die "Unknown argument: $1" ;;
      esac
    done
    [[ "$base" =~ $template_pattern ]] ||
      die "Supply --base with a template name like ${template_prefix}v2."
    [[ $(vm_state "$base") == stopped ]] || die "Expected a stopped template: $base"
    if tart get "$vm" >/dev/null 2>&1; then die "$vm already exists"; fi
    seed=yes
    ;;
  start)
    if [[ ${1:-} == --seed ]]; then seed=yes; shift; fi
    [[ $# == 0 ]] || die "Unknown argument: $1"
    [[ $(vm_state "$vm") == stopped ]] || die "Expected a stopped VM: $vm"
    ;;
  stop)
    [[ $# == 0 ]] || die 'stop takes only a project name'
    exec tart stop "$vm"
    ;;
  ssh)
    user=agent
    if [[ ${1:-} == --root ]]; then user=root; shift; fi
    [[ $(vm_state "$vm") == running ]] || die "Expected a running VM: $vm"
    ip=$(tart ip "$vm")
    login "$user" connect "$@"
    exit 0
    ;;
esac

if [[ "$generate" == yes ]]; then
  mkdir -p "$(dirname "$keys")"
  mkdir "$keys" || die "Use a new directory for generated keys: $keys"
  for user in agent root; do
    ssh-keygen -q -t ed25519 -N '' -C "$user@$vm" -f "$keys/$user"
  done
  echo "Generated test keys in $keys"
fi
[[ -f "$keys/agent" ]] || die "Missing $keys/agent. Set WORKSPACE_KEY_DIR or create with --generate-keys."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
if [[ "$seed" == yes ]]; then
  make_seed
  if [[ "$action" == create ]]; then tart clone "$base" "$vm"; fi
  boot --disk "$work/seed.iso:ro"
else
  boot
fi
