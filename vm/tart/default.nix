{
  imports = [ ../boot.nix ./provision.nix ];

  # Skip IPv4 conflict probing on Tart's private DHCP network.
  networking.dhcpcd.extraConfig = "noarp";
}
