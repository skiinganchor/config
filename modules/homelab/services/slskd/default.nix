{ config
, lib
, pkgs
, ...
}:
let
  service = "slskd";
  inherit (config) homelab;
  cfg = homelab.services.${service};
  ns = homelab.services.wireguard-netns.namespace;
in
{
  options.homelab.services.${service} = {
    enable = lib.mkEnableOption service;
    configDir = lib.mkOption {
      type = lib.types.str;
      default = "/var/lib/${service}";
    };
    downloadDir = lib.mkOption {
      type = lib.types.str;
      default = "/mnt/media/music/import";
    };
    incompleteDownloadDir = lib.mkOption {
      type = lib.types.str;
      default = "/mnt/media/music/import.tmp";
    };
    url = lib.mkOption {
      type = lib.types.str;
      default = "slskd.${homelab.baseDomain}";
    };
    healthCheckAllowFile = lib.mkOption {
      type = lib.types.nullOr lib.types.path;
      default = null;
      description = ''
        Nginx include containing an allow rule for the monitoring host's
        verified source IP. Without it, the health route denies all clients.
      '';
    };
    environmentFile = lib.mkOption {
      description = ''
        File with slskd credentials. Only Soulseek-network credentials are
        required — the web UI is fronted by oauth2-proxy + Keycloak and
        slskd's built-in auth is disabled.
      '';
      type = lib.types.path;
      example = lib.literalExpression ''
        pkgs.writeText "slskd-env" '''
          SLSKD_SLSK_USERNAME=generate
          SLSKD_SLSK_PASSWORD=generate
        '''
      '';
    };
    homepage.siteMonitor = import ../homepage/site-monitor-option.nix { inherit lib; inherit (cfg) url; };
    homepage.name = lib.mkOption {
      type = lib.types.str;
      default = "slskd";
    };
    homepage.description = lib.mkOption {
      type = lib.types.str;
      default = "Web-based Soulseek client";
    };
    homepage.icon = lib.mkOption {
      type = lib.types.str;
      default = "slskd.svg";
    };
    homepage.category = lib.mkOption {
      type = lib.types.str;
      default = "Downloads";
    };
  };
  config = lib.mkIf cfg.enable {
    services.${service} = {
      enable = true;
      user = homelab.mainUser.name;
      group = homelab.mainUser.group;
      environmentFile = cfg.environmentFile;
      domain = null;
      settings = {
        # Browser auth is handled by oauth2-proxy + Keycloak at the nginx
        # layer; slskd's built-in login is disabled to avoid a second prompt.
        # Loopback API access (application clients, monitoring) stays open because the
        # systemd-socket-proxyd / netns plumbing keeps the listener on 127.0.0.1.
        web.authentication.disabled = true;
        directories = {
          downloads = cfg.downloadDir;
          incomplete = cfg.incompleteDownloadDir;
        };
        shares = {
          directories = [ homelab.services.navidrome.musicDir ];
          filters = [
            "\.ini$"
            "Thumbs.db$"
            "\.DS_Store$"
            "(^|/)_fallback(/|$)"
            "(^|/)_flows(/|$)"
            "(^|/)_playlists(/|$)"
            "(^|/)_staging(/|$)"
            "(^|/)aurral-weekly-flow(/|$)"
            "(^|/)\\.aurral-"
            "\\.tmp$"
          ];
        };
      };
    };
    systemd.sockets = lib.mkIf homelab.services.wireguard-netns.enable {
      "slskd-web-proxy" = {
        enable = true;
        description = "Socket for Proxy to slskd WebUI";
        listenStreams = [ "127.0.0.1:${toString config.services.${service}.settings.web.port}" ];
        wantedBy = [ "sockets.target" ];
      };
    };
    systemd.services = {
      slskd = {
        # Create missing staging directories as slskd after the NFS mount is ready.
        unitConfig.RequiresMountsFor = [ cfg.downloadDir cfg.incompleteDownloadDir ];
        preStart = ''
          umask 0002
          ${lib.getExe' pkgs.coreutils "mkdir"} -p -- ${lib.escapeShellArgs [ cfg.downloadDir cfg.incompleteDownloadDir ]}
        '';

        # TODO: remove workaround for .NET mutex regression; remove once fixed upstream.
        # https://github.com/NixOS/nixpkgs/issues/588861
        serviceConfig.RuntimeDirectory = "slskd";
        serviceConfig.Environment = [ "XDG_RUNTIME_DIR=/run/slskd" ];

        # Fix for namespace error with NFS mount forcefully disable the conflicting upstream sandboxing potentially added.
        serviceConfig.PrivateMounts = lib.mkForce false;
        serviceConfig.ProtectHome = lib.mkForce false;
        serviceConfig.ProtectSystem = lib.mkForce "no";
        serviceConfig.ReadWritePaths = lib.mkForce [ ];

        serviceConfig.ReadOnlyPaths = lib.mkForce [ ];
        serviceConfig.NetworkNamespacePath = lib.attrsets.optionalAttrs homelab.services.wireguard-netns.enable [
          "/var/run/netns/${ns}"
        ];
      }
      // lib.attrsets.optionalAttrs homelab.services.wireguard-netns.enable {
        after = [ "${ns}.service" ];
        bindsTo = [ "netns@${ns}.service" ];
        environment = {
          DOTNET_USE_POLLING_FILE_WATCHER = "true";
        };
        requires = [
          "network-online.target"
          "${ns}.service"
        ];
      };
      "slskd-web-proxy" = lib.attrsets.optionalAttrs homelab.services.wireguard-netns.enable {
        enable = true;
        description = "Proxy to slskd WebUI in Network Namespace";
        # Health requests must fail while slskd is stopped, rather than
        # starting it again through socket activation.
        requires = [
          "slskd-web-proxy.socket"
          "${ns}.service"
        ];
        after = [
          "slskd.service"
          "slskd-web-proxy.socket"
          "${ns}.service"
        ];
        serviceConfig = {
          User = config.services.slskd.user;
          Group = config.services.slskd.group;
          ExecStart = "${pkgs.systemd}/lib/systemd/systemd-socket-proxyd --exit-idle-time=5min 127.0.0.1:${
            toString config.services.${service}.settings.web.port
          }";
          # Join the persistent WireGuard namespace directly so the proxy
          # can return backend failures throughout a slskd stop/restart.
          NetworkNamespacePath = "/var/run/netns/${ns}";
          PrivateNetwork = "yes";
        };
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
          "= /health" = {
            proxyPass = "http://127.0.0.1:${toString config.services.${service}.settings.web.port}";
            extraConfig = ''
              auth_request off;
              ${lib.optionalString (cfg.healthCheckAllowFile != null) "include ${cfg.healthCheckAllowFile};"}
              deny all;
              proxy_cache off;
              proxy_intercept_errors off;
              add_header Cache-Control "no-store" always;
              add_header Strict-Transport-Security "max-age=63072000; includeSubDomains; preload" always;
              add_header X-XSS-Protection "1; mode=block" always;
            '';
          };
          "/" = {
            extraConfig = ''
              auth_request /oauth2/auth;
              error_page 401 = /oauth2/sign_in;
              auth_request_set $auth_cookie $upstream_http_set_cookie;
              add_header Set-Cookie $auth_cookie;
              add_header Strict-Transport-Security "max-age=63072000; includeSubDomains; preload" always;
              add_header X-XSS-Protection "1; mode=block" always;

              proxy_pass http://127.0.0.1:${toString config.services.${service}.settings.web.port};
            '';
          };
          "/oauth2/" = {
            proxyPass = "http://127.0.0.1:4192";
            extraConfig = ''
              proxy_set_header X-Auth-Request-Redirect $request_uri;
              proxy_buffer_size 16k;
              proxy_buffers 4 32k;
              proxy_busy_buffers_size 32k;
            '';
          };
          "= /oauth2/auth" = {
            proxyPass = "http://127.0.0.1:4192";
            extraConfig = ''
              proxy_set_header Content-Length "";
              proxy_pass_request_body off;
            '';
          };
        };
        sslCertificate = "/var/lib/acme/${config.homelab.baseDomain}/fullchain.pem";
        sslCertificateKey = "/var/lib/acme/${config.homelab.baseDomain}/key.pem";
      };
    };
  };
}
