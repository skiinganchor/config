{
  config,
  lib,
  pkgs,
  ...
}:
let
  service = "aurral";
  cfg = config.homelab.services.${service};
  inherit (config) homelab;

in
{
  options.homelab.services.${service} = {
    enable = lib.mkEnableOption service;
    healthCheck = import ../../../monitoring/health-check-option.nix {
      inherit lib;
      path = "/api/health/live";
    };
    configDir = lib.mkOption {
      type = lib.types.str;
      default = "/var/lib/${service}";
    };
    downloadDir = lib.mkOption {
      type = lib.types.externalPath;
      default = "/mnt/media/music/aurral";
      description = ''
        Default writable Library folder for Aurral-managed downloads and flows.
        A saved path in Aurral's web interface takes precedence.
      '';
    };
    url = lib.mkOption {
      type = lib.types.str;
      default = "${service}.${homelab.baseDomain}";
    };
    port = lib.mkOption {
      type = lib.types.port;
      default = 3001;
    };
    directories = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ "/mnt/media/music" ];
      description = "Additional directories exposed to Aurral, whose backing mounts it must wait for.";
    };
    environment = lib.mkOption {
      type = lib.types.attrsOf lib.types.str;
      default = {
        TRUST_PROXY = "true";
      };
    };
    environmentFile = lib.mkOption {
      type = lib.types.nullOr lib.types.path;
      default = null;
    };
    openFirewall = lib.mkOption {
      type = lib.types.bool;
      default = false;
    };
    homepage = {
      siteMonitor = import ../../homepage/site-monitor-option.nix {
        inherit lib;
        inherit (cfg) url;
      };
      name = lib.mkOption {
        type = lib.types.str;
        default = "Aurral";
      };
      description = lib.mkOption {
        type = lib.types.str;
        default = "Lidarr companion for music discovery";
      };
      icon = lib.mkOption {
        type = lib.types.str;
        default = "aurral.svg";
      };
      category = lib.mkOption {
        type = lib.types.str;
        default = "Arr";
      };
    };
  };

  config = lib.mkIf cfg.enable {
    services.${service} = {
      enable = true;
      package = pkgs.pkgs-master.aurral;
      plugins = with pkgs.pkgs-master.aurralPlugins; [
        lidarr
        metadata
        organizer
      ];
      inherit (cfg)
        port
        openFirewall
        directories
        environmentFile
        ;
      environment = cfg.environment // {
        LIBRARY_FOLDER = cfg.downloadDir;
        FILE_BROWSE_ROOTS =
          cfg.environment.FILE_BROWSE_ROOTS
            or (lib.concatStringsSep "," (lib.unique (cfg.directories ++ [ cfg.downloadDir ])));
      };
      dataDir = cfg.configDir;
    };

    # The NFS server provisions the writable folder. The upstream tmpfiles rule
    # would try to create it or change its metadata as squashed root.
    systemd.tmpfiles.settings."10-aurral" = lib.mkForce { };

    # Root cannot traverse the music tree when systemd sets up bind mounts.
    # The service uses the host mount with permissions enforced by the server.
    systemd.services.aurral = {
      confinement.enable = lib.mkForce false;
      environment.SQLITE_TMPDIR = "/tmp";
      unitConfig.RequiresMountsFor = lib.unique (cfg.directories ++ [ cfg.downloadDir ]);
      serviceConfig = {
        # Preserve the address family allowed by the previously imported module.
        RestrictAddressFamilies = [ "AF_NETLINK" ];
        BindPaths = lib.mkForce [ ];
        ProtectSystem = lib.mkForce "full";
        StateDirectoryMode = "0700";
      };
    };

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
          "= /api/health/live" = {
            proxyPass = "http://127.0.0.1:${toString cfg.port}";
            extraConfig = ''
              ${lib.optionalString (
                homelab.monitoring.healthCheckAllowFile != null
              ) "include ${homelab.monitoring.healthCheckAllowFile};"}
              deny all;
              proxy_cache off;
              proxy_intercept_errors off;
              add_header Cache-Control "no-store" always;
              add_header Strict-Transport-Security "max-age=63072000; includeSubDomains; preload" always;
              add_header X-XSS-Protection "1; mode=block" always;
            '';
          };
          "/" = {
            proxyPass = "http://127.0.0.1:${toString cfg.port}";
            proxyWebsockets = true;
          };
        };
        sslCertificate = "/var/lib/acme/${config.homelab.baseDomain}/fullchain.pem";
        sslCertificateKey = "/var/lib/acme/${config.homelab.baseDomain}/key.pem";
      };
    };
  };
}
