#!/bin/bash
# Runs in the disk stage. Keep all builder identity out of the guest.
set -euo pipefail
rm -f /tree/etc/{hostname,machine-id,resolv.conf} /tree/var/lib/dbus/machine-id \
  /tree/var/lib/systemd/random-seed /tree/usr/sbin/policy-rc.d
: >/tree/etc/machine-id
printf "127.0.0.1 localhost\n::1 localhost ip6-localhost ip6-loopback\n" >/tree/etc/hosts
# Debian ships Ghostty under its short terminal name.
ln -s ../g/ghostty /tree/usr/share/terminfo/x/xterm-ghostty
ln -s /etc/machine-id /tree/var/lib/dbus/machine-id
ln -s /run/systemd/resolve/stub-resolv.conf /tree/etc/resolv.conf
echo 'LABEL=workspace / ext4 defaults 0 1' >/tree/etc/fstab

# Use the standard ARM64 fallback path so no firmware variables are needed.
mkdir -p /esp/EFI/BOOT /esp/loader/entries
cp /tree/usr/lib/systemd/boot/efi/systemd-bootaa64.efi /esp/EFI/BOOT/BOOTAA64.EFI
mv /tree/boot/vmlinuz-* /esp/linux
mv /tree/boot/initrd.img-* /esp/initrd
cat >/esp/loader/entries/workspace.conf <<'ENTRY'
title Debian workspace
linux /linux
initrd /initrd
options root=LABEL=workspace rw console=tty0 console=ttyAMA0
ENTRY

systemd-repart --offline=yes --sector-size=512 --empty=create --size=40G \
  --dry-run=no --definitions=/defs /debian.raw
# BuildKit's local exporter would otherwise expand every hole into zeros.
tar --sparse -cf /debian.tar debian.raw
rm /debian.raw
