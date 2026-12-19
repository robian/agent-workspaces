# Agent workspaces

Build a reusable NixOS development VM on Apple Silicon. The Mac runs Tart.
The official NixOS live installer builds and installs the system inside a new VM.
No Nix installation on macOS is required.

## Build a stopped template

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

## Manage project VMs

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
Use the full template name for `--base`. Both `--name` and `--base` require
`AGENT-WORKSPACES-TEMPLATE-nixos-arm64-` followed by a letter or digit, then letters, digits, dots,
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
| `flake.nix`, `flake.lock` | Compose the system and pin stable Nixpkgs, unstable tools and Disko |
| `scripts/tart/build.sh` | Mac-side Tart lifecycle and installer connection |
| `scripts/tart/workspace.sh` | Mac-side project VM lifecycle, seed generation and port checks |
| `scripts/tart/names.sh` | Shared template and project naming conventions |
| `scripts/tart/install.sh` | Live installer build, disk checks and installation |
| `vm/configuration.nix` | Shared users, SSH policy, Docker, Tailscale and development tools |
| `vm/provisioning/seed.sh` | Mount the read-only seed for a provisioning service |
| `vm/provisioning/hostname.nix`, `hostname.sh` | Persist and apply the workspace hostname before networking starts |
| `vm/provisioning/ssh-keys.nix` | SSH key provisioning service and authorized key locations |
| `vm/provisioning/ssh-keys.sh` | Validate and import both public keys from the seed ISO |
| `vm/tart/` | ARM VM boot settings, Disko layout and provisioning shutdown |

Keep local ISOs and keys under the ignored `.local/` directory. When testing
an infrastructure change, commit the configuration used to create the
template so it can be rebuilt from the same revision.
