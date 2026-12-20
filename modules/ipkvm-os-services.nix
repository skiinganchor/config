{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.services.ipkvm-os-services;
in
{
  options.services.ipkvm-os-services = {
    enable = lib.mkEnableOption "IP-KVM OS Services";
    user = lib.mkOption {
      type = lib.types.str;
      description = "Desktop user allowed to run the capture helper and service.";
    };
    package = lib.mkOption {
      type = lib.types.package;
      description = "IP-KVM OS Services package with its libdrmtap helper.";
    };
  };

  config = lib.mkIf cfg.enable {
    users.groups.ipkvm-capture = { };
    users.users.${cfg.user}.extraGroups = [ "ipkvm-capture" ];
    security.wrappers.drmtap-helper = {
      source = "${cfg.package.libdrmtap}/libexec/drmtap-helper";
      owner = "root";
      group = "ipkvm-capture";
      permissions = "0750";
      capabilities = "cap_sys_admin+ep";
    };

    # Keep upstream's 70- prefix so uaccess is set before 71-seat.rules.
    services.udev.packages = [
      (pkgs.runCommand "ipkvm-udev-rules" { } ''
        install -Dm644 ${cfg.package.src}/packaging/linux/70-ipkvm-os-services.rules \
          "$out/lib/udev/rules.d/70-ipkvm-os-services.rules"
      '')
    ];

    environment.systemPackages = [ cfg.package ];
    systemd.user.services.ipkvm-os-services = {
      description = "IP-KVM OS Services";
      after = [ "graphical-session.target" ];
      wantedBy = [ "graphical-session.target" ];
      partOf = [ "graphical-session.target" ];
      unitConfig.ConditionUser = cfg.user;
      path = [ pkgs.zenity ];
      serviceConfig = {
        ExecStart = "${lib.getExe cfg.package} --run";
        Restart = "on-failure";
        RestartSec = "5s";
        KillMode = "mixed";
        TimeoutStopSec = 10;
      };
    };
  };
}
