#!/bin/sh
set -eu
mkdir -p /etc/mise
cat > /etc/mise/config.toml.new
mv /etc/mise/config.toml.new /etc/mise/config.toml

# Install as agent from home, outside project-specific mise configurations.
runuser -l agent -c 'set -e
mise install
codex --version
gh --version
nvim --headless +quit'

ssh-keygen -A
systemctl start ssh
systemctl is-active --quiet ssh
ssh-keygen -lf /etc/ssh/ssh_host_ed25519_key.pub
