#!/bin/sh
set -eu

# Bootstrap chezmoi before it can supply the agent's mise configuration.
mkdir -p /etc/mise
cat > /etc/mise/config.toml <<'TOML'
[tools]
chezmoi = "2.75.0"
TOML

echo "Synchronising workspace configuration from GitHub..."
runuser -l agent -c 'set -e
export GIT_TERMINAL_PROMPT=0
repo=https://github.com/robian/agent-workspaces.git
checkout="$HOME/.local/share/chezmoi"
mise install --quiet chezmoi
chezmoi=$(mise which chezmoi)

if [ ! -d "$checkout/.git" ]; then
  "$chezmoi" init --no-tty --branch main "$repo"
else
  if [ "$(git -C "$checkout" config --get remote.origin.url)" != "$repo" ] ||
     [ "$(git -C "$checkout" branch --show-current)" != main ]; then
    echo "Expected $checkout to track $repo on main." >&2
    exit 1
  fi
  "$chezmoi" update --no-tty --apply=false
fi

# Without .chezmoiroot, chezmoi would apply the entire repository to $HOME.
if [ "$(cat "$checkout/.chezmoiroot")" != config/chezmoi ]; then
  echo "Expected .chezmoiroot to select config/chezmoi. Check GitHub main." >&2
  exit 1
fi
"$chezmoi" apply --init --no-tty --error-on-conflict --exclude=scripts || {
  echo "Could not apply dotfiles. Check for local edits to these files:" >&2
  "$chezmoi" status >&2
  exit 1
}

echo "Synchronising tools..."
mise install --quiet'

# A new login must find the installed tools through the managed .bashrc.
runuser -l agent -c 'set -e
claude --version >/dev/null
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
