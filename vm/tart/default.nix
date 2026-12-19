{
  imports = [ ./disk.nix ./provision.nix ];

  boot.loader.systemd-boot.enable = true;
  boot.loader.timeout = 0;
  boot.loader.efi.canTouchEfiVariables = false;
  boot.initrd.availableKernelModules = [
    "virtio_pci"
    "virtio_blk"
    "virtio_net"
  ];

  # Skip IPv4 conflict probing on Tart's private DHCP network.
  networking.dhcpcd.extraConfig = "noarp";
}
