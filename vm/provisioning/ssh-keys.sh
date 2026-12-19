#!/usr/bin/env bash
set -euo pipefail

source "$SEED_HELPER"
state=/var/lib/workspace-ssh

# Publish the pair atomically so a failed import can be retried.
staging=$(mktemp -d "$state/staging.XXXXXX")
chmod 0755 "$staging"

for user in agent root; do
  key="$seed/$user.pub"
  if [ ! -f "$key" ] || [ -L "$key" ]; then
    echo "Missing or invalid $user.pub" >&2
    exit 1
  fi

  read -r keytype keydata _ < "$key"
  if [ "$keytype" != ssh-ed25519 ]; then
    echo "Expected an Ed25519 public key for $user" >&2
    exit 1
  fi

  printf '%s %s\n' "$keytype" "$keydata" > "$staging/$user"
  ssh-keygen -lf "$staging/$user"
  chmod 0644 "$staging/$user"
done

if cmp -s "$staging/agent" "$staging/root"; then
  echo "Agent and root require different SSH keys" >&2
  exit 1
fi

mv -T "$staging" "$state/keys"
