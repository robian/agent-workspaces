{ config, pkgs, ... }:

{
  # Run only on a seeded boot. Ordering lets us report a failed import too.
  systemd.services.workspace-provision = {
    description = "Verify the workspace seed and power off the Tart clone";
    wantedBy = [ "multi-user.target" ];
    after = [ "workspace-hostname.service" "workspace-ssh-keys.service" ];
    unitConfig.ConditionPathExists = "/dev/disk/by-label/AGENTSEED";

    serviceConfig = {
      Type = "oneshot";
      RuntimeDirectory = "workspace-verify";
      PrivateMounts = true;
      # A oneshot without RemainAfterExit stops immediately, even on failure.
      ExecStopPost = "${config.systemd.package}/bin/systemctl --no-block poweroff";
    };

    path = with pkgs; [ coreutils diffutils util-linux ];
    script = ''
      set -euo pipefail
      source ${../provisioning/seed.sh}
      cmp "$seed/hostname" /etc/hostname
      cmp "$seed/hostname" /proc/sys/kernel/hostname
      for user in agent root; do
        cmp "$seed/$user.pub" "/var/lib/workspace-ssh/keys/$user"
      done

      # Only the temporary acknowledgement directory is shared with the host.
      status=$(mktemp -d /run/workspace-status.XXXXXX)
      mount -t virtiofs -o nosuid,nodev,noexec workspace-status "$status"
      touch "$status/verified"
      umount "$status"
      rmdir "$status"
    '';
  };
}
