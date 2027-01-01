{
  inputs,
  lib,
  self,
  ...
}:
let
  stateVersion = "25.11";

  systemArch = {
    amd = "x86_64-linux";
  };

  defaultModules = [
    inputs.sops-nix.nixosModules.sops
    inputs.home-manager.nixosModules.home-manager
    inputs.nixvim.nixosModules.nixvim
    {
      home-manager.extraSpecialArgs = {
        inherit inputs;
      };
    }
    (import ../../../pkgs/overlays.nix inputs)
    ./_common
    ../../default.nix
    ../../../src/base.nix
  ];

  optionalLocalModules = paths: map import (builtins.filter builtins.pathExists paths);

  defaultSpecialArgs = {
    inherit self inputs stateVersion;
    inherit (inputs) hermes-agent my-secrets sops-nix;
  };

  mkHost =
    {
      modules,
      localModules ? [ ],
      extraSpecialArgs ? { },
    }:
    inputs.nixpkgs.lib.nixosSystem {
      system = systemArch.amd;

      specialArgs = defaultSpecialArgs // extraSpecialArgs;

      modules = modules ++ defaultModules ++ optionalLocalModules localModules;
    };

in
{
  flake = {
    inherit stateVersion systemArch;

    nixosConfigurations = {
      nixos = self.systemTypes.x86_64 { };
      alertson = self.systemTypes.alertson { };
      emilia = self.systemTypes.emilia { };
    };

    systemTypes = {
      x86_64 =
        attrs:
        mkHost {
          modules = [
            ./nixos/configuration.nix
            ../../gui
            ../../../src/libvirt.nix
          ];

          localModules = attrs.modules or [ ];

          extraSpecialArgs = {
            nixpkgsUpdate = inputs.nixpkgs-update;
          };
        };

      alertson =
        attrs:
        mkHost {
          modules = [
            inputs.disko.nixosModules.disko
            ./alertson/configuration.nix
          ];
        };

      emilia =
        attrs:
        mkHost {
          modules = [
            inputs.disko.nixosModules.disko
            ./emilia/configuration.nix
          ];
        };
    };
  };
}
