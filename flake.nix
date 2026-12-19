{
  description = "Agent development workspaces";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-26.11";
    unstable.url = "github:NixOS/nixpkgs/nixos-unstable";
    disko = {
      url = "github:nix-community/disko";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  outputs = { nixpkgs, unstable, disko, ... }: {
    nixosConfigurations.agent-base = nixpkgs.lib.nixosSystem {
      system = "aarch64-linux";
      specialArgs.pkgsUnstable = unstable.legacyPackages.aarch64-linux;

      modules = [
        disko.nixosModules.disko
        ./vm/configuration.nix
        ./vm/provisioning/hostname.nix
        ./vm/provisioning/ssh-keys.nix
        ./vm/tart
      ];
    };
  };
}
