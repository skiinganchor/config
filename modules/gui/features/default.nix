{
  config,
  lib,
  pkgs,
  ...
}:

let
  mainUser = config.homelab.mainUser;
in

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

  assertions = [
    {
      assertion = mainUser.uid != null;
      message = "Set homelab.mainUser.uid to the desktop user's stable UID for the oo7 memory-lock limit.";
    }
  ];

  # The user manager needs a higher hard limit before its oo7 service can raise
  # its own soft limit. Other user services retain the 8 MiB soft limit.
  systemd.services = lib.optionalAttrs (mainUser.uid != null) {
    "user@${toString mainUser.uid}" = {
      overrideStrategy = "asDropin";
      serviceConfig.LimitMEMLOCK = "8M:1G";
    };
  };

  home-manager.users.${mainUser.name} = {
    programs.zsh.envExtra = ''
      if [ -z "$SSH_AUTH_SOCK" ] && [ -n "$XDG_RUNTIME_DIR" ]; then
        export SSH_AUTH_SOCK="$XDG_RUNTIME_DIR/gcr/ssh"
      fi
    '';
    xdg.configFile."systemd/user/oo7-daemon.service.d/zz-memlock.conf".text = ''
      [Service]
      LimitMEMLOCK=1G
    '';
  };

  services = {
    dbus.packages = [ pkgs.gcr_3 ];
    gnome.gcr-ssh-agent.enable = true; # SSH key discovery and passphrase retrieval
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
