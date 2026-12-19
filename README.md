# Agent workspaces

Build a reusable ARM64 development VM for Apple Silicon. Choose Debian slim
or NixOS. Both use the same Tart workspace commands and first-boot seed.
UTM template support is experimental.

## Build a Debian slim disk

Run this from the checkout on a Docker Buildx host that supports
`linux/arm64`. A native ARM64 Linux VM works. The build needs no installer
ISO, interactive login, privileged container or host disk mounts.

```bash
./scripts/debian/build.sh
```

The Dockerfile installs a Debian 13 kernel, systemd, OpenSSH, Docker with
Compose and Buildx, Git, GitHub CLI, Codex and Tailscale. Sign in to services
on each workspace after provisioning. The base image and downloaded tools
are pinned. Debian packages follow the trixie repositories on fresh builds,
so rebuilding later can change the kernel and system packages.

The disk stage uses `systemd-repart` offline to create a sparse 40 GiB GPT
disk with an EFI system partition and an ext4 root. It exports a sparse tar
archive, which the script extracts to `.local/debian-arm64.raw`. Pass a new
output path to keep multiple builds. Existing files are never overwritten.
Use `du -h` to see allocated storage.

If building remotely, transfer the disk to a new path on the Mac. Replace
`builder` and the checkout path as needed. Sparse tar skips empty regions
both in transit and on extraction.

```bash
mkdir -p .local
ssh builder 'cd agent-workspaces/.local && tar -Scf - debian-arm64.raw' | tar -xSf - -C .local
```

Import the unbooted disk into **one** of the Mac hypervisors.

```bash
./scripts/debian/import.sh tart .local/debian-arm64.raw
# Or for UTM with shared networking and a second, bridged adapter
./scripts/debian/import.sh utm .local/debian-arm64.raw --bridge en0
```

Leave the template stopped. For Tart, use its printed name as `--base`
in [Manage Tart project VMs](#manage-tart-project-vms). For UTM, clone
the template manually and attach a Joliet ISO labelled `AGENTSEED` to
the clone for its first boot. Include `hostname` (one line), `agent.pub`
and `root.pub` (distinct Ed25519 public keys, without comments, each with
a trailing newline). Remove the ISO after automatic shutdown. Verify both
SSH logins on the next boot. UTM has no host-side provisioning check.

## Build a stopped NixOS Tart template

The official NixOS live installer builds and installs the system inside a
new VM. No Nix installation on macOS is required.

Install Tart and download the [NixOS minimal ARM64 ISO](https://nixos.org/download/).
Use a trusted local network for the installer. The script accepts the temporary
VM's SSH host key on first use and disables SSH agent forwarding.

```bash
./scripts/tart/build.sh --iso "$HOME/Downloads/nixos.iso"
```

The path can be absolute or relative to your current directory. Alternatively,
set `NIXOS_ISO`. Use `--name AGENT-WORKSPACES-TEMPLATE-nixos-arm64-v2` to override the timestamped name.
Existing VMs are never overwritten.

1. In the Tart window, wait for the installer shell. Run `passwd` as `nixos`
   and set a temporary password.
2. Return to the Mac terminal and enter that password at the SSH prompt.
   The script connects automatically while you set the password.

The script creates an 8 GiB VM with a 40 GB virtual disk. It transfers the
working tree's Nix configuration, lockfile and guest installer only. It builds
the locked system and Disko script, checks for a blank disk, installs, and
waits for shutdown before naming the template. On failure it prints the
temporary VM name for inspection or deletion.

**Clone the stopped template before booting it.** Each clone needs its own
first boot to initialize its identity. The installer password belongs only to
the live environment.

## Build a stopped NixOS UTM template (experimental)

Use UTM 5.0.9 on Apple Silicon. Open UTM once and allow the terminal to
control it when macOS asks. The script finds `utmctl` on PATH or in
`/Applications/UTM.app`. Choose a bridge interface from
`networksetup -listallhardwareports`.

```bash
./scripts/utm/build.sh --iso .local/nixos.iso --bridge en0
```

The builder uses Apple Virtualization, 8 GiB RAM, a 40 GiB disk and shared
networking. The script enables the keyboard in the new builder's
`config.plist` and asks UTM to reload it. Run `passwd` in the installer
window, then enter that temporary password at the Mac's SSH prompt.
The script waits for UTM to discover the shared IPv4 address via ARP.

After installation and shutdown, the script removes the ISO and display,
keeps shared networking first and adds the bridge. The bridge connects
future clones directly to the LAN. Use it on trusted networks. UTM records
the host interface name, so check it if moving the VM to another Mac.

Leave the template stopped. The Tart workspace command does not manage
UTM clones. If a build fails, inspect the temporary VM in UTM before
deleting it or retrying under a new name.

## Manage Tart project VMs

Install `jq` on the Mac alongside Tart. Use the template name printed by
the build and paths to two distinct Ed25519 public keys.

```bash
./scripts/tart/workspace.sh list
./scripts/tart/workspace.sh create demo \
  --base AGENT-WORKSPACES-TEMPLATE-nixos-arm64-v2 \
  --agent-key ~/.ssh/agent.pub \
  --root-key ~/.ssh/admin.pub
./scripts/tart/workspace.sh start demo
```

`list` discovers local templates and projects by name. Other VMs are ignored.
Use the full template name for `--base`. Tart accepts
`AGENT-WORKSPACES-TEMPLATE-nixos-arm64-` or
`AGENT-WORKSPACES-TEMPLATE-debian-arm64-` followed by a letter or digit, then letters, digits, dots,
underscores or hyphens. Only clone a stopped, unbooted template.

The short project name becomes the guest hostname. For example, `demo`
creates the Tart VM `agent-workspaces-demo` with hostname `demo`. Use 1–63
lowercase letters, digits or hyphens, beginning and ending with a letter
or digit. Choose a unique name for each workspace on your tailnet.

`create` leaves the workspace **stopped**. It boots a temporary clone with
a read-only `AGENTSEED` ISO containing the hostname and both public keys.
The guest checks the running hostname, `/etc/hostname` and both files under
`/var/lib/workspace-ssh/keys` against the seed. It records success in an
empty temporary directory shared by the Mac and requests a systemd power-off.
The host waits for Tart to exit, checks the confirmation and stopped state,
then names the clone and removes the temporary files.

Use `start` for every working session, including the first. It boots without
the seed or shared directory and waits for TCP port 22. The `TCP/22` column
in `list` reports the same check. Neither command authenticates over SSH.
Tailscale enrollment and project checkout are separate. Renaming a VM in
Tart does not change its guest hostname.

Connect with OpenSSH, then stop the workspace after logging out.

```bash
ssh -a agent@"$(tart ip agent-workspaces-demo)"
./scripts/tart/workspace.sh stop demo
```

`stop` sends `SIGUSR2` to the project's `tart run` process to request a
graceful guest shutdown without SSH. It waits up to 60 seconds for Tart to
report `stopped`. On timeout it returns an error and never forces a power-off.

If provisioning fails, inspect `~/Library/Logs/agent-workspaces/agent-workspaces-demo.log`.
Any unpublished clone is retained under the temporary name printed by
`create` and is visible in `tart list`. After 90 seconds, `create` requests
a graceful stop and exits with an error. Check the VM state before cleanup.

Use `agent` for development and `root` for administration. Both SSH logins
require public keys. The agent has no wheel membership, but its access to
rootful Docker grants effective root privileges inside the VM. Keep personal
credentials and SSH private keys off the image.

## Where changes belong

| Path | Responsibility |
| --- | --- |
| `images/debian/` | Debian Dockerfile, guest files, disk assembly and partition definitions |
| `scripts/debian/` | Build a raw disk and import it into Tart or UTM |
| `flake.nix`, `flake.lock` | Compose the system and pin stable Nixpkgs, unstable tools and Disko |
| `scripts/tart/build.sh` | Mac-side Tart lifecycle and installer connection |
| `scripts/tart/workspace.sh` | Mac-side project VM lifecycle, seed generation and port checks |
| `scripts/tart/names.sh` | Shared template and project naming conventions |
| `scripts/install.sh` | Live installer build, disk checks and installation |
| `vm/configuration.nix` | Shared users, SSH policy, Docker, Tailscale and development tools |
| `vm/provisioning/seed.sh` | Mount the read-only seed for a provisioning service |
| `vm/provisioning/hostname.nix`, `hostname.sh` | Persist and apply the workspace hostname before networking starts |
| `vm/provisioning/ssh-keys.nix` | SSH key provisioning service and authorized key locations |
| `vm/provisioning/ssh-keys.sh` | Validate and import both public keys from the seed ISO |
| `scripts/utm/build.sh`, `template.applescript` | Experimental Mac-side UTM template builder |
| `vm/boot.nix`, `vm/disk.nix` | Shared ARM VM boot settings and Disko layout |
| `vm/tart/` | Tart networking and provisioning shutdown |
| `vm/utm/` | UTM guest settings |

Keep local ISOs and keys under the ignored `.local/` directory. When testing
an infrastructure change, commit the configuration used to create the
template so it can be rebuilt from the same revision.
