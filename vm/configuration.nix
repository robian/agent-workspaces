{ pkgs, pkgsUnstable, ... }:

{
  system.stateVersion = "26.11";
  networking.useDHCP = true;

  users.users.agent = {
    isNormalUser = true;
    # Rootful Docker gives effective root access inside the guest.
    extraGroups = [ "docker" ];
  };

  services.openssh = {
    enable = true;
    authorizedKeysInHomedir = false;
    settings = {
      PermitRootLogin = "prohibit-password";
      PubkeyAuthentication = true;
      PasswordAuthentication = false;
      KbdInteractiveAuthentication = false;
      AllowAgentForwarding = false;
      X11Forwarding = false;
    };
  };

  virtualisation.docker.enable = true;
  services.tailscale.enable = true;

  environment.systemPackages = with pkgs; [
    git
    curl
    jq
    ripgrep
    unzip
    pkgsUnstable.gh
    pkgsUnstable.codex
  ];

  nix.settings.experimental-features = [ "nix-command" "flakes" ];
}
