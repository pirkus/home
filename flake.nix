{
  description = "Filip's NixOS workstation, migrated from pirkus/home arch-desktop";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";

    home-manager = {
      url = "github:nix-community/home-manager/master";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    disko = {
      url = "github:nix-community/disko";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    lmstudio = {
      url = "github:Daaboulex/lmstudio-nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  outputs = { self, nixpkgs, home-manager, disko, lmstudio, ... }:
    let
      system = "x86_64-linux";
      mkHost = hostModule: nixpkgs.lib.nixosSystem {
        inherit system;
        specialArgs = { inherit self; };
        modules = [
          disko.nixosModules.disko
          { nixpkgs.overlays = [ lmstudio.overlays.default ]; }
          hostModule
          home-manager.nixosModules.home-manager
          {
            home-manager.useGlobalPkgs = true;
            home-manager.useUserPackages = true;
            home-manager.backupFileExtension = "hm-backup";
            home-manager.sharedModules = [ lmstudio.homeModules.default ];
            home-manager.users.filken = import ./nixos/home/filken.nix;
          }
        ];
      };
    in {
      nixosConfigurations.arch-desktop =
        mkHost ./nixos/hosts/arch-desktop/configuration.nix;

      packages.${system} = {
        tangled-cli = nixpkgs.legacyPackages.${system}.callPackage
          ./nixos/packages/tangled-cli.nix { };
        disko-install = disko.packages.${system}.disko-install;
        firecracker-jailed = nixpkgs.legacyPackages.${system}.callPackage
          ./nixos/packages/firecracker-jailed.nix { };
        gpu-unlock =
          self.nixosConfigurations.arch-desktop.config.boot.kernelPackages.callPackage
            ./nixos/packages/gpu-unlock.nix { };
      };
    };
}
