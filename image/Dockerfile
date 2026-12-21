# syntax=docker/dockerfile:1
ARG BASE=debian:trixie-slim@sha256:353279db7fe205451ab3aaf24621c31ce51c344b72fc8a1e9e8003dc03833747
FROM ${BASE} AS tools
ARG MISE=2026.12.7
ARG TAILSCALE=1.106.3
ADD --checksum=sha256:98442d0a565fbd25a8e1393e9a830c8f118215210713065668109bada9e507a4 \
    https://github.com/jdx/mise/releases/download/v${MISE}/mise-v${MISE}-linux-arm64.tar.gz /mise.tar.gz
ADD --checksum=sha256:d02e91069fcb8cb6031cfc00d406db240905adc2f89d5937bd6a5d402ef4f2cb \
    https://pkgs.tailscale.com/stable/tailscale_${TAILSCALE}_arm64.tgz /tailscale.tgz
RUN mkdir /ts && tar xzf /mise.tar.gz mise/bin/mise \
    && install -D mise/bin/mise /export/usr/local/bin/mise \
    && tar xzf /tailscale.tgz -C /ts --strip-components=1 \
    && install -D /ts/tailscale /export/usr/bin/tailscale \
    && install -D /ts/tailscaled /export/usr/sbin/tailscaled \
    && install -Dm644 /ts/systemd/tailscaled.service /export/etc/systemd/system/tailscaled.service \
    && install -Dm644 /ts/systemd/tailscaled.defaults /export/etc/default/tailscaled

# Extract only the terminal definition. Leave Rex Server and its SSH guard out.
ARG REX=1.0.1
ADD --checksum=sha256:17e27134ab9568cac696ab0661597b4d7789d606fb035dc684b6e2d9e86f280a \
    https://pkgs.superlogical.com/rex/apt/pool/main/r/rex/rex_${REX}_arm64.deb /rex.deb
RUN dpkg-deb --fsys-tarfile /rex.deb | tar -x -C /export ./usr/share/terminfo/x/xterm-rex

FROM ${BASE}
RUN apt-get update && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
    systemd-sysv dbus libkmod2 ca-certificates openssh-client openssh-server procps \
    iproute2 iptables kmod git curl jq ripgrep unzip rsync strace ncurses-term less xz-utils \
    && rm -f /etc/ssh/ssh_host_* \
    && rm -rf /var/lib/apt/lists/*
ADD --checksum=sha256:1500c1f56fa9e26b9b8f42452a553675796ade0807cdce11975eb98170b3a570 \
    https://download.docker.com/linux/debian/gpg /etc/apt/keyrings/docker.asc
ARG DOCKER=5:29.10.2-1~debian.13~trixie
RUN chmod 644 /etc/apt/keyrings/docker.asc \
    && echo 'deb [signed-by=/etc/apt/keyrings/docker.asc] https://download.docker.com/linux/debian trixie stable' >/etc/apt/sources.list.d/docker.list \
    && apt-get update && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
    docker-ce=${DOCKER} docker-ce-cli=${DOCKER} containerd.io=2.4.3-1~debian.13~trixie \
    docker-compose-plugin=5.8.1-1~debian.13~trixie docker-buildx-plugin=0.39.1-1~debian.13~trixie \
    && rm -rf /var/lib/apt/lists/*
COPY --from=tools /export/ /
COPY ssh.conf /etc/ssh/sshd_config.d/workspace.conf
# Start SSH after tool installation. Bash reads .bashrc for SSH commands.
RUN ln -s ../g/ghostty /usr/share/terminfo/x/xterm-ghostty \
    && useradd --create-home --shell /bin/bash --groups docker agent \
    && sed -i -e '1i export PATH="$HOME/.local/share/mise/shims:$PATH"' \
        -e 's/^#force_color_prompt=yes$/force_color_prompt=yes/' /home/agent/.bashrc \
    && systemctl disable ssh.service ssh.socket \
    && systemctl enable docker tailscaled \
    && systemctl set-default multi-user.target \
    && docker compose version && docker buildx version && mise --version && tailscale version

ENV container=container
# Each new workspace generates its own machine ID. Apple provides networking.
RUN rm -f /usr/sbin/policy-rc.d /var/lib/dbus/machine-id /var/lib/systemd/random-seed \
    && truncate -s 0 /etc/machine-id \
    && ln -s /etc/machine-id /var/lib/dbus/machine-id
STOPSIGNAL SIGRTMIN+3
CMD ["/sbin/init"]
