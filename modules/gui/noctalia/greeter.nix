{
  self,
  config,
  lib,
  pkgs,
  ...
}:
let
  theme = import ../theme.nix { inherit pkgs; };
  login = config.security.pam.services.login;
in
{
  services.displayManager.noctalia-greeter = {
    enable = true;
    package = pkgs.pkgs-unstable.noctalia-greeter;
    # The shell auto-syncs its palette, theme mode, font and monitor layout into sync.toml.
    passwordless-sync-users = [ config.homelab.mainUser.name ];
    # greeter.toml outranks sync.toml, so appearance keys stay unset here to let sync apply.
    settings = {
      session.default = "umbriel";
      user.default = config.homelab.mainUser.name;
      cursor = {
        inherit (theme.cursor) theme size;
        path = "${theme.cursor.package}/share/icons";
      };
      keyboard = theme.xkb;
      auth.allow_empty_password = login.u2f.enable;
    };
  };

  # greetd's PAM service is a substack of login, so greeter auth is tuned there.
  security.pam.services.login = {
    # A supplied password should not wait for hardware authentication.
    rules.auth.unix.order = lib.mkIf (login.u2f.control == "sufficient") (
      login.rules.auth.u2f.order - 10
    );
    rules.auth.fprintd.settings = {
      timeout = 10;
      "max-tries" = 3;
    };
  };
}
