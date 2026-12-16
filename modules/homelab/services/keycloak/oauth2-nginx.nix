{
  config,
  consumerHosts,
  pkgs,
}:
let
  inherit (pkgs) lib;
  cfg = config.homelab.services.keycloak;
  authOrigin = "https://${cfg.url}";
  oauth2Proxy = "http://${config.services.oauth2-proxy.httpAddress}";
  cookieName = config.services.oauth2-proxy.cookie.name;
  buffers = ''
    proxy_buffer_size 32k;
    proxy_buffers 8 16k;
    proxy_busy_buffers_size 64k;
    proxy_cache off;
    proxy_intercept_errors off;
  '';
  forwardedHeaders = host: ''
    proxy_set_header Host ${host};
    proxy_set_header X-Real-IP $remote_addr;
    proxy_set_header X-Forwarded-For $remote_addr;
    proxy_set_header X-Forwarded-Host ${host};
    proxy_set_header X-Forwarded-Proto https;
    proxy_set_header X-Forwarded-Port 443;
    proxy_set_header X-Forwarded-Server ${host};
    proxy_set_header X-Forwarded-Uri "";
    proxy_set_header X-Forwarded-Prefix "";
    proxy_set_header Forwarded "";
  '';
  proxyHeaders = ''
    ${forwardedHeaders cfg.url}
    proxy_pass_request_headers off;
    proxy_set_header Cookie $http_cookie;
    proxy_set_header Content-Length "";
    proxy_pass_request_body off;
    ${buffers}
  '';
  browserEndpoint = path: extraConfig: {
    proxyPass = "${oauth2Proxy}${path}";
    recommendedProxySettings = false;
    extraConfig = ''
      if ($request_method != GET) { return 405; }
      ${proxyHeaders}
      proxy_set_header X-Auth-Request-Redirect /;
      proxy_redirect off;
      ${extraConfig}
    '';
  };
  startConfig = ''
    if ($oauth2_invalid_destination) { return 400; }
  '';
  script = pkgs.writeText "oauth2-nginx.js" ''
    const destinations = ${builtins.toJSON consumerHosts};

    function validDestination(url) {
        if (url === "/") {
            return true;
        }
        const match = typeof url === "string" && /^https:\/\/([a-z0-9.-]+)\//.exec(url);
        return match && destinations.includes(match[1]) && !/[\\\x00-\x20\x7f]/.test(url);
    }

    function invalidDestination(request) {
        const destination = request.args.rd;
        return destination === undefined || validDestination(destination) ? "" : "1";
    }

    function returnDestination(request) {
        // Encode the whole URL so the original query stays inside the rd parameter.
        return encodeURIComponent("https://" + request.variables.server_name + request.variables.request_uri);
    }

    function checkCallbackRedirect(request) {
        const location = request.headersOut.Location;
        if (location && !validDestination(location)) {
            request.headersOut.Location = "/";
        }
    }

    function secondCookie(request) {
        const value = request.variables.oauth2_cookie_part;
        const first = request.variables.oauth2_cookie;
        const attributes = first ? first.indexOf(";") : -1;
        return value && attributes >= 0 ? ${builtins.toJSON cookieName} + "_1=" + value + first.slice(attributes) : "";
    }

    export default { invalidDestination, returnDestination, checkCallbackRedirect, secondCookie };
  '';
in
{
  inherit forwardedHeaders;

  httpConfig = ''
    proxy_headers_hash_bucket_size 128;
    js_import oauth2 from ${script};
    js_set $oauth2_invalid_destination oauth2.invalidDestination;
    js_set $oauth2_destination oauth2.returnDestination;
    js_set $oauth2_second_cookie oauth2.secondCookie;
  '';

  browserLocations = {
    "^~ /oauth2/".return = "404";
    "= /oauth2/start" = browserEndpoint "/oauth2/start" startConfig;
    "= /oauth2/sign_in" = browserEndpoint "/oauth2/sign_in" startConfig;
    "= /oauth2/callback" = browserEndpoint "/oauth2/callback" ''
      js_header_filter oauth2.checkCallbackRedirect;
    '';
    "= /oauth2/sign_out" = browserEndpoint "/oauth2/sign_out?rd=/" ''set $args "";'';
    "= /oauth2/sign_out_sso" =
      browserEndpoint "/oauth2/sign_out?rd=${authOrigin}/realms/sacred/protocol/openid-connect/logout" ''set $args "";'';
  };

  consumer = identity: {
    extraConfig = ''
      large_client_header_buffers 4 16k;
    '';
    locations = {
      "/" = {
        recommendedProxySettings = false;
        extraConfig = ''
          auth_request /oauth2/auth;
          error_page 401 = @oauth2_start;
          proxy_intercept_errors off;
          auth_request_set $oauth2_cookie $upstream_http_set_cookie;
          add_header Set-Cookie $oauth2_cookie always;
          auth_request_set $oauth2_cookie_part $upstream_cookie_${cookieName}_1;
          add_header Set-Cookie $oauth2_second_cookie always;
          add_header Strict-Transport-Security "max-age=63072000; includeSubDomains; preload" always;
          add_header X-XSS-Protection "1; mode=block" always;

          ${forwardedHeaders "$server_name"}
          ${lib.optionalString (identity != "none") ''
            auth_request_set $oauth2_user $upstream_http_x_auth_request_${
              builtins.replaceStrings [ "-" ] [ "_" ] identity
            };
            auth_request_set $oauth2_email $upstream_http_x_auth_request_email;
          ''}
          proxy_set_header X-User ${if identity == "none" then ''""'' else "$oauth2_user"};
          proxy_set_header X-Email ${if identity == "none" then ''""'' else "$oauth2_email"};
          proxy_set_header X-Remote-User "";
          proxy_set_header X-Forwarded-User "";
          proxy_set_header X-Forwarded-Email "";
          proxy_set_header X-Forwarded-Groups "";
          proxy_set_header X-Forwarded-Preferred-Username "";
          proxy_set_header X-Auth-Request-User "";
          proxy_set_header X-Auth-Request-Email "";
          proxy_set_header X-Auth-Request-Groups "";
          proxy_set_header X-Auth-Request-Preferred-Username "";
          proxy_set_header X-Auth-Request-Access-Token "";
          proxy_set_header X-Auth-Request-Redirect "";
        '';
      };
      "^~ /oauth2/".return = "404";
      "= /oauth2/auth" = {
        proxyPass = "${oauth2Proxy}/oauth2/auth";
        recommendedProxySettings = false;
        extraConfig = ''
          internal;
          ${proxyHeaders}
          proxy_set_header Authorization $http_authorization;
        '';
      };
      "= /oauth2/sign_out".return = "302 ${authOrigin}/oauth2/sign_out";
      "@oauth2_start".return = "302 ${authOrigin}/oauth2/start?rd=$oauth2_destination";
    };
  };
}
