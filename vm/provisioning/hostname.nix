{ pkgs, ... }:

{
  # Leave /etc/hostname to the instance and prevent DHCP from replacing it.
  networking.hostName = "";
  networking.dhcpcd.setHostname = false;

  systemd.services.workspace-hostname = {
    description = "Set the hostname from the workspace seed or saved name";
    wantedBy = [ "multi-user.target" ];
    after = [ "local-fs.target" "systemd-udev-trigger.service" ];
    before = [ "dhcpcd.service" "sshd.service" "tailscaled.service" "docker.service" ];

    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      RuntimeDirectory = "workspace-hostname";
      RuntimeDirectoryMode = "0700";
    };

    environment.SEED_HELPER = "${./seed.sh}";
    path = with pkgs; [ coreutils util-linux hostname ];
    script = builtins.readFile ./hostname.sh;
  };
}
