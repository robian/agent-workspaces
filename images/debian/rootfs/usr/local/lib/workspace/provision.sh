#!/bin/bash
set -euo pipefail
cd /usr/local/lib/workspace
bash hostname.sh
ssh-keygen -A
bash ssh-keys.sh

# shellcheck source=vm/provisioning/seed.sh
source "$SEED_HELPER"
cmp "$seed/hostname" /etc/hostname
cmp "$seed/hostname" /proc/sys/kernel/hostname
for user in agent root; do
  cmp "$seed/$user.pub" "/var/lib/workspace-ssh/keys/$user"
done

mkdir -p /run/sshd
/usr/sbin/sshd -t

# Tart waits for this acknowledgement before publishing a clone.
# UTM can provision from just the removable ISO.
status=$(mktemp -d)
if mount -t virtiofs -o nosuid,nodev,noexec workspace-status "$status"; then
  touch "$status/verified"
  umount "$status"
else
  echo 'No workspace-status share mounted. Provisioned without host acknowledgement.'
fi
rmdir "$status"
