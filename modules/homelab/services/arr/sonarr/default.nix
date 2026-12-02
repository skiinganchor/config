{ config, lib, ... }:
let
  service = "sonarr";
  cfg = config.homelab.services.${service};
  homelab = config.homelab;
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
    services.${service} = {
      enable = true;
      user = homelab.mainUser.name;
      group = homelab.mainUser.group;
      settings.auth = {
        # Delegate authentication to the reverse proxy (oauth2-proxy + Keycloak).
        method = "External";
        # Allow inter-service localhost API calls (e.g. from Prowlarr) to skip auth.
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
            # proxy_pass MUST be set via this attribute (not inline in
            # extraConfig) so NixOS auto-includes recommendedProxyConfig,
            # which sets Host/X-Forwarded-*. Otherwise the proxy_set_header
            # directives below would suppress the headers inherited from the
            # http context, and Sonarr would generate redirects against
            # 127.0.0.1:8989 instead of the public hostname.
            proxyPass = "http://127.0.0.1:8989";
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
