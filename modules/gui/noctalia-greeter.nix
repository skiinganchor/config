{ config, ... }:

{
  services.displayManager.noctalia-greeter = {
    enable = true;
    settings = {
      session.default = "gnome";
      user.default = config.homelab.mainUser.name;
    };
  };
}
