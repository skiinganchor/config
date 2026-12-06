{ config, lib, ... }:
let
  service = "gatus";
  cfg = config.homelab.services.${service};
  homelab = config.homelab;
  port = 8080;
in
{
  options.homelab.services.${service} = {
    enable = lib.mkEnableOption service;
    url = lib.mkOption {
      type = lib.types.str;
      default = "status.${homelab.baseDomain}";
    };
    homepage.siteMonitor = import ../homepage/site-monitor-option.nix { inherit lib; inherit (cfg) url; };
    homepage.name = lib.mkOption {
      type = lib.types.str;
      default = "Gatus";
    };
    homepage.description = lib.mkOption {
      type = lib.types.str;
      default = "Automated service health dashboard";
    };
    homepage.icon = lib.mkOption {
      type = lib.types.str;
      default = "gatus.svg";
    };
    homepage.category = lib.mkOption {
      type = lib.types.str;
      default = "Observability";
    };
  };

  config = lib.mkIf cfg.enable {
    services.gatus = {
      enable = true;
      settings.web = {
        address = "127.0.0.1";
        inherit port;
      };
    };

    services.nginx.virtualHosts."${cfg.url}" = {
      forceSSL = true;
      enableACME = false;
      sslCertificate = "/var/lib/acme/${homelab.baseDomain}/fullchain.pem";
      sslCertificateKey = "/var/lib/acme/${homelab.baseDomain}/key.pem";
      extraConfig = ''
        add_header Strict-Transport-Security "max-age=63072000; includeSubDomains; preload" always;
      '';
      locations."/".proxyPass = "http://127.0.0.1:${toString port}";
    };
  };
}
