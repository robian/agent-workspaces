#!/bin/sh
set -eu
# /run is a fresh tmpfs on every start.
mkdir /run/agent-workspaces
tar --no-same-owner -xf - -C /run/agent-workspaces
chmod -R a+rX /run/agent-workspaces/chezmoi
install -Dm644 /run/agent-workspaces/mise.toml /etc/mise/config.toml

# Install as agent from home, outside project-specific mise configurations.
echo "Synchronising tools..."
runuser -l agent -c 'mise install --quiet'

echo "Applying workspace dotfiles..."
runuser -l agent -c '
  source_dir=/run/agent-workspaces/chezmoi
  mise exec -- chezmoi --source "$source_dir" apply --no-tty --error-on-conflict --exclude=scripts || {
    echo "Could not apply dotfiles. Check for local edits to these files:" >&2
    mise exec -- chezmoi --source "$source_dir" status >&2
    exit 1
  }'

# A new login must find the installed tools through the managed .bashrc.
runuser -l agent -c 'set -e
codex --version >/dev/null
gh --version >/dev/null
nvim --headless +quit'

host_key=/etc/ssh/ssh_host_ed25519_key
generated=false
if [ ! -f "$host_key" ]; then
  if [ -n "${WORKSPACE_AGENT_PUBLIC_KEY:-}" ]; then
    printf '%s\n' "$WORKSPACE_AGENT_PUBLIC_KEY" | runuser -u agent -- sh -ec '
      umask 077
      mkdir -p ~/.ssh
      cat > ~/.ssh/authorized_keys
    '
  fi
  generated=true
fi
ssh-keygen -A >/dev/null
systemctl start ssh
systemctl is-active --quiet ssh
if [ "$generated" = true ]; then
  ssh-keygen -lf "$host_key.pub"
fi
