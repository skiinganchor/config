{ inputs, lib, ... }:
{
  perSystem = { pkgs, system, ... }:
    lib.optionalAttrs (system == "x86_64-linux") {
      checks.hermes-agent =
        let
          package = inputs.hermes-agent.packages.${system}.default;
          shortRev = builtins.substring 0 8 inputs.hermes-agent.rev;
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

          ${package.hermesVenv}/bin/python3 -B ${./test-profiles.py}

          touch "$out"
        '';
    };
}
