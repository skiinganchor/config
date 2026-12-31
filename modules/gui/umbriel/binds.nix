{
  lib,
  pkgs,
  noctalia,
}:
let
  spawn = package: args: "spawn ${lib.escapeShellArgs ([ (lib.getExe package) ] ++ args)}";
  msg =
    args:
    "spawn ${
      lib.escapeShellArgs (
        [
          noctalia
          "msg"
        ]
        ++ args
      )
    }";

  volumeUp = msg [
    "volume-up"
    "1"
  ];
  volumeDown = msg [
    "volume-down"
    "1"
  ];
  mute = msg [ "volume-mute" ];
  micMute = msg [ "mic-mute" ];
  brightness =
    direction:
    msg [
      "brightness-${direction}"
      "*"
      "5%"
    ];
  media =
    action:
    msg [
      "media"
      action
    ];

  workspaceBinds = lib.mergeAttrsList (
    map (key: {
      "Mod+${toString key}" = "workspace-switch --index ${toString key}";
      "Mod+Shift+${toString key}" = "column-move-to-workspace --index ${toString key}";
    }) (lib.range 1 5)
  );
in
workspaceBinds
// {
  "Mod+Return" = spawn pkgs.kitty [ ];
  "Mod+Space" = msg [
    "panel-toggle"
    "launcher"
  ];
  "Mod+Comma" = msg [ "settings-toggle" ];
  "Mod+E" = spawn pkgs.pkgs-unstable.luciole [ ];
  "Mod+Escape" = msg [
    "panel-toggle"
    "session"
  ];
  "Mod+grave" = msg [
    "session"
    "lock"
  ];
  "Mod+Shift+S" = msg [
    "session"
    "lock-and-suspend"
  ];
  "Mod+Q" = "window-close";
  "Mod+Tab" = "overview-toggle";
  "Alt+Tab" = msg [
    "window-switcher"
    "hold"
    "workspace"
  ];
  "Alt+Shift+Tab" = msg [
    "window-switcher"
    "hold"
    "workspace"
    "reverse"
  ];
  # Extra KVM-friendly window switching
  "Alt+J" = msg [
    "window-switcher"
    "workspace"
  ];
  "Alt+Shift+J" = msg [
    "window-switcher"
    "workspace"
    "reverse"
  ];
  "Mod+Shift+Tab" = "window-focus-switch-floating";
  "Mod+Shift+Slash" = "cheatsheet-toggle";
  "Mod+P" = spawn pkgs.wdisplays [ ];

  "Mod+F" = "window-toggle-maximize";
  "Mod+G" = "window-toggle-fullscreen";
  "Mod+Shift+F" = "window-toggle-floating";
  "Mod+C" = "column-center";
  "Mod+Shift+C" = msg [ "caffeine-toggle" ];
  "Mod+R" = "window-cycle-primary-extent";
  "Mod+W" = "column-toggle-tabbed";
  "Mod+Shift+Space" = "workspace-set-layout toggle scrolling dwindle master";
  "Mod+Ctrl+BracketLeft" = "column-focus-tab-previous";
  "Mod+Ctrl+BracketRight" = "column-focus-tab-next";
  "Mod+BracketLeft" = "window-consume-or-expel-left";
  "Mod+BracketRight" = "window-consume-or-expel-right";

  # Vim directions: left, down, up, right.
  "Mod+H" = "window-focus-left";
  "Mod+J" = "window-focus-down";
  "Mod+K" = "window-focus-up";
  "Mod+L" = "window-focus-right";

  # Shift moves the focused window or column in the same direction.
  "Mod+Shift+H" = "column-move-left";
  "Mod+Shift+J" = "window-move-down";
  "Mod+Shift+K" = "window-move-up";
  "Mod+Shift+L" = "column-move-right";

  # Ctrl resizes: grow right/down, shrink left/up.
  "Mod+Ctrl+H" = "window-modify-primary-extent -0.05";
  "Mod+Ctrl+J" = "window-modify-secondary-extent +0.05";
  "Mod+Ctrl+K" = "window-modify-secondary-extent -0.05";
  "Mod+Ctrl+L" = "window-modify-primary-extent +0.05";

  # Vim paging: U/D changes workspace; Shift sends the column.
  "Mod+U" = "workspace-previous";
  "Mod+D" = "workspace-next";
  "Mod+Shift+U" = "column-move-to-workspace-previous";
  "Mod+Shift+D" = "column-move-to-workspace-next";

  # Previous/next monitor; Shift sends the window.
  "Mod+Ctrl+P" = "output-focus-previous";
  "Mod+Ctrl+N" = "output-focus-next";
  "Mod+Ctrl+Shift+P" = "window-move-to-output-previous";
  "Mod+Ctrl+Shift+N" = "window-move-to-output-next";

  "Mod+F12" = volumeUp;
  "Mod+F11" = volumeDown;
  "Mod+F10" = mute;
  "Mod+V" = micMute;
  "XF86AudioRaiseVolume" = volumeUp;
  "XF86AudioLowerVolume" = volumeDown;
  "XF86AudioMute" = mute;
  "XF86AudioMicMute" = micMute;
  "Mod+F1" = brightness "down";
  "Mod+F2" = brightness "up";
  "XF86MonBrightnessUp" = brightness "up";
  "XF86MonBrightnessDown" = brightness "down";

  "Mod+Ctrl+Right" = media "next";
  "Mod+Ctrl+Down" = media "toggle";
  "Mod+Ctrl+Left" = media "previous";
  "Mod+Ctrl+Up" = media "stop";
  "XF86AudioNext" = media "next";
  "XF86AudioPlay" = media "toggle";
  "XF86AudioPrev" = media "previous";
  "XF86AudioStop" = media "stop";
}
