# Agent workspaces

Run a Debian slim workspace per project on an Apple Silicon Mac with
[Apple Container](https://github.com/apple/container). Each workspace has
its own filesystem, Docker daemon, SSH host keys and Tailscale identity.
Connect from Codex Desktop or a terminal over SSH.

The Mac keeps your private SSH key. The workspace has no Mac home directory
mount, forwarded SSH agent or host Docker socket. Treat the `agent` user's
[Docker access](https://docs.docker.com/engine/install/linux-postinstall/)
as root access inside the workspace. Use project-scoped credentials.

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
./scripts/apple-container/workspace.sh build
```

Use an existing SSH key or create a dedicated one if the path is unused.

```bash
ssh-keygen -t ed25519 -f ~/.ssh/agent-workspaces
```

## Create and start a workspace

```bash
./scripts/apple-container/workspace.sh create demo --agent-key ~/.ssh/agent-workspaces.pub
./scripts/apple-container/workspace.sh start demo
./scripts/apple-container/workspace.sh list
```

`create` leaves `agent-workspaces-demo` stopped. Project names accept 1–46
lowercase letters, digits and internal hyphens. The defaults are 4 CPUs and
8 GiB of memory. Override them at creation with `--cpus 2 --memory 4G`.

Pass only the public key. The container stores it in its environment and
installs it for `agent` on first start. Later starts preserve changes to
`authorized_keys`. Omit `--agent-key` for console access only.

`start` waits up to 60 seconds for systemd, Docker access and the Tailscale
service. It then installs missing tools with mise, starts SSH and opens
the optional SOCKS tunnel. The first start needs internet access and
prints the workspace's ED25519 host key fingerprint.

## Connect and sign in

Add this block to `~/.ssh/config` on the Mac. The second alias is reserved
for the optional browser tunnel.

```sshconfig
Host demo demo-socks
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

In Codex Desktop, add the `demo` SSH connection and follow the sign-in
prompt. Desktop launches Codex over SSH. Inside the workspace, sign in
to GitHub with a fine-grained token scoped to the project's repository.
Choose HTTPS and allow GitHub CLI to authenticate Git.

```bash
gh auth login --hostname github.com --git-protocol https
gh api user --jq .login
docker compose version
```

## Optional HTTPS previews

To use Tailscale Serve, enroll the workspace once from the Mac. Choose
a unique tailnet hostname. The operator setting lets `agent` manage Serve.

```bash
container exec -it agent-workspaces-demo tailscale up --hostname=demo --operator=agent
```

If local browser traffic goes through a Tailscale relay, use a SOCKS
tunnel to keep the same HTTPS URLs over the local SSH connection.
Add this separate block to `~/.ssh/config` so regular SSH and Codex
Desktop sessions leave the port alone.

```sshconfig
Host demo-socks
    DynamicForward 127.0.0.1:10880
    ExitOnForwardFailure yes
```

Choose a distinct loopback port per workspace. Configure your browser's
proxy rules to send only that workspace's preview hostname through SOCKS5
on that port. The script leaves browser and macOS settings alone.

Close any manual tunnel on the port, then restart the workspace.
`start` checks `ssh -G` for a `DynamicForward` on `demo-socks`. If configured,
it opens the tunnel with `ConnectTimeout=5` before reporting success.
A tunnel failure leaves the workspace running. Test `ssh demo hostname`,
fix the SSH settings and repeat the stop/start cycle.

## Stop, resume and update

```bash
./scripts/apple-container/workspace.sh stop demo
./scripts/apple-container/workspace.sh start demo
```

`stop` closes the managed tunnel through `~/.ssh/agent-workspaces-demo.ctl`
and allows 60 seconds for shutdown. `start` rejects an already running
workspace. Stop/start preserves the home directory, credentials and Docker
data. Restart Compose projects as needed. Keep durable files outside `/tmp`
and `/run`.

| Change | File | Apply |
| --- | --- | --- |
| Codex, GitHub CLI, Neovim or Python versions | [mise.toml](images/apple-container/mise.toml) | Stop and start |
| Tool installation and SSH startup | [start-tools.sh](scripts/apple-container/start-tools.sh) | Stop and start |
| Mac workspace commands | [workspace.sh](scripts/apple-container/workspace.sh) | Run the updated script |
| Debian, Docker, Tailscale, mise or SSH policy | [Dockerfile](images/apple-container/Dockerfile) and [ssh.conf](images/apple-container/ssh.conf) | Build and create a new workspace |

`build` updates the `local/agent-workspaces:debian` tag. Existing
workspaces keep their original image. `list` shows the first 12 characters
of each image digest and compares the full digest with the local tag.
`CURRENT` shows `unknown` if either digest is unavailable.

Test a rebuilt image with a second project name before retiring the old
workspace. **Deleting a workspace also deletes its local credentials,
unpublished work and Docker data.** Save what you need and sign in again
in the replacement.

For startup diagnostics, run these commands on the Mac.

```bash
container exec agent-workspaces-demo systemctl --failed
container exec agent-workspaces-demo journalctl -b --no-pager
```
