# syntax=docker/dockerfile:1
ARG BASE=debian:trixie-slim@sha256:353279db7fe205451ab3aaf24621c31ce51c344b72fc8a1e9e8003dc03833747
FROM ${BASE} AS tools
ARG CODEX=0.177.4
ARG GH=2.107.0
ARG TAILSCALE=1.106.3
ADD --checksum=sha256:708fa553af00bb0ced3695b4d461517a27274aa95bb0d4431061e71f962c0f94 \
    https://github.com/openai/codex/releases/download/rust-v${CODEX}/codex-package-aarch64-unknown-linux-musl.tar.gz /codex.tar.gz
ADD --checksum=sha256:5bfb8243c06d2ae01f7370ebe8d04cac4ff76c46e9b0348e57489eb4415151c5 \
    https://github.com/cli/cli/releases/download/v${GH}/gh_${GH}_linux_arm64.deb /gh.deb
ADD --checksum=sha256:d02e91069fcb8cb6031cfc00d406db240905adc2f89d5937bd6a5d402ef4f2cb \
    https://pkgs.tailscale.com/stable/tailscale_${TAILSCALE}_arm64.tgz /tailscale.tgz
RUN mkdir -p /export/opt/codex /ts && tar xzf /codex.tar.gz -C /export/opt/codex \
    && dpkg-deb -x /gh.deb /export \
    && tar xzf /tailscale.tgz -C /ts --strip-components=1 \
    && install -D /ts/tailscale /export/usr/bin/tailscale \
    && install -D /ts/tailscaled /export/usr/sbin/tailscaled \
    && install -Dm644 /ts/systemd/tailscaled.service /export/etc/systemd/system/tailscaled.service \
    && install -Dm644 /ts/systemd/tailscaled.defaults /export/etc/default/tailscaled

FROM ${BASE}
RUN apt-get update && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
    systemd-sysv dbus libkmod2 ca-certificates openssh-client \
    iproute2 iptables kmod git curl jq ripgrep unzip rsync strace ncurses-term less \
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
RUN ln -s /opt/codex/bin/codex /usr/local/bin/codex \
    && ln -s ../g/ghostty /usr/share/terminfo/x/xterm-ghostty \
    && useradd --create-home --shell /bin/bash --groups docker agent \
    && systemctl enable docker tailscaled \
    && systemctl set-default multi-user.target \
    && docker compose version && docker buildx version && gh --version && codex --version && tailscale version

ENV container=container
# Each new workspace generates its own machine ID. Apple provides networking.
RUN rm -f /usr/sbin/policy-rc.d /var/lib/dbus/machine-id /var/lib/systemd/random-seed \
    && truncate -s 0 /etc/machine-id \
    && ln -s /etc/machine-id /var/lib/dbus/machine-id
STOPSIGNAL SIGRTMIN+3
CMD ["/sbin/init"]
