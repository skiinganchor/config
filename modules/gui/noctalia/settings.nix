{ config, theme }:
let
  centeredClock = {
    type = "clock";
    placement_width = 1920.0;
    placement_height = 1080.0;
    # cx/cy are scaled from the placement size to each monitor, so this stays centered.
    cx = 960.0;
    cy = 540.0;
    settings = {
      format = "{:%H:%M:%S}";
      center_text = true;
    };
  };
in
{
  shell = {
    font_family = theme.font;
    polkit_agent = true;
    telemetry_enabled = false;
    # Match the bar's own glyph color (the default tint is on_surface_variant in dark mode).
    app_icon_color = "on_surface";
    launch_apps_as_systemd_services = true;
    niri_overview_type_to_launch_enabled = true;
    panel = {
      launcher_position = "auto";
      clipboard_position = "auto";
      open_near_click_launcher = true;
      open_near_click_clipboard = true;
      open_near_click_control_center = true;
      open_near_click_wallpaper = true;
      open_near_click_session = true;
    };
    greeter_sync.auto_sync = true;
    window_switcher = {
      mru = true;
      style = "grid";
      current_workspace_only = true;
    };
    keyboard_layout.custom_labels = {
      "English (US)" = "EN";
      Persian = "FA";
    };
  };

  theme = {
    inherit (theme.palette) mode;
    source = "builtin";
    builtin = theme.palette.scheme;
    pure_black_dark = false;
    templates = {
      enable_builtin_templates = true;
      builtin_ids = [
        "gtk3"
        "gtk4"
        "qt"
        "kcolorscheme"
        "luciole"
      ];
    };
  };

  wallpaper.enabled = false;

  # Approximate coordinates from the public IP (via api.noctalia.dev) for weather.
  location.auto_locate = true;

  lockscreen = {
    enabled = true;
    transition = [ "fade" ];
    fingerprint = config.services.fprintd.enable;
    allow_empty_password = config.security.pam.services.login.u2f.enable;
  };

  desktop_widgets = {
    enabled = true;
    widget.clock = centeredClock // {
      # Logical pixels, not scaled by placement; the content is fitted to this box.
      box_width = 300.0;
      box_height = 300.0;
      settings.clock_style = "analog";
    };
  };

  lockscreen_widgets = {
    enabled = true;
    widget.clock = centeredClock;
  };

  idle = {
    behavior_order = [
      "lock"
      "screen-off"
      "suspend"
    ];
    behavior = {
      lock = {
        timeout = 600;
        action = "lock";
        enabled = true;
      };
      screen-off = {
        timeout = 900;
        action = "command";
        command = "grep -qx Discharging /sys/class/power_supply/BAT*/status && noctalia msg dpms-off";
        resume_command = "noctalia msg dpms-on";
        enabled = true;
      };
      suspend = {
        timeout = 1200;
        action = "command";
        command = "grep -qx Discharging /sys/class/power_supply/BAT*/status && systemctl suspend";
        enabled = true;
      };
    };
  };

  hooks.battery_discharging = [ "noctalia msg caffeine-disable" ];

  brightness.enable_ddcutil = true;

  osd.kinds = {
    media = false;
    keyboard_layout = false;
  };

  widget.clock.format = "{:%Y/%b/%d %a %H:%M:%S}";

  widget.input-volume = {
    type = "volume";
    device = "input";
  };

  widget.network.show_label = false;

  widget.tray.colorize_icons = true;

  bar.main = {
    position = "top";
    background_opacity = 1.0;
    radius = 0;
    concave_edge_corners = false;
    margin_ends = 0;
    margin_edge = 0;
    start = [
      "launcher"
      "workspaces"
      "media"
    ];
    center = [
      "caffeine"
      "notifications"
      "clock"
      "control-center"
      "session"
    ];
    end = [
      "clipboard"
      "keyboard_layout"
      "brightness"
      "volume"
      "input-volume"
      "bluetooth"
      "network"
      "battery"
      "tray"
    ];
  };
}
