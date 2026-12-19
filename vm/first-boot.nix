{ pkgs, ... }:

{
  services.openssh.authorizedKeysFiles = [ "/var/lib/workspace-ssh/keys/%u" ];

  systemd.services.workspace-first-boot = {
    description = "Import workspace SSH public keys from AGENTSEED";
    wantedBy = [ "multi-user.target" ];
    before = [ "sshd.service" ];
    after = [ "local-fs.target" "systemd-udev-trigger.service" ];
    unitConfig.ConditionPathExists = "!/var/lib/workspace-ssh/keys";

    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      StateDirectory = "workspace-ssh";
      StateDirectoryMode = "0755";
      RuntimeDirectory = "workspace-seed";
      RuntimeDirectoryMode = "0700";
    };

    path = with pkgs; [ coreutils diffutils util-linux openssh ];

    script = ''
      set -euo pipefail

      device=/dev/disk/by-label/AGENTSEED
      seed=/run/workspace-seed
      state=/var/lib/workspace-ssh

      for attempt in {1..100}; do
        if [ -b "$device" ]; then break; fi
        sleep 0.1
      done

      if [ ! -b "$device" ]; then
        echo "Attach the AGENTSEED ISO and reboot." >&2
        exit 1
      fi

      mount -t iso9660 -o ro,nosuid,nodev,noexec "$device" "$seed"
      trap 'umount "$seed"' EXIT

      # Publish the pair atomically so a failed import can be retried.
      staging=$(mktemp -d "$state/staging.XXXXXX")
      chmod 0755 "$staging"

      for user in agent root; do
        key="$seed/$user.pub"
        if [ ! -f "$key" ] || [ -L "$key" ]; then
          echo "Missing or invalid $user.pub" >&2
          exit 1
        fi

        read -r keytype keydata _ < "$key"
        if [ "$keytype" != ssh-ed25519 ]; then
          echo "Expected an Ed25519 public key for $user" >&2
          exit 1
        fi

        printf '%s %s\n' "$keytype" "$keydata" > "$staging/$user"
        ssh-keygen -lf "$staging/$user"
        chmod 0644 "$staging/$user"
      done

      if cmp -s "$staging/agent" "$staging/root"; then
        echo "Agent and root require different SSH keys" >&2
        exit 1
      fi

      mv -T "$staging" "$state/keys"
    '';
  };
}
