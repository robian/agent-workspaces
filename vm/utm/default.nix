{
  imports = [ ../boot.nix ];

  # Keep DHCP conflict detection on the bridged LAN. Prefer the first
  # (shared) adapter via dhcpcd's default interface-index metrics.
  boot.initrd.availableKernelModules = [ "xhci_pci" "usb_storage" ];
}
