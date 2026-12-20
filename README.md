# Agent workspaces

## Apple Container on Debian slim

On Apple Silicon with macOS 26, install Apple Container (target version
1.8.0) and `jq`. Run these commands from the repository root. Substitute
your public key path or omit `--agent-key` for console access only.

```bash
container system start
./scripts/apple-container/workspace.sh build
./scripts/apple-container/workspace.sh create demo --agent-key .local/keys/agent.pub
./scripts/apple-container/workspace.sh start demo
./scripts/apple-container/workspace.sh list
```

`build` uses only `images/apple-container/` and tags the local ARM64 image
`local/agent-workspaces:debian`. The Dockerfile pins the Debian 13 slim base,
Docker packages, mise and Tailscale. Other Debian packages
follow trixie updates. Rebuilding the image leaves existing workspaces alone.
To test a change, build again and create a second workspace under a new name.

`create` leaves the workspace stopped. It defaults to 4 CPUs and 8 GiB.
Override them at creation with `create demo --cpus 2 --memory 4G`.
Use a project name of up to 46 lowercase letters, digits and internal
hyphens. The container name is `agent-workspaces-<project>`.
`list` shows running and stopped workspaces with the first 12 characters
of their image digest. `CURRENT` compares the full digest against the local
`local/agent-workspaces:debian` tag. It shows `unknown` if either digest is
unavailable. Updating tools through mise leaves the image digest unchanged.

`start` waits up to 60 seconds for systemd, Docker access as `agent` and
the Tailscale service. It then copies `images/apple-container/mise.toml` to
`/etc/mise/config.toml`, installs missing tools as `agent` and starts SSH.
The Mac sends `scripts/apple-container/start-tools.sh` on each cold start,
so changes to that script take effect without an image rebuild.
The first start needs internet access. If the workspace is already running,
`start` exits with an error and leaves the workspace and SSH tunnel untouched.
Older images without mise keep their original tools.

To update Codex, GitHub CLI or Neovim, edit the version in `mise.toml` and
use `workspace.sh stop demo` followed by `workspace.sh start demo`.
Use the script for startup so tool installation and SSH setup run.
Stop/start preserves the writable filesystem, including credentials.
Deleting the workspace removes that state.

For diagnostics, run `container exec agent-workspaces-demo systemctl --failed`
and `container exec agent-workspaces-demo journalctl -b --no-pager`.

### Connect and authenticate

SSH accepts public keys for `agent` only. The optional `--agent-key` flag
stores a single OpenSSH public key without its comment in the container
environment. The private key stays on the Mac. The first start installs the
public key before generating SSH host keys. Normal restarts preserve edits
to `authorized_keys`.

Set `WORKSPACE_IP` to the IP shown by `list`. Compare the
ED25519 fingerprint with the one printed by `start` when it generates the key.
To check it later, run
`container exec agent-workspaces-demo ssh-keygen -lf /etc/ssh/ssh_host_ed25519_key.pub`.
Use the same SSH host in Codex Desktop with agent forwarding disabled.

```bash
ssh -a -o IdentitiesOnly=yes -i .local/keys/agent agent@"$WORKSPACE_IP"
```

Alternatively open a shell directly from the Mac.

```bash
container exec -it agent-workspaces-demo runuser -l agent
```

Inside the workspace, verify Docker and sign in when needed. For GitHub,
paste a fine-grained machine account token scoped to this project and choose
HTTPS for Git. Keep credentials out of the image.

```bash
docker compose version
docker run --rm hello-world
gh auth login --hostname github.com --git-protocol https
codex login --device-auth
```

Desktop launches Codex over SSH. No remote-control daemon is required.

For Tailscale previews, run the following from the Mac once per workspace.
Choose a unique tailnet hostname. The operator setting lets `agent` manage
Tailscale Serve.

```bash
container exec -it agent-workspaces-demo tailscale up --hostname=demo --operator=agent
```

The Mac may reach local previews through a DERP relay on shared networking.
No Mac home directory, SSH agent or host Docker socket is shared. The
workspace uses elevated Linux capabilities for systemd and nested Docker.
Treat access to the Docker group as root access inside the workspace.

### Optional SOCKS tunnel for browser previews

When the Mac can SSH directly into a workspace, the browser can use that
connection to reach the workspace's Tailscale Serve URLs. This keeps the
same HTTPS hostname and ports even when Tailscale would take a relay path.

On the Mac, put both aliases and the `ProxyCommand` in the same block in
`~/.ssh/config`. Keep `DynamicForward` separate so regular SSH and Codex
Desktop sessions leave the port alone. This example uses Apple Container
DNS with the `.internal` domain.

```sshconfig
Host demo demo-socks
    HostName agent-workspaces-demo.internal
    User agent
    IdentityFile ~/.ssh/agent-workspaces
    IdentitiesOnly yes
    ForwardAgent no
    ProxyCommand /usr/bin/nc -n "$(/usr/bin/dig +short @127.0.0.1 -p 2053 %h A)" %p

Host demo-socks
    DynamicForward 127.0.0.1:10880
    ExitOnForwardFailure yes
```

Replace `demo` with the project name and adjust the hostname and key path.
Choose a distinct loopback port per workspace. Configure the browser's
proxy rules to send just that workspace's preview hostname to SOCKS5 on
that port. The script leaves browser and macOS settings alone.

Close any manual tunnel using that port. If the workspace is running, stop
it first with `./scripts/apple-container/workspace.sh stop demo`.
Then run `./scripts/apple-container/workspace.sh start demo`.
`start` reads the effective SSH settings for `demo-socks` with `ssh -G`.
Without a `DynamicForward`, it skips the DNS check and tunnel.

After a restart, macOS can cache the old IP or a failed lookup. The example
uses `dig` to ask Apple Container directly for the current IPv4 address.
`nc` opens the connection and SSH verifies the host key against `HostName`.

With an active `ProxyCommand`, `start` skips the macOS DNS wait. Otherwise,
it waits up to 30 seconds for macOS to resolve `HostName` to the IPv4
address shown by `list`. Both paths use `ConnectTimeout=5` for the tunnel.
You may be prompted to verify the host key or unlock your private key.

With the tunnel enabled, `start` prints `Ready.` only once the tunnel is
running. A DNS timeout or tunnel failure leaves the workspace running
and returns an error. Check the hostname and SSH settings, then stop and
start the workspace. No image rebuild or workspace recreation is needed.

`stop` closes the tunnel through its dedicated OpenSSH control socket
(`~/.ssh/agent-workspaces-demo.ctl`) before shutting down the workspace.
To change the port or disable the tunnel, stop the workspace, edit the
`demo-socks` block, then start again.

### Stop and resume

```bash
./scripts/apple-container/workspace.sh stop demo
./scripts/apple-container/workspace.sh start demo
```

Apple Container gives systemd 60 seconds to shut down before forcing a stop.
Files under `/home/agent` and Docker data persist across stop/start. Restart
Compose projects as needed. Keep durable files outside `/tmp` and `/run`.
Deleting the container can discard local work, credentials and databases.

## NixOS on Tart and UTM

Build a reusable NixOS development VM on Apple Silicon. The Mac runs Tart or, for experimental template builds, UTM.
The official NixOS live installer builds and installs the system inside a new VM.
No Nix installation on macOS is required.

## Build a stopped Tart template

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

## Build a stopped UTM template (experimental)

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
