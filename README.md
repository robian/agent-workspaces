# Agent workspaces

Run a Debian slim workspace per project on an Apple Silicon Mac with
[Apple Container](https://github.com/apple/container). Each workspace has
its own filesystem, Docker daemon, SSH host keys and Tailscale identity.
Connect over SSH and run the agent CLI inside the workspace.

## Workspace isolation

The human operator may manage every workspace. Each agent must be limited
to its own workspace and explicitly granted external resources.

An agent must be unable to:

- Read or modify files on the host or in another workspace.
- Discover or read conversations outside its workspace.
- Instruct another workspace's agents or agents on the host.
- Start agent sessions outside its workspace.
- Use credentials belonging to the host or another workspace.

The infrastructure and connected tools must enforce these limits even
when the agent has full access inside its workspace. Agent instructions
and approval prompts alone cannot guarantee isolation.

The Mac keeps your private SSH key. The workspace has no Mac home directory
mount, forwarded SSH agent or host Docker socket. Treat the `agent` user's
[Docker access](https://docs.docker.com/engine/install/linux-postinstall/)
as root access inside the workspace. Use project-scoped credentials.

## Known limitation of Codex Desktop

In an operator-directed test, a remote chat used Codex Desktop to find
and read a chat in another workspace. It asked that chat to write a test
file and retrieved the operator's reply. It could also start new chats
in the other workspace and on the Mac.

The Mac chat needed approval to create a Desktop file. macOS blocked
access to a separate file on the Desktop. After the operator moved that
file to the Mac home directory, the Mac chat read it and returned its
contents to the remote chat without another prompt.

These tests showed that Desktop can carry requests and results across
workspaces. They did not demonstrate a container escape or unrestricted
host access. OpenAI documents [chat handoff between hosts](https://learn.chatgpt.com/docs/remote-connections)
and [client-provided tools](https://learn.chatgpt.com/docs/app-server).
We found no documented setting that keeps Desktop SSH access while
preventing this cross-workspace communication.

For isolated workspaces, leave the SSH connection disabled in Codex
Desktop. Use a fresh CLI session over SSH and review the tools and
credentials available to that session.

## Set up the Mac

This setup targets macOS 26 with Apple Container 1.8.0 and `jq`. Run the
workspace commands from the repository root. Replace `demo` with your
project name throughout.

For the SSH setup below, configure the [Apple Container DNS domain](https://github.com/apple/container/blob/1.8.0/docs/networking.md)
in `~/.config/container/config.toml` before creating the workspace.
If you already use another domain, substitute it for `internal` below.

```toml
[dns]
domain = "internal"
```

If you changed the domain while Apple Container was running, run
`container system stop` when it's safe to interrupt other containers.
Then start the service and build the local image.

```bash
container system start
./scripts/workspace.sh build
```

Use an existing SSH key or create a dedicated one if the path is unused.

```bash
ssh-keygen -t ed25519 -f ~/.ssh/agent-workspaces
```

## Create and start a workspace

```bash
./scripts/workspace.sh create demo --agent-key ~/.ssh/agent-workspaces.pub
./scripts/workspace.sh start demo
./scripts/workspace.sh list
```

`create` leaves `agent-workspaces-demo` stopped. Project names accept 1–46
lowercase letters, digits and internal hyphens. The defaults are 4 CPUs and
8 GiB of memory. Override them at creation with `--cpus 2 --memory 4G`.

Pass only the public key. The container stores it in its environment and
installs it for `agent` on first start. Later starts preserve changes to
`authorized_keys`. Omit `--agent-key` for console access only.

`start` waits up to 60 seconds for systemd, Docker access and the Tailscale
service. It then pulls workspace configuration from GitHub with chezmoi,
installs missing tools with mise and starts SSH. Each start needs access
to GitHub. The first start prints the workspace's ED25519 host key
fingerprint. Workspaces start and stop independently of the optional
[local peer relay](#optional-local-peer-relay).

## Connect and sign in

Add this block to `~/.ssh/config` on the Mac.

```sshconfig
Host demo
    HostName agent-workspaces-demo.internal
    User agent
    IdentityFile ~/.ssh/agent-workspaces
    IdentitiesOnly yes
    ForwardAgent no
    ProxyCommand /usr/bin/nc -n "$(/usr/bin/dig +short @127.0.0.1 -p 2053 %h A)" %p
```

macOS can cache an old address or a failed lookup across restarts.
`ProxyCommand` asks Apple Container directly for the current IPv4 address.
SSH still verifies the host key against the stable hostname.

Run `ssh demo` and compare the fingerprint with the one printed by `start`.
To check it again or open a console without SSH, run these on the Mac.

```bash
container exec agent-workspaces-demo ssh-keygen -lf /etc/ssh/ssh_host_ed25519_key.pub
container exec -it agent-workspaces-demo runuser -l agent
```

Inside the workspace, run `codex login status`. If you need to sign in
from the Mac's browser, follow the [SSH login instructions](https://learn.chatgpt.com/docs/auth#fallback-forward-the-localhost-callback-over-ssh).
Run `codex` in the project directory to start a new chat.

Sign in to GitHub with a fine-grained token scoped to the project's repository.
Choose HTTPS and allow GitHub CLI to authenticate Git.

```bash
gh auth login --hostname github.com --git-protocol https
gh api user --jq .login
docker compose version
```

## Workspace configuration

Each workspace pulls `main` directly from the public
[robian/agent-workspaces repository](https://github.com/robian/agent-workspaces).
No GitHub credentials are required. Keep workspace tokens scoped to their
project. Anyone who can change the shared configuration can run code in
every workspace that applies it.

On first start, mise installs the version of chezmoi pinned in
[start-tools.sh](scripts/start-tools.sh). As `agent`, chezmoi clones the
repository into `~/.local/share/chezmoi`. Later starts update that checkout.
[.chezmoiroot](.chezmoiroot) limits the managed files to
[config/chezmoi](config/chezmoi). Startup checks this path before applying
the files. Publish changes to GitHub `main` before starting workspaces.
Local edits on the Mac have no effect on the pulled configuration.

Chezmoi manages `~/.bashrc`, `~/.terminfo/x/xterm-rex` and
`~/.config/mise/config.toml`. Mise then installs the tool versions from
that configuration. Startup also generates `~/.config/chezmoi/chezmoi.toml`
from the [shared template](config/chezmoi/.chezmoi.toml.tmpl) so file
permissions stay consistent between startup and SSH sessions.

Keep secrets and lifecycle scripts out of the shared dotfiles. Use
`~/.bash_aliases` for local aliases. Back up any custom versions of
managed files before first use. Later conflicts stop startup without
overwriting the conflicting file.

To update a running workspace, run these commands as `agent` in the workspace.

```bash
cd ~
chezmoi update && mise install
```

Open a new shell for Bash changes. Restart running tools to use new
versions. To preview changes first, use `chezmoi update --apply=false`
and `chezmoi diff`, then `chezmoi apply && mise install`.

### Terminal colours over SSH

The [Bash configuration](config/chezmoi/dot_bashrc) puts mise shims on
the SSH command path and enables Debian's `tput` colour check. Keep the
terminal's native `TERM` value. Debian supplies Ghostty terminfo. The
[compiled Rex entry](config/chezmoi/dot_terminfo/x/xterm-rex) comes from
`usr/share/terminfo/x/xterm-rex` in the [Rex 1.0.1 ARM64 package](https://pkgs.superlogical.com/rex/apt/pool/main/r/rex/rex_1.0.1_arm64.deb).
The workspace needs no Rex installation.

If you use [Rex](https://www.superlogical.com/rex/docs/reference/cli),
run `rex terminfo setup` on the Mac and follow its SSH config instructions.
If a new local shell still shows `xterm-256color`, save your work before
restarting the local Rex Server. To let Rex forward `xterm-rex`, add
`demo` and `agent-workspaces-demo.internal` on separate lines in
`~/.config/rex/terminfo-hosts` on the Mac, then rerun `rex terminfo setup`.
Reusing those names for a rebuilt workspace preserves the exception.

In an interactive `ssh demo` session, check `echo "$TERM"` and `tput colors`.
Expect `xterm-rex` or `xterm-ghostty` and `256`.

## Optional HTTPS previews

To use Tailscale Serve, enroll the workspace once from the Mac. Choose
a unique tailnet hostname. The operator setting lets `agent` manage Serve.

```bash
container exec -it agent-workspaces-demo tailscale up --hostname=demo --operator=agent
```

For a service listening on port 3000 inside the workspace, run this as
`agent` and open the HTTPS URL printed by [Tailscale Serve](https://tailscale.com/docs/features/tailscale-serve)
on the Mac and inside the workspace.

```bash
tailscale serve --bg --https=3000 http://127.0.0.1:3000
```

## Optional local peer relay

When the Mac reaches a local workspace through a distant DERP server,
one [Tailscale peer relay](https://tailscale.com/docs/features/peer-relay)
can serve all workspaces on the Mac. Apple Container forwards UDP
`127.0.0.1:40000` on the Mac to `workspace-relay`. The workspace reaches
the relay over the default container network. Both sides keep the same
HTTPS URLs. No per-workspace relay settings or browser proxy are needed.

If upgrading from the old SOCKS setup, close any remaining tunnels, remove
the workspace proxy rules from your browser or macOS PAC settings and
remove the `demo-socks` alias and its `DynamicForward` block. Keep the
regular SSH alias and `ProxyCommand`.

### One-time setup

Use the Tailscale app on the Mac. Find its tailnet IPv4 address with
`/Applications/Tailscale.app/Contents/MacOS/Tailscale ip -4`.
In [Access Controls](https://login.tailscale.com/admin/acls), merge the tag
owner and grant below into the existing policy. Replace `100.101.102.103`
with the Mac's Tailscale IPv4 address. Preserve existing rules.

```json
{
  "tagOwners": {
    "tag:workspace-relay": ["autogroup:admin"]
  },
  "grants": [
    {
      "src": ["100.101.102.103"],
      "dst": ["tag:workspace-relay"],
      "app": {"tailscale.com/cap/relay": []}
    }
  ]
}
```

Only the Mac needs this relay capability. Access to workspace services
still depends on the tailnet's network access rules. The default Apple
Container network also allows connections between containers independent
of Tailscale. The relay provides no additional network isolation.

If you already have the persistent `workspace-relay` container configured
as above, skip to `./scripts/relay.sh status`. Otherwise run these commands on the Mac.

```bash
./scripts/relay.sh create
./scripts/relay.sh start
./scripts/relay.sh setup
```

`create` leaves the relay stopped with 1 CPU and 512 MiB of memory. If
macOS asks, allow Local Network access for `container-runtime-linux` so
the published port can reach the container. `setup` signs in through a
browser link and configures the relay port and loopback endpoint. Assign
`tag:workspace-relay` to **workspace-relay** in [Machines](https://login.tailscale.com/admin/machines).
Leave the Mac and workspaces untagged for this setup.

### Verify and manage the relay

```bash
./scripts/relay.sh status
/Applications/Tailscale.app/Contents/MacOS/Tailscale debug peer-relay-servers
/Applications/Tailscale.app/Contents/MacOS/Tailscale ping --c 10 --until-direct=false demo
./scripts/relay.sh status
```

Use the workspace's Tailscale hostname for the ping. A local relay path
shows `peer-relay(127.0.0.1:40000:...)` and packets in both directions in
`status`. A direct path is fine too. The first ping can use DERP. After a
relay restart, allow a minute and retry if traffic still uses DERP.
Stopping the relay may briefly interrupt traffic before fallback.

```bash
./scripts/relay.sh stop
./scripts/relay.sh start
```

`start` waits for the local Tailscale API. Authentication, the tag and
relay preferences survive stop/start. The relay uses its own container
filesystem under `/var/lib/tailscale` without a host mount or named volume.
To retire it, run `./scripts/relay.sh stop` then `./scripts/relay.sh destroy`.
This deletes the local identity. Remove the old entry in Tailscale Machines.

## Stop, resume and update

```bash
./scripts/workspace.sh stop demo
./scripts/workspace.sh start demo
```

`stop` allows 60 seconds for shutdown. `start` rejects an already running
workspace. Stop/start preserves the home directory, credentials and Docker
data. Restart Compose projects as needed. Keep durable files outside `/tmp`
and `/run`.

| Change | File | Apply |
| --- | --- | --- |
| Codex, GitHub CLI, Neovim and Python versions | [mise config](config/chezmoi/dot_config/mise/config.toml) | `chezmoi update && mise install` from home or stop and start |
| Bash, Rex terminfo and other managed dotfiles | [chezmoi](config/chezmoi) | `chezmoi update` or stop and start |
| Chezmoi version and SSH startup | [start-tools.sh](scripts/start-tools.sh) | Pull on the Mac, then stop and start |
| Mac workspace commands | [workspace.sh](scripts/workspace.sh) | Run the updated script |
| Debian, Docker, Tailscale, mise or SSH policy | [Dockerfile](image/Dockerfile) and [ssh.conf](image/ssh.conf) | Build and create a new workspace |

`build` updates the `local/agent-workspaces:debian` tag. Existing
workspaces keep their original image. `list` shows the first 12 characters
of each image digest and compares the full digest with the local tag.
`CURRENT` shows `unknown` if either digest is unavailable.

Test a rebuilt image with a second project name before retiring the old
workspace. **Deleting a workspace also deletes its local credentials,
unpublished work and Docker data.** Save what you need and sign in again
in the replacement.

If a dotfile conflict stops the workspace, run `container start agent-workspaces-demo`
on the Mac and use the console below to save your edits and restore the
conflicting file to its previous managed contents. Then use the normal
stop/start commands to retry.

```bash
container exec -it agent-workspaces-demo runuser -l agent
```

For startup diagnostics, run these commands on the Mac.

```bash
container exec agent-workspaces-demo systemctl --failed
container exec agent-workspaces-demo journalctl -b --no-pager
```
