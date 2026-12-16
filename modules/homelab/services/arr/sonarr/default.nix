{ config, lib, ... }:
let
  service = "sonarr";
  cfg = config.homelab.services.${service};
  inherit (config) homelab;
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
      description = "HTTPS issuer URL for Sonarr's OIDC provider.";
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
      default = "Sonarr";
    };
    homepage.description = lib.mkOption {
      type = lib.types.str;
      default = "TV show collection manager";
    };
    homepage.icon = lib.mkOption {
      type = lib.types.str;
      default = "sonarr.svg";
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
        message = "Sonarr requires an HTTPS OIDC authority.";
      }
      {
        assertion = lib.versionAtLeast config.services.sonarr.package.version "5.0.0";
        message = "Sonarr native OIDC requires Sonarr version 5 or newer.";
      }
    ];

    services.${service} = {
      enable = true;
      user = homelab.mainUser.name;
      group = homelab.mainUser.group;
      environmentFiles = [ cfg.environmentFile ];
      settings = {
        auth = {
          enabled = false;
          method = "Oidc";
          required = "Enabled";
          inherit (cfg) oidcAuthority;
          oidcClientId = "sonarr";
          oidcScopes = "openid";
          trustCgnatIpAddresses = false;
        };
        server = {
          trustedNetworks = "127.0.0.1/32";
          allowedHosts = lib.concatStringsSep "," [
            cfg.url
            "localhost"
            "127.0.0.1"
          ];
        };
        update.automatically = false;
      };
    };

    # Sonarr falls back to Forms when required OIDC credentials are absent.
    systemd.services.sonarr.preStart = ''
      clientSecret="''${SONARR__AUTH__OIDCCLIENTSECRET:-}"
      userIdentifier="''${SONARR__AUTH__OIDCUSERIDENTIFIER:-}"

      if [[ -z "''${clientSecret//[[:space:]]/}" ||
            -z "''${userIdentifier//[[:space:]]/}" ]]; then
        echo "Sonarr OIDC client secret and user identifier are required" >&2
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
            proxyPass = "http://127.0.0.1:8989";
            recommendedProxySettings = false;
            proxyWebsockets = true;
            extraConfig = ''
              # Native OIDC authentication can generate large session cookies.
              proxy_buffer_size 32k;
              proxy_buffers 8 16k;
              proxy_busy_buffers_size 64k;

              # Use NGINX's validated client address and fixed public origin.
              proxy_set_header Host ${cfg.url};
              proxy_set_header X-Real-IP $remote_addr;
              proxy_set_header X-Forwarded-For $remote_addr;
              proxy_set_header X-Forwarded-Host ${cfg.url};
              proxy_set_header X-Forwarded-Proto https;
              proxy_set_header X-Forwarded-Port 443;
              proxy_set_header X-Forwarded-Server ${cfg.url};
              proxy_set_header Forwarded "";
            '';
          };
        };
        sslCertificate = "/var/lib/acme/${config.homelab.baseDomain}/fullchain.pem";
        sslCertificateKey = "/var/lib/acme/${config.homelab.baseDomain}/key.pem";
      };
    };
  };
}
