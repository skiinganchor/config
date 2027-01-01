{
  config,
  lib,
  pkgs,
  ...
}:
let
  service = "lidarr";
  cfg = config.homelab.services.${service};
  inherit (config) homelab;
  # PR #6304 head. The frontend and NuGet locks match this source revision.
  lidarrPr =
    (pkgs.lidarr.override {
      buildDotnetModule =
        fn:
        pkgs.buildDotnetModule (
          final:
          let
            args = fn final;
          in
          args
          // {
            nugetDeps = ./deps.json;
            dotnet-sdk = pkgs.dotnetCorePackages.sdk_10_0;
            dotnet-runtime = pkgs.dotnetCorePackages.aspnetcore_10_0;
            dotnetFlags = map (lib.replaceStrings [ "net8.0" ] [ "net10.0" ]) args.dotnetFlags;
            preCheck = lib.replaceStrings [ "net8.0" "ln -s --" ] [ "net10.0" "ln -sf --" ] args.preCheck;
            postInstall = lib.replaceStrings [ "ln -s --" ] [ "ln -sf --" ] args.postInstall;
          }
        );
    }).overrideAttrs
      (
        final: old: {
          version = "4.0.0.5379";
          versionForDotnet = "4.0.0.5379";
          src = pkgs.fetchFromGitHub {
            owner = "Lidarr";
            repo = "Lidarr";
            rev = "0ca6cb87b318afd319687ab8b75d01303ead8a78";
            hash = "sha256-eNeoxbX2fkzAGtNWOEOp9WGorBXhqQ8fQPSfabw51lo=";
          };
          # The custom Lidarr source already includes the Jellyfin fixes broken on 30 Dec 2026
          patches = [ ];
          postPatch = "mv src/NuGet.config NuGet.Config; rm global.json";
          passthru = old.passthru // {
            frontend = old.passthru.frontend.overrideAttrs {
              inherit (final) src;
              postPatch = "mv src/NuGet.config NuGet.Config; rm global.json";
              yarnOfflineCache = pkgs.fetchYarnDeps {
                yarnLock = "${final.src}/yarn.lock";
                hash = "sha256-wNCTfApRJyGa/gT0gcb7ZFk8FE+SmDd7niwxCB1swZM=";
              };
            };
          };
        }
      );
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
      description = "HTTPS issuer URL for Lidarr's OIDC provider.";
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
      default = "Lidarr";
    };
    homepage.description = lib.mkOption {
      type = lib.types.str;
      default = "Music collection manager";
    };
    homepage.icon = lib.mkOption {
      type = lib.types.str;
      default = "lidarr.svg";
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
        message = "Lidarr requires an HTTPS OIDC authority.";
      }
    ];

    services.${service} = {
      enable = true;
      user = homelab.mainUser.name;
      group = homelab.mainUser.group;
      package = lidarrPr;
      environmentFiles = [ cfg.environmentFile ];
      settings = {
        auth = {
          enabled = false;
          method = "Oidc";
          required = "Enabled";
          inherit (cfg) oidcAuthority;
          oidcClientId = "lidarr";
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

    # Lidarr falls back to Forms when required OIDC credentials are absent.
    systemd.services.lidarr.preStart = ''
      clientSecret="''${LIDARR__AUTH__OIDCCLIENTSECRET:-}"
      userIdentifier="''${LIDARR__AUTH__OIDCUSERIDENTIFIER:-}"

      if [[ -z "''${clientSecret//[[:space:]]/}" ||
            -z "''${userIdentifier//[[:space:]]/}" ]]; then
        echo "Lidarr OIDC client secret and user identifier are required" >&2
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
            proxyPass = "http://127.0.0.1:8686";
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
