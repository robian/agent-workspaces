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
2. Return to the Mac terminal, press Enter, and supply that password to SSH.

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
./scripts/tart/workspace.sh stop demo
./scripts/tart/workspace.sh start demo
```

`list` discovers local templates and projects by name. Other VMs are ignored.
Use the full template name for `--base`. Both `--name` and `--base` require
`AGENT-WORKSPACES-TEMPLATE-nixos-arm64-` followed by a letter or digit, then letters, digits, dots,
underscores or hyphens. Only clone a stopped, unbooted template.

Use the short project name (`demo`) for project commands. It must start with
a lowercase letter or digit and may also contain hyphens and underscores.
The script adds `agent-workspaces-` to form the Tart name (`agent-workspaces-demo`).

`create` clones the template and boots headlessly with a temporary read-only
`AGENTSEED` ISO containing only the two public keys. The guest imports them
once into `/var/lib/workspace-ssh/keys`. The host removes the seed when Tart
exits. Later starts require no keys or ISO. The VM inherits the template's
hardware settings and guest hostname. Tailscale enrollment and project
checkout are separate.

`create` and `start` wait for TCP port 22 to open. The `TCP/22` column in
`list` reports the same check. This does not verify key import or login.
Use OpenSSH with your own configuration to connect.

```bash
ssh -a agent@"$(tart ip agent-workspaces-demo)"
```

`stop` sends `SIGUSR2` to the project's `tart run` process to request a
graceful guest shutdown without SSH. It waits up to 60 seconds for Tart to
report `stopped`. On timeout it returns an error and never forces a power-off.

If provisioning fails, inspect `~/Library/Logs/agent-workspaces/agent-workspaces-demo.log`.
The clone is retained. A normal restart does not repeat provisioning.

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
| `vm/provisioning/ssh-keys.nix` | SSH key provisioning service and authorized key locations |
| `vm/provisioning/ssh-keys.sh` | Validate and import both public keys from the seed ISO |
| `vm/tart/` | ARM VM boot settings and Disko layout |

Keep local ISOs and keys under the ignored `.local/` directory. When testing
an infrastructure change, commit the configuration used to create the
template so it can be rebuilt from the same revision.
