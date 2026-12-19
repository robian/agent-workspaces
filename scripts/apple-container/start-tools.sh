#!/bin/sh
set -eu
mkdir -p /etc/mise
cat > /etc/mise/config.toml.new
mv /etc/mise/config.toml.new /etc/mise/config.toml

# Install as agent from home, outside project-specific mise configurations.
runuser -l agent -c 'set -e
mise install --quiet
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
