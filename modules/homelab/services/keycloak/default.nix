{
  config,
  lib,
  pkgs,
  ...
}:
let
  service = "keycloak";
  cfg = config.homelab.services.${service};
  inherit (config) homelab;
  oauth2Enabled = cfg.oauth2ProxyEnvFile != null;
  # Apply authentication and derive the redirect allowlist from the same
  # enabled services and their existing virtual host options.
  consumerIdentities = {
    lidarr = "user";
    navidrome = "preferred-username";
    prowlarr = "user";
    slskd = "none";
  };
  enabledConsumers = lib.filterAttrs (
    name: _: homelab.services.${name}.enable or false
  ) consumerIdentities;
  consumers = lib.mapAttrs' (
    name: identity: lib.nameValuePair homelab.services.${name}.url identity
  ) enabledConsumers;
  consumerHosts = builtins.attrNames consumers;
  oauth2Nginx = import ./oauth2-nginx.nix { inherit config consumerHosts pkgs; };
in
{
  options.homelab.services.${service} = {
    enable = lib.mkEnableOption service;
    url = lib.mkOption {
      type = lib.types.str;
      default = "friend.${homelab.baseDomain}";
    };
    homepage.siteMonitor = import ../homepage/site-monitor-option.nix {
      inherit lib;
      inherit (cfg) url;
    };
    homepage.name = lib.mkOption {
      type = lib.types.str;
      default = "Keycloak";
    };
    homepage.description = lib.mkOption {
      type = lib.types.str;
      default = "Open Source Identity and Access Management";
    };
    homepage.icon = lib.mkOption {
      type = lib.types.str;
      default = "keycloak.svg";
    };
    homepage.category = lib.mkOption {
      type = lib.types.str;
      default = "Services";
    };
    oauth2ProxyEnvFile = lib.mkOption {
      type = lib.types.nullOr lib.types.path;
      default = null;
      example = lib.literalExpression ''
        pkgs.writeText "oauth2proxy-envfile" '''
          OAUTH2_PROXY_CLIENT_SECRET=foobar
          OAUTH2_PROXY_COOKIE_SECRET=barfoo
        '''
      '';
    };
  };
  config = lib.mkMerge [
    {
      assertions = [
        {
          assertion = consumerHosts == [ ] || (cfg.enable && oauth2Enabled);
          message = "OAuth2 Proxy consumers require Keycloak and its OAuth2 Proxy environment file.";
        }
        {
          assertion =
            !(cfg.enable && oauth2Enabled)
            ||
              lib.all (
                host:
                host != homelab.baseDomain
                && lib.hasSuffix ".${homelab.baseDomain}" host
                && builtins.match "[a-z0-9-]+(\\.[a-z0-9-]+)+" host != null
              ) ([ cfg.url ] ++ consumerHosts)
              && !(lib.elem cfg.url consumerHosts)
              && builtins.length consumerHosts == builtins.length (builtins.attrNames enabledConsumers);
          message = "OAuth2 Proxy requires distinct DNS virtual hosts under the shared cookie domain.";
        }
      ];
    }
    (lib.mkIf (cfg.enable && oauth2Enabled) {
      services = {
        oauth2-proxy = {
          enable = true;
          keyFile = cfg.oauth2ProxyEnvFile;
          reverseProxy = true;
          trustedProxyIP = [ "127.0.0.1" ];
          provider = "keycloak-oidc";
          oidcIssuerUrl = "https://${cfg.url}/realms/sacred";
          redirectURL = "https://${cfg.url}/oauth2/callback";
          cookie = {
            expire = "672h";
            refresh = "1h";
            secure = true;
            httpOnly = true;
            domain = ".${homelab.baseDomain}";
          };
          httpAddress = "127.0.0.1:4192";
          clientID = "oauth2-proxy";
          upstream = [ "http://[::]:0/" ];
          scope = "openid profile email";
          email.domains = [ "*" ];
          # Emit X-Auth-Request-User/Email on /oauth2/auth so the nginx
          # auth_request_set picks them up and forwards as X-User/X-Email
          # to backends like Navidrome that do reverse-proxy auth.
          setXauthrequest = true;
          extraConfig = {
            skip-provider-button = true;
            whitelist-domain = [ cfg.url ] ++ consumerHosts;
            code-challenge-method = "S256";
            cookie-csrf-per-request = true;
            cookie-csrf-per-request-limit = 8;
          };
        };

        nginx = {
          additionalModules = [ pkgs.nginxModules.njs ];
          commonHttpConfig = oauth2Nginx.httpConfig;
          virtualHosts = lib.mapAttrs (_: oauth2Nginx.consumer) consumers;
        };
      };
    })
    (lib.mkIf cfg.enable {
      environment.systemPackages = [
        pkgs.keycloak
        pkgs.custom_keycloak_themes.custom
      ];
      nixpkgs.overlays = [
        (_final: _prev: {
          custom_keycloak_themes = {
            custom = pkgs.callPackage ./theme.nix { };
          };
        })
      ];

      services.${service} = {
        enable = true;
        database.type = "mariadb";
        settings = {
          spi-theme-static-max-age = "-1";
          spi-theme-cache-themes = false;
          spi-theme-cache-templates = false;
          http-port = 8821;
          hostname = cfg.url;
          hostname-strict = false;
          hostname-strict-https = false;
          proxy-headers = "xforwarded";
          http-enabled = true;
        };
        themes = {
          custom = pkgs.custom_keycloak_themes.custom;
        };
      };

      systemd.services.${service}.serviceConfig.TimeoutStartSec = "5min";

      services.nginx = {
        virtualHosts."${cfg.url}" = {
          forceSSL = true;
          # uses security.acme instead
          enableACME = false;
          extraConfig = ''
            ${lib.optionalString oauth2Enabled "large_client_header_buffers 4 16k;"}

            # Add HSTS header to force HTTPS
            add_header Strict-Transport-Security "max-age=63072000; includeSubDomains; preload" always;

            # Add X-XSS-Protection header for additional XSS protection
            add_header X-XSS-Protection "1; mode=block" always;
          '';
          locations = lib.optionalAttrs oauth2Enabled oauth2Nginx.browserLocations // {
            "/" = {
              proxyPass = "http://127.0.0.1:${toString config.services.${service}.settings.http-port}";
            }
            // lib.optionalAttrs oauth2Enabled {
              recommendedProxySettings = false;
              extraConfig = oauth2Nginx.forwardedHeaders cfg.url;
            };
          };
          sslCertificate = "/var/lib/acme/${config.homelab.baseDomain}/fullchain.pem";
          sslCertificateKey = "/var/lib/acme/${config.homelab.baseDomain}/key.pem";
        };
      };
    })
  ];
}
