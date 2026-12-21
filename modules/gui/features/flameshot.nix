{ pkgs, ... }:
{
  environment.systemPackages = [ pkgs.flameshot ];

  # Qt reads /etc/xdg as a fallback, so changes made in Flameshot's settings still
  # save to ~/.config/flameshot/flameshot.ini. Flameshot 15 dropped the grim
  # adapter; on Wayland it always captures through the screenshot portal.
  environment.etc."xdg/flameshot/flameshot.ini".text = ''
    [General]
    disabledTrayIcon=true
  '';
}
