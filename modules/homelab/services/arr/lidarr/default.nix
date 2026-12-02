{ config, lib, pkgs, ... }:
let
  service = "lidarr";
  cfg = config.homelab.services.${service};
  homelab = config.homelab;
  lidarr-nightly = pkgs.stdenvNoCC.mkDerivation (finalAttrs: {
    pname = "lidarr";
    version = "3.1.6.5078";

    src = pkgs.fetchurl {
      # Pin the release archive: the latest-nightly endpoint changes its content.
      url = "https://github.com/Lidarr/Lidarr/releases/download/v${finalAttrs.version}/Lidarr.develop.${finalAttrs.version}.linux-core-x64.tar.gz";
      hash = "sha256-HYFPI3bKbFxP6R/M2uOksR+xA06zRyC+Sd9wi8+MK4E=";
    };

    sourceRoot = "Lidarr";
    nativeBuildInputs = [
      pkgs.autoPatchelfHook
      pkgs.makeWrapper
    ];
    dontStrip = true;
    buildInputs = with pkgs; [
      icu
      lttng-ust_2_12
      openssl
      sqlite
      stdenv.cc.cc.lib
      zlib
    ];

    installPhase = ''
      runHook preInstall
      mkdir -p $out/lib/lidarr $out/bin
      cp -a . $out/lib/lidarr
      makeWrapper $out/lib/lidarr/Lidarr $out/bin/Lidarr \
        --prefix LD_LIBRARY_PATH : ${pkgs.icu}/lib \
        --prefix LD_LIBRARY_PATH : ${pkgs.openssl.out}/lib
      runHook postInstall
    '';
  });
in
{
  options.homelab.services.${service} = {
    enable = lib.mkEnableOption service;
    configDir = lib.mkOption {
      type = lib.types.str;
      default = "/var/lib/${service}";
    };
    url = lib.mkOption {
      type = lib.types.str;
      default = "${service}.${homelab.baseDomain}";
    };
    homepage.siteMonitor = import ../../homepage/site-monitor-option.nix { inherit lib; inherit (cfg) url; };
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
    services.${service} = {
      enable = true;
      user = homelab.mainUser.name;
      group = homelab.mainUser.group;
      package = lidarr-nightly;
      settings.auth = {
        # Delegate authentication to the reverse proxy (oauth2-proxy + Keycloak).
        method = "External";
        # Allow inter-service localhost API calls to skip auth.
        required = "DisabledForLocalAddresses";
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
          "= /ping" = {
            proxyPass = config.services.nginx.virtualHosts."${cfg.url}".locations."/".proxyPass;
            extraConfig = ''
              auth_request off;
              ${lib.optionalString (homelab.services.slskd.healthCheckAllowFile != null) "include ${homelab.services.slskd.healthCheckAllowFile};"}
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
            # proxyPass attribute (not inline proxy_pass) so NixOS auto-includes
            # recommendedProxyConfig — otherwise the proxy_set_header below would
            # suppress the inherited Host/X-Forwarded-* headers.
            proxyPass = "http://127.0.0.1:8686";
            extraConfig = ''
              auth_request /oauth2/auth;
              error_page 401 = /oauth2/sign_in;
              auth_request_set $user  $upstream_http_x_auth_request_user;
              auth_request_set $email $upstream_http_x_auth_request_email;
              proxy_set_header X-User  $user;
              proxy_set_header X-Email $email;
              auth_request_set $auth_cookie $upstream_http_set_cookie;
              add_header Set-Cookie $auth_cookie;
              add_header Strict-Transport-Security "max-age=63072000; includeSubDomains; preload" always;
              add_header X-XSS-Protection "1; mode=block" always;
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
