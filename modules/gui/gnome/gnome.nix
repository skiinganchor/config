{ pkgs, ... }:

{
  # Configure graphical interfaces
  services = {
    gnome = {
      core-apps.enable = true;
      gnome-keyring.enable = true;
    };
    desktopManager.gnome.enable = true;
  };

  environment.gnome.excludePackages = with pkgs; [
    epiphany # web browser
  ];
}
