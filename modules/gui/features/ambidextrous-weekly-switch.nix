{
  lib,
  pkgs,
  homelab,
  umbrielPackage,
  ...
}:

let
  script = pkgs.writeShellScriptBin "ambidextrous-weekly-switch" ''
    set -euo pipefail

    # Continuous weeks since the epoch, with the boundary at Monday 00:00 UTC.
    # ISO week numbers would repeat the parity at the end of a 53-week year.
    days=$(( $(${pkgs.coreutils}/bin/date +%s) / 86400 ))
    parity=$(( (days + 3) / 7 % 2 ))

    if [ "$parity" = 1 ]; then
      desired=true
      mouseMode=Left-handed
    else
      desired=false
      mouseMode=Right-handed
    fi

    ${lib.optionalString (umbrielPackage != null) ''
      if ${pkgs.systemd}/bin/systemctl --user is-active --quiet umbriel.service; then
        # Umbriel publishes its socket to the user manager before reporting READY.
        # Read it afresh: a compositor restart creates a different socket.
        socket=$(${pkgs.systemd}/bin/systemctl --user show-environment | ${pkgs.gnused}/bin/sed -n 's/^UMBRIEL_SOCKET=//p')

        if [ -z "$socket" ] || [ ! -S "$socket" ]; then
          echo "ambidextrous-weekly-switch: active Umbriel session has no IPC socket" >&2
          exit 1
        fi

        export UMBRIEL_SOCKET="$socket"

        query=$(${lib.getExe umbrielPackage} config get input.mouse.left_handed --json)

        values=$(printf '%s\n' "$query" | ${lib.getExe pkgs.jq} -esr '
          if length == 1 and (.[0] | type) == "object" then .[0] else error("invalid Umbriel config response") end |
          if has("value") and has("override") and (.override | type) == "boolean"
          and ((.value | type) == "boolean" or (.value == null and .override == false))
          then "\(.value) \(.override)" else error("invalid Umbriel config response") end
        ')

        read -r current overridden <<< "$values"

        if [ "$current" != "$desired" ] || [ "$overridden" != true ]; then
          ${lib.getExe umbrielPackage} config set input.mouse.left_handed "$desired"
        fi

        ${lib.optionalString homelab.ambidextrousWeeklySwitch.notify ''
          # Notify only when the weekly mouse mode changes,
          # not when restoring an override after login.
          stateDir="''${XDG_STATE_HOME:-$HOME/.local/state}/ambidextrous-weekly-switch"
          stateFile="$stateDir/mode"

          ${pkgs.coreutils}/bin/mkdir -p "$stateDir"

          previous=""
          if [ -f "$stateFile" ]; then
            previous=$(<"$stateFile")
          fi

          if [ "$previous" != "$desired" ]; then
            printf '%s\n' "$desired" > "$stateFile"

            if [ "$previous" = true ] || [ "$previous" = false ]; then
              ${pkgs.libnotify}/bin/notify-send "Mouse mode: $mouseMode" || true
            fi
          fi
        ''}

        exit 0

      elif ${pkgs.systemd}/bin/systemctl --user is-active --quiet gnome-session.target; then
    ''}

    ${lib.optionalString (umbrielPackage == null) ''
      if ${pkgs.systemd}/bin/systemctl --user is-active --quiet gnome-session.target; then
    ''}

      current=$(${pkgs.glib}/bin/gsettings get org.gnome.desktop.peripherals.mouse left-handed)

      if [ "$current" = "$desired" ]; then
        exit 0
      fi

      ${pkgs.glib}/bin/gsettings set org.gnome.desktop.peripherals.mouse left-handed "$desired"

    else
      # Timers may run while logged out or in a different desktop.
      exit 0
    fi

    ${lib.optionalString homelab.ambidextrousWeeklySwitch.notify ''
      ${pkgs.libnotify}/bin/notify-send "Mouse mode: $mouseMode" || true
    ''}
  '';
in
{
  config = lib.mkIf homelab.ambidextrousWeeklySwitch.enable {
    home.packages = [ script ];

    systemd.user.services.ambidextrous-weekly-switch = {
      Unit = {
        Description = "Synchronize primary mouse handedness";
        After = [
          "graphical-session.target"
        ]
        ++ lib.optionals (umbrielPackage != null) [ "umbriel.service" ];
      };
      Service = {
        Type = "oneshot";
        ExecStart = "${lib.getExe script}";
      };
      Install.WantedBy = [
        "graphical-session.target"
      ]
      ++ lib.optionals (umbrielPackage != null) [ "umbriel.service" ];
    };

    systemd.user.timers.ambidextrous-weekly-switch = {
      Unit.Description = "Synchronize mouse handedness every Monday at 00:00 UTC";
      Timer = {
        OnCalendar = "Mon *-*-* 00:00:00 UTC";
        Persistent = true;
      };
      Install.WantedBy = [ "timers.target" ];
    };
  };
}
