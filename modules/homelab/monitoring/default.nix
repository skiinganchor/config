{ config, lib, ... }:
{
  options.homelab.monitoring = {
    healthCheckAllowFile = lib.mkOption {
      type = lib.types.nullOr lib.types.path;
      default = null;
      description = "Nginx include granting the monitoring host access to restricted health routes.";
    };
    resolveReverseProxyLocally = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "Resolve this machine's Nginx virtual hosts to loopback for local monitoring requests.";
    };
  };

  config.networking.hosts."127.0.0.1" =
    lib.optionals config.homelab.monitoring.resolveReverseProxyLocally (
      builtins.attrNames config.services.nginx.virtualHosts
    );
}
