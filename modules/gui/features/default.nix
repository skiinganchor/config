{ lib, pkgs, ... }:

{
  imports = [
    ./flameshot.nix
    ./localsend.nix
    ./steam.nix
    ./vscode.nix
    ./xdg.nix
  ];

  environment.systemPackages = with pkgs; [
    qtpass
  ];

  security.rtkit.enable = lib.mkDefault true;

  services = {
    passSecretService.enable = lib.mkDefault true;
    pipewire = {
      enable = true;
      audio.enable = true;
      alsa.enable = true;
      pulse.enable = true;
    };
  };

  fonts = {
    packages = with pkgs; [
      nerd-fonts.noto
    ];
    enableDefaultPackages = true;
  };
}
