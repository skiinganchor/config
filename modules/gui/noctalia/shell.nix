{
  config,
  lib,
  pkgs,
  ...
}:
let
  theme = import ../theme.nix { inherit pkgs; };
  noctalia = lib.getExe config.programs.noctalia.package;

  configFile = (pkgs.formats.toml { }).generate "noctalia-config.toml" (
    import ./settings.nix { inherit config theme; }
  );
  # Noctalia reads $NOCTALIA_CONFIG_HOME/noctalia/*.toml. Clear its runtime settings.toml
  # sidecar on start so declarative changes in settings.nix are never shadowed by stale state.
  configHome = pkgs.runCommand "noctalia-config" { } ''
    HOME=$TMPDIR ${noctalia} config validate ${configFile}
    mkdir -p $out/noctalia
    cp ${configFile} $out/noctalia/config.toml
  '';
in
{
  programs.noctalia = {
    enable = true;
    package = pkgs.pkgs-unstable.noctalia;
    recommendedServices.enable = true;
    # niri.service and umbriel.service publish their session environment before they report
    # ready, and graphical-session.target waits for that.
    systemd.enable = true;
  };

  services.udisks2.enable = true;

  # A changed config changes the unit, so a rebuild restarts the shell with it.
  systemd.user.services.noctalia = {
    environment.NOCTALIA_CONFIG_HOME = "${configHome}";
    serviceConfig.ExecStartPre = "-${pkgs.coreutils}/bin/rm -f %S/noctalia/settings.toml";
  };

  # External monitor brightness: Noctalia runs ddcutil, which needs /dev/i2c-* access.
  hardware.i2c.enable = true;
  environment.systemPackages = with pkgs; [
    adw-gtk3
    ddcutil
  ];

  qt = {
    enable = true;
    platformTheme = "qt5ct";
  };

  home-manager.sharedModules = [
    (
      { config, ... }:
      let
        qtctAppearance = dir: {
          Appearance = {
            color_scheme_path = "${config.xdg.configHome}/${dir}/colors/noctalia.conf";
            custom_palette = true;
            standard_dialogs = "xdgdesktopportal";
            style = "Fusion";
          };
        };
      in
      {
        services.udiskie = {
          enable = true;
          automount = true;
        };
        # Use Noctalia's Wayland-compatible tray for the removable-drive menu.
        xsession.preferStatusNotifierItems = true;

        gtk = {
          enable = true;
          colorScheme = theme.palette.mode;
          gtk4.theme = null;
          theme = {
            name = if theme.palette.mode == "light" then "adw-gtk3" else "adw-gtk3-dark";
            package = pkgs.adw-gtk3;
          };
        };

        qt = {
          enable = true;
          platformTheme.name = "qtct";
          qt5ctSettings = qtctAppearance "qt5ct";
          qt6ctSettings = qtctAppearance "qt6ct";
        };
      }
    )
  ];
}
