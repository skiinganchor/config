{ lib, pkgs, ... }:

{
  imports = [
    ./flameshot.nix
    ./localsend.nix
    ./steam.nix
    ./vscode.nix
    ./xdg.nix
  ];

  # Temporary override until stable nixpkgs catches up
  nixpkgs.overlays = [
    (final: prev: {
      inherit (final.pkgs-unstable)
        oo7
        oo7-server
        oo7-pam
        oo7-portal
        ;
    })
  ];

  environment.systemPackages = with pkgs; [
    libsecret
    seahorse
  ];

  security.rtkit.enable = lib.mkDefault true;
  security.pam.services.greetd = {
    enableGnomeKeyring = false;
    oo7.enable = true;
  };
  security.pam.services.login.enableGnomeKeyring = false;

  services = {
    dbus.packages = [ pkgs.gcr_3 ];
    gnome.gnome-keyring.enable = false;
    passSecretService.enable = false;
    oo7.enable = true;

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
