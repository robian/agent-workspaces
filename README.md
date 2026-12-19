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
set `NIXOS_ISO`. Use `--name agent-base-v2` to override the timestamped name.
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

## First boot of a project VM

Attach a read-only ISO labelled `AGENTSEED` with two distinct Ed25519 public
keys at its root, named `agent.pub` and `root.pub`. Only put public keys on
this ISO. A previous single-key seed will fail.

```bash
tart clone agent-base-v2 agent-test
tart run --disk "$PWD/.local/seed.iso:ro" agent-test
```

Use the template name printed by the build. The clone imports both keys into
`/var/lib/workspace-ssh/keys` once. Later boots need no seed. If key validation
fails, correct the seed and restart the clone with it attached.

Use `agent` for development and `root` for administration. Both SSH logins
require public keys. The agent has no wheel membership, but its access to
rootful Docker grants effective root privileges inside the VM. Keep personal
credentials and SSH private keys off the image.

## Where changes belong

| Path | Responsibility |
| --- | --- |
| `flake.nix`, `flake.lock` | Compose the system and pin stable Nixpkgs, unstable tools and Disko |
| `scripts/tart/build.sh` | Mac-side Tart lifecycle and installer connection |
| `scripts/tart/install.sh` | Live installer build, disk checks and installation |
| `vm/configuration.nix` | Shared users, SSH policy, Docker, Tailscale and development tools |
| `vm/provisioning/ssh-keys.nix` | SSH key provisioning service and authorized key locations |
| `vm/provisioning/ssh-keys.sh` | Validate and import both public keys from the seed ISO |
| `vm/tart/` | ARM VM boot settings and Disko layout |

Keep local ISOs and keys under the ignored `.local/` directory. When testing
an infrastructure change, commit the configuration used to create the
template so it can be rebuilt from the same revision.
