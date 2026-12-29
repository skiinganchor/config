_: {
  perSystem =
    { pkgs, lib, ... }:
    let
      mockRoot = "/ambidextrous-test";
      mockLib = lib // {
        getExe = package: "${package}/bin/${if package == "${mockRoot}/umbriel" then "umbriel" else "jq"}";
      };
      mockPkgs = {
        writeShellScriptBin = _name: text: { inherit text; };
        coreutils = "${mockRoot}/coreutils";
        systemd = "${mockRoot}/systemd";
        gnused = "${mockRoot}/gnused";
        glib = "${mockRoot}/glib";
        libnotify = "${mockRoot}/libnotify";
        jq = "${mockRoot}/jq";
      };
      module = import ./ambidextrous-weekly-switch.nix {
        lib = mockLib;
        pkgs = mockPkgs;
        umbrielPackage = "${mockRoot}/umbriel";
        homelab.ambidextrousWeeklySwitch = {
          enable = true;
          notify = true;
        };
      };
      script = pkgs.writeText "ambidextrous-weekly-switch-test-script" (builtins.head module.config.content.home.packages)
      .text;
    in
    {
      checks.ambidextrous-weekly-switch = pkgs.runCommand "ambidextrous-weekly-switch-test" { } ''
        ${pkgs.python3}/bin/python3 ${./test-ambidextrous-weekly-switch.py} \
          ${script} ${pkgs.bash}/bin/bash ${pkgs.jq}/bin/jq ${pkgs.gnused}/bin/sed \
          ${pkgs.coreutils}/bin/mkdir
        touch "$out"
      '';
    };
}
