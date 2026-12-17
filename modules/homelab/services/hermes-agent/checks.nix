{
  inputs,
  lib,
  self,
  ...
}:
{
  perSystem =
    { pkgs, system, ... }:
    lib.optionalAttrs (system == "x86_64-linux") {
      checks.hermes-agent =
        let
          package = inputs.hermes-agent.packages.${system}.default;
          shortRev = builtins.substring 0 8 inputs.hermes-agent.rev;
          testSource = lib.fileset.toSource {
            root = ./.;
            fileset = lib.fileset.unions [
              ./test-profiles.py
              ./prepare-profile.py
              ./reconcile-cron-jobs.py
            ];
          };
        in
        pkgs.runCommand "hermes-agent-smoke-test" { } ''
          export HOME="$TMPDIR/home"
          export HERMES_HOME="$HOME/.hermes"
          export HERMES_MANAGED=NixOS

          mkdir -p "$HERMES_HOME"

          ${package}/bin/hermes --version > version.log
          grep -F ${shortRev} version.log

          ${package}/bin/hermes update > update.log 2>&1 || true
          cat update.log
          grep -Fi 'managed by nixos' update.log

          ${package.hermesVenv}/bin/python3 -B ${testSource}/test-profiles.py

          touch "$out"
        '';

      checks.gatus-config =
        let
          configFile = self.nixosConfigurations.alertson.config.services.gatus.configFile;
        in
        pkgs.runCommand "gatus-config-regression-test" { } ''
          config=${configFile}

          for endpoint in \
            'name: aurral' 'url: https://aurral.tapirus.cc/api/health/live' \
            'name: bazarr' 'url: https://bazarr.tapirus.cc/api/system/ping' \
            'name: lidarr' 'url: https://lidarr.tapirus.cc/ping' \
            'name: navidrome' 'url: https://navidrome.tapirus.cc/ping' \
            'name: prowlarr' 'url: https://prowlarr.tapirus.cc/ping' \
            'name: radarr' 'url: https://radarr.tapirus.cc/ping' \
            'name: slskd' 'url: https://slskd.tapirus.cc/health' \
            'name: sonarr' 'url: https://sonarr.tapirus.cc/ping'
          do
            grep -F -- "$endpoint" "$config"
          done

          test "$(grep -c 'ignore-redirect: true' "$config")" -eq 8
          test "$(grep -c "\[STATUS\] == 200" "$config")" -eq 8

          # Legacy availability checks remain, while disabled/self services do not.
          grep -F 'name: grafana' "$config"
          grep -F '[STATUS] < 500' "$config"
          ! grep -F 'name: gatus' "$config"
          ! grep -F 'name: jetkvm' "$config"

          touch "$out"
        '';
    };
}
