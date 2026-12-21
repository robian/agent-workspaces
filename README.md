# Agent workspaces

Run a Debian slim workspace per project on an Apple Silicon Mac with
[Apple Container](https://github.com/apple/container). Each workspace has
its own filesystem, Docker daemon, SSH host keys and Tailscale identity.
Connect over SSH and run the agent CLI inside the workspace. For terminal
sessions that survive a Mac client disconnect, use [Rex over SSH](#rex-over-ssh).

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

Start Apple Container and build the local image.

```bash
container system start
./scripts/workspace.sh build
```

If BuildKit is already running, `build` leaves it running. Otherwise,
the script stops BuildKit after the build succeeds or fails and keeps
the cache on disk. Avoid overlapping builds because Apple Container
shares one builder across projects.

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

`create` leaves `ws-demo` stopped and assigns it the [DNS alias](https://github.com/apple/container/blob/1.8.0/docs/networking.md#give-a-container-additional-dns-names)
`demo.vm.internal` on the default network. Project names accept 1–60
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

Add this block once to `~/.ssh/config` on the Mac, before any `Host *`
defaults. It covers every workspace. The optional `Match` block lets Rex
use its native terminal type in workspaces and falls back to
`xterm-256color` elsewhere. It only applies to shells using `xterm-rex`.

```sshconfig
Match originalhost !*.vm,!*.vm.internal,* exec "/bin/sh -c '[ x$TERM = xxterm-rex ]'"
    SetEnv TERM=xterm-256color

Host *.vm
    HostName %h.internal
    User agent
    IdentityFile ~/.ssh/agent-workspaces
    IdentitiesOnly yes
    ForwardAgent no
    ProxyCommand /usr/bin/nc -n "$(/usr/bin/dig +short @127.0.0.1 -p 2053 %h A)" %p
```

For example, `ssh nle.vm` connects to `ws-nle` using `nle.vm.internal`.
The `ProxyCommand` queries Apple Container directly for the current IPv4
address, bypassing stale macOS DNS entries. No system DNS changes are
needed. SSH verifies the host key against the full alias.

Run `ssh demo.vm` and compare the fingerprint with the one printed by `start`.
To check it again or open a console without SSH, run these on the Mac.

```bash
container exec ws-demo ssh-keygen -lf /etc/ssh/ssh_host_ed25519_key.pub
container exec -it ws-demo runuser -l agent
```

### Sign in from the Mac

Run each command from the repository root on the Mac. The login prompts
run over SSH as `agent` and each CLI saves its credentials in the workspace.

```bash
./scripts/auth.sh codex demo
./scripts/auth.sh claude demo
./scripts/auth.sh gh demo
```

- **Codex** — Open the printed URL on the Mac. SSH forwards the
  [browser callback](https://learn.chatgpt.com/docs/auth#fallback-forward-the-localhost-callback-over-ssh)
  on localhost port 1455 until login finishes.
- **Claude Code** — Open the printed URL on the Mac and paste the
  [authorization code](https://code.claude.com/docs/en/authentication)
  into the terminal if prompted.
- **GitHub** — Choose the token option and paste a fine-grained token
  scoped to the project's repository. Allow GitHub CLI to authenticate Git.

Check the logins and Docker Compose inside the workspace.

```bash
codex login status
claude auth status --text
gh api user --jq .login
docker compose version
```

Run `codex` or `claude` in the project directory.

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

Chezmoi manages `~/.bashrc`, `~/.codex/config.toml` and `~/.config/mise/config.toml`.
Mise installs the tool versions from its configuration. Startup also
generates `~/.config/chezmoi/chezmoi.toml`
from the [shared template](config/chezmoi/.chezmoi.toml.tmpl) so file
permissions stay consistent between startup and SSH sessions.

The [Codex defaults](config/chezmoi/private_dot_codex/private_config.toml)
select `gpt-6.3-astra` with high reasoning effort. **Codex runs with full
access and no command approval prompts** in every workspace. The workspace
provides the isolation boundary. Chezmoi leaves Codex credentials and
session history unmanaged.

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
terminal's native `TERM` value. Debian supplies Ghostty terminfo and the
Rex package supplies `xterm-rex` system-wide.

For plain SSH from Rex, put the `Match` block above in the Mac's SSH config
instead of including Rex's generated SSH config. Run `rex terminfo setup`
once on the Mac. No per-workspace registration is needed. Check
`rex terminfo status` and open a fresh terminal. In an interactive
`ssh demo.vm` session, check `echo "$TERM"` and `tput colors`. Expect
`xterm-rex` or `xterm-ghostty` and `256`.

## Rex over SSH

The image installs [Rex](https://www.superlogical.com/rex/docs/linux/installation)
from Superlogical's stable APT repository. The [APT preferences](image/rex.pref)
exclude Debian's unrelated `rex` package. The shared and login server units
stay disabled. When you connect, Rex can [start a personal server](https://www.superlogical.com/rex/docs/linux/remote-access)
as `agent` over SSH. It listens on local Unix sockets. No additional network
listener or workspace startup step is needed.

Before connecting, set **Settings → General → Client Info → Remote Control**
to **Off** and **Terminal → Permissions → Clipboard read access** to **Deny**
in Rex on the Mac. Keep each workspace's Rex home local. Avoid
`rex forward ssh-agent`, which can forward credentials independently of
OpenSSH's `ForwardAgent no`.

After verifying the SSH host key, run these on the Mac.

```bash
ssh demo.vm 'rex server start && rex server status'
rex -S ssh://demo.vm ls
```

In Rex, choose **Settings → Remote Hosts → Add Remote Host** and enter
`ssh://demo.vm`. Use **New Session on Host** (⌥⌘N) to open a shell there.
Quit and reopen the Mac app, then select the existing session to resume it.
The shell keeps running while the workspace stays up. Stopping the workspace
ends running processes.

Run these checks inside the remote session.

```bash
rex home
rex hosts list
rex ls
rex forward ls --all
```

Expect a local home, no registered hosts, only this workspace's sessions
and no forwards. Rex sets `SSH_AUTH_SOCK` even without an active forward.
In our single-workspace test, the server could see the Mac's client name
and ID, but the Mac rejected a request to toggle the command palette with
Remote Control off. Clipboard access and isolation between two connected
workspaces still need separate tests.

To update Rex in a running workspace, run these on the Mac. Restart the
personal server after finishing active sessions to use the new binary.

```bash
container exec ws-demo apt-get update
container exec -it ws-demo apt-get install --only-upgrade rex
```

## Optional HTTPS previews

To use Tailscale Serve, enroll the workspace once from the Mac. Choose
a unique tailnet hostname. The operator setting lets `agent` manage Serve.

```bash
container exec -it ws-demo tailscale up --hostname=demo --operator=agent
```

For a service listening on port 3000 inside the workspace, run this as
`agent` and open the HTTPS URL printed by [Tailscale Serve](https://tailscale.com/docs/features/tailscale-serve)
on the Mac and inside the workspace.

```bash
tailscale serve --bg --https=3000 http://127.0.0.1:3000
```

## Optional local peer relay

A shared [Tailscale peer relay](https://tailscale.com/docs/features/peer-relay)
can keep preview traffic local when Tailscale would otherwise route it
through a distant DERP server. Apple Container forwards UDP traffic from
`127.0.0.1:40000` on the Mac to `workspace-relay`. Workspaces reach the
relay over the default container network. The HTTPS URLs stay the same.
Both workspaces and the relay use MTU 1500 on `eth0` so Tailscale can
wrap 1280-byte packets without fragmentation on this network.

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

Create and configure the relay once on the Mac.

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
| Claude Code, Codex, GitHub CLI, Neovim and Python versions | [mise config](config/chezmoi/dot_config/mise/config.toml) | `chezmoi update && mise install` from home or stop and start |
| Rex and its terminfo | [APT preferences](image/rex.pref) | [Upgrade Rex](#rex-over-ssh) in the running workspace |
| Bash, Codex settings and other dotfiles | [chezmoi](config/chezmoi) | `chezmoi update` or stop and start |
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

If a dotfile conflict stops the workspace, run `container start ws-demo`
on the Mac and use the console below to save your edits and restore the
conflicting file to its previous managed contents. Then use the normal
stop/start commands to retry.

```bash
container exec -it ws-demo runuser -l agent
```

For startup diagnostics, run these commands on the Mac.

```bash
container exec ws-demo systemctl --failed
container exec ws-demo journalctl -b --no-pager
```
