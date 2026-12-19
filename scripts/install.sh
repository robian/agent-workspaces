#!/usr/bin/env bash
# Guest side only. Invoked from the root of the uploaded source tree.
set -euo pipefail

die() { echo "Installer: $*" >&2; exit 1; }

[[ $(id -un) == nixos && $(uname -m) == aarch64 ]] ||
  die 'Expected the NixOS ARM64 live installer.'
[[ $(findmnt -rn -M /iso -o FSTYPE) == iso9660 ]] ||
  die 'Expected the installer ISO mounted at /iso.'
sudo -n true

export NIX_CONFIG='experimental-features = nix-command flakes'
config=.#nixosConfigurations.${1:-agent-base}.config

# Check the actual locked Disko definition, not just the shell's device name.
target=$(nix eval --no-update-lock-file --raw "$config.disko.devices.disk" \
  --apply 'disks: if builtins.attrNames disks == [ "main" ] then disks.main.device else abort "Expected one disk"')
[[ "$target" == /dev/vda ]] || die "Unexpected Disko target: $target"

echo "Building system and disk provisioning script"
nix build --no-update-lock-file "$config.system.build.toplevel"
nix build --no-update-lock-file "$config.system.build.diskoScript" -o result-disko

# Only accept a blank, unmounted, single disk in the new VM.
[[ $(lsblk -nr -o TYPE "$target") == disk ]] || die "Expected a blank $target"
signatures=$(sudo -n wipefs --noheadings --output TYPE "$target")
mounts=$(lsblk -nr -o MOUNTPOINTS "$target")
[[ -z "$signatures" && -z "$mounts" ]] || die "Refusing to overwrite $target"

echo "Provisioning $target"
sudo -n ./result-disko
[[ $(findmnt -rn -M /mnt -o SOURCE) == /dev/vda2 ]] || die 'Unexpected root mount'
[[ $(findmnt -rn -M /mnt/boot -o SOURCE) == /dev/vda1 ]] || die 'Unexpected EFI mount'

echo 'Installing the built system'
sudo -n nixos-install --system "$(readlink -f result)" --no-root-passwd --no-channel-copy
# Let SSH return a successful exit status before tearing down networking.
sudo -n systemd-run --on-active=5s "$(command -v systemctl)" poweroff
