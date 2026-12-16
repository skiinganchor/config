{
  config,
  lib,
  pkgs,
  ...
}:
let
  service = "radarr";
  cfg = config.homelab.services.${service};
  homelab = config.homelab;
in
{
  options.homelab.services.${service} = {
    enable = lib.mkEnableOption service;
    healthCheck = import ../../../monitoring/health-check-option.nix {
      inherit lib;
      path = "/ping";
    };
    configDir = lib.mkOption {
      type = lib.types.str;
      default = "/var/lib/${service}";
    };
    url = lib.mkOption {
      type = lib.types.str;
      default = "${service}.${homelab.baseDomain}";
    };
    oidcAuthority = lib.mkOption {
      type = lib.types.str;
      description = "HTTPS issuer URL for Radarr's OIDC provider.";
    };
    environmentFile = lib.mkOption {
      type = lib.types.path;
      description = "Environment file containing the OIDC client secret and authorized user identifier.";
    };
    homepage.siteMonitor = import ../../homepage/site-monitor-option.nix {
      inherit lib;
      inherit (cfg) url;
    };
    homepage.name = lib.mkOption {
      type = lib.types.str;
      default = "Radarr";
    };
    homepage.description = lib.mkOption {
      type = lib.types.str;
      default = "Movie collection manager";
    };
    homepage.icon = lib.mkOption {
      type = lib.types.str;
      default = "radarr.svg";
    };
    homepage.category = lib.mkOption {
      type = lib.types.str;
      default = "Arr";
    };
  };
  config = lib.mkIf cfg.enable {
    assertions = [
      {
        assertion = lib.hasPrefix "https://" cfg.oidcAuthority && cfg.oidcAuthority != "https://";
        message = "Radarr requires an HTTPS OIDC authority.";
      }
    ];

    services.${service} = {
      enable = true;
      # TODO: Return to stable after verifying the deployed version is not newer.
      package = pkgs.pkgs-unstable.radarr;
      user = homelab.mainUser.name;
      group = homelab.mainUser.group;
      environmentFiles = [ cfg.environmentFile ];
      settings.auth = {
        enabled = false;
        method = "Oidc";
        required = "Enabled";
        oidcAuthority = cfg.oidcAuthority;
        oidcClientId = "radarr";
        oidcScopes = "openid";
        trustCgnatIpAddresses = false;
      };
      settings.server.trustedNetworks = "127.0.0.1/32";
      settings.update.automatically = false;
    };

    # Radarr otherwise falls back to Forms when OIDC settings are incomplete.
    systemd.services.radarr.preStart = ''
      clientSecret="''${RADARR__AUTH__OIDCCLIENTSECRET:-}"
      userIdentifier="''${RADARR__AUTH__OIDCUSERIDENTIFIER:-}"
      if [[ -z "''${clientSecret//[[:space:]]/}" || -z "''${userIdentifier//[[:space:]]/}" ]]; then
        echo "Radarr OIDC client secret and user identifier are required" >&2
        exit 1
      fi
    '';

    services.nginx = {
      virtualHosts."${cfg.url}" = {
        forceSSL = true;
        # uses security.acme instead
        enableACME = false;
        extraConfig = ''
          # Add HSTS header to force HTTPS
          add_header Strict-Transport-Security "max-age=63072000; includeSubDomains; preload" always;

          # Add X-XSS-Protection header for additional XSS protection
          add_header X-XSS-Protection "1; mode=block" always;
        '';
        locations = {
          "= /ping" = {
            proxyPass = config.services.nginx.virtualHosts."${cfg.url}".locations."/".proxyPass;
            extraConfig = ''
              auth_request off;
              ${lib.optionalString (
                homelab.monitoring.healthCheckAllowFile != null
              ) "include ${homelab.monitoring.healthCheckAllowFile};"}
              deny all;
              proxy_set_header X-User "";
              proxy_set_header X-Email "";
              proxy_set_header X-Remote-User "";
              proxy_set_header X-Forwarded-User "";
              proxy_set_header X-Forwarded-Email "";
              proxy_set_header X-Auth-Request-User "";
              proxy_set_header X-Auth-Request-Email "";
              proxy_cache off;
              proxy_intercept_errors off;
              add_header Cache-Control "no-store" always;
              add_header Strict-Transport-Security "max-age=63072000; includeSubDomains; preload" always;
              add_header X-XSS-Protection "1; mode=block" always;
            '';
          };
          "/" = {
            proxyPass = "http://127.0.0.1:7878";
            proxyWebsockets = true;
            extraConfig = ''
              # Native OIDC authentication can generate large session cookies.
              proxy_buffer_size 32k;
              proxy_buffers 8 16k;
              proxy_busy_buffers_size 64k;
            '';
          };
        };
        sslCertificate = "/var/lib/acme/${config.homelab.baseDomain}/fullchain.pem";
        sslCertificateKey = "/var/lib/acme/${config.homelab.baseDomain}/key.pem";
      };
    };
  };
}
