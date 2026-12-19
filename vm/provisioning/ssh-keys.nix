{ pkgs, ... }:

{
  services.openssh.authorizedKeysFiles = [ "/var/lib/workspace-ssh/keys/%u" ];

  systemd.services.workspace-ssh-keys = {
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

    environment.SEED_HELPER = "${./seed.sh}";
    path = with pkgs; [ coreutils diffutils util-linux openssh ];

    script = builtins.readFile ./ssh-keys.sh;
  };
}
