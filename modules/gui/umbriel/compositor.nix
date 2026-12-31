{
  inputs,
  config,
  lib,
  pkgs,
  ...
}:
let
  theme = import ../theme.nix { inherit pkgs; };
in
{
  programs.umbriel = {
    enable = true;
    portalPackage = pkgs.pkgs-unstable.xdg-desktop-portal-umbriel;
    package = inputs.wrapper-modules.wrappers.umbriel.wrap {
      inherit pkgs;
      package = pkgs.pkgs-unstable.umbriel;
      settings = {
        general = {
          show_cheatsheet = false;
          # Lets Noctalia's notification actions and launcher activate windows.
          focus_on_activate = true;
        };

        input = {
          cursor = {
            inherit (theme.cursor) theme size;
          };
          # Add JetKVM with right Alt Mod remapping
          device = [
            {
              name = "JetKVM USB Emulation Device";
              options = lib.concatStringsSep "," (
                lib.filter (option: option != "") [
                  theme.xkb.options
                  "altwin:swap_ralt_rwin"
                ]
              );
            }
          ];
          keyboard = {
            inherit (theme.xkb) layout variant options;
            numlock_toggle = true;
            track_layout = "window";
            repeat_rate = 40;
            repeat_delay = 600;
          };
          touchpad = {
            tap = true;
            disable_while_typing = true;
            click_method = "button_areas";
          };
          mouse.accel_profile = "flat";
        };

        keybinds =
          (import ./binds.nix {
            inherit lib pkgs;
            noctalia = lib.getExe config.programs.noctalia.package;
          })
          // {
            "Print" = {
              action = "spawn ${lib.getExe config.programs.noctalia.package} msg screenshot-region --annotate";
              repeat = false;
            };
          };

        layout = {
          gap = 10;
          extent_presets = [
            0.333333
            0.5
            0.666667
          ];
          scrolling = {
            center_focused = "always";
            default_extent_fraction = 0.5;
          };
        };

        appearance = {
          border_width = 2;
          corner_radius = 12;
          shadow = {
            enabled = true;
            softness = 20;
            offset_x = 0;
            offset_y = 4;
          };
        };

        colors = {
          border = {
            focused = theme.palette.accent;
            unfocused = theme.palette.outline;
          };
          shadow = "#00000040";
          overview.background_tint = "#303030";
        };

        window_rule = [
          {
            match.app_id = [
              "^com\\.saivert\\.pwvucontrol$"
              "^nm-connection-editor$"
              "^floating\\."
            ];
            default_floating = true;
          }
          {
            # Fits the laptop panel (1536x960 logical) and leaves room for the layout preview.
            match.app_id = "^wdisplays$";
            default_floating = true;
            default_floating_size_px = {
              width = 1100;
              height = 760;
            };
          }
          {
            match.app_id = "^dev\\.noctalia\\.Noctalia$";
            default_floating = true;
            default_floating_size_px = {
              width = 1080;
              height = 920;
            };
          }
          {
            match.app_id = [
              "^chromium-browser$"
              "^Spotify$"
              "^kitty$"
            ];
            default_maximize = true;
          }
        ];
      };
    };
  };

  # The running umbriel keeps watching the store config it was started with, so without this
  # a rebuild only reaches the next session.
  home-manager.sharedModules = [
    (
      { lib, ... }:
      let
        umbriel = config.programs.umbriel.package;
      in
      {
        home.activation.reloadUmbrielConfig = lib.hm.dag.entryAfter [ "reloadSystemd" ] ''
          umbrielSocket=$(${pkgs.systemd}/bin/systemctl --user show-environment 2>/dev/null \
            | ${pkgs.gnused}/bin/sed -n 's/^UMBRIEL_SOCKET=//p' || true)
          if [[ -S $umbrielSocket ]]; then
            UMBRIEL_SOCKET=$umbrielSocket run ${lib.getExe umbriel} config-replace ${umbriel}/umbriel.toml \
              || warnEcho "umbriel did not accept the new config"
          fi
        '';
      }
    )
  ];
}
