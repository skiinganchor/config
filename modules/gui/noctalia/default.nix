{ inputs, ... }:

{
  imports = [
    inputs.noctalia.nixosModules.default
    inputs.noctalia-greeter.nixosModules.default
    ./greeter.nix
    ./shell.nix
  ];
}
