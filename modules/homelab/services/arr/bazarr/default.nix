{
  config,
  lib,
  pkgs,
  ...
}:
let
  service = "bazarr";
  cfg = config.homelab.services.${service};
  homelab = config.homelab;
  baseUrl = config.services.bazarr.settings.general.base_url or "/";
  callback = "https://${cfg.url}${lib.removeSuffix "/" baseUrl}/auth/oidc/callback";
  validateOidcSubjects = pkgs.writeText "bazarr-validate-oidc-subjects.py" ''
    import json
    import re
    import sys
    from pathlib import Path

    def fail(reason):
        raise SystemExit(f"Bazarr OIDC allowlist: {reason}")

    try:
        subjects = [line.strip() for line in Path(sys.argv[1]).read_text(encoding="utf-8").splitlines() if line.strip()]
    except (OSError, UnicodeError):
        fail("cannot read allowlist")

    if not subjects:
        fail("allowlist is empty")

    uuid = re.compile(r"[0-9a-fA-F]{8}(?:-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}")
    if any(not isinstance(subject, str) or not uuid.fullmatch(subject) for subject in subjects):
        fail("every entry must be a UUID")

    if len({subject.lower() for subject in subjects}) != len(subjects):
        fail("duplicate UUIDs are forbidden")

    print("@json " + json.dumps(subjects))
  '';
in
{
  options.homelab.services.${service} = {
    enable = lib.mkEnableOption service;
    oidcAuthority = lib.mkOption {
      type = lib.types.str;
      default = "";
    };
    oidcClientId = lib.mkOption {
      type = lib.types.str;
      default = "bazarr";
    };
    oidcClientSecretFile = lib.mkOption {
      type = lib.types.nullOr lib.types.externalPath;
      default = null;
      example = lib.literalExpression ''config.sops.secrets."bazarr/oidc-client-secret".path'';
      description = "Path to the runtime file containing the Bazarr OIDC client secret.";
    };
    oidcAllowedSubjectsFile = lib.mkOption {
      type = lib.types.nullOr lib.types.externalPath;
      default = null;
      example = lib.literalExpression ''config.sops.secrets."bazarr/oidc-allowed-subjects".path'';
      description = ''
        Path to a runtime file containing one unique Keycloak subject UUID per
        line. Blank lines and surrounding whitespace are ignored.
      '';
    };
    healthCheck = import ../../../monitoring/health-check-option.nix {
      inherit lib;
      path = "/api/system/ping";
    };
    configDir = lib.mkOption {
      type = lib.types.str;
      default = "/var/lib/${service}";
    };
    url = lib.mkOption {
      type = lib.types.str;
      default = "${service}.${homelab.baseDomain}";
    };
    homepage.siteMonitor = import ../../homepage/site-monitor-option.nix {
      inherit lib;
      inherit (cfg) url;
    };
    homepage.name = lib.mkOption {
      type = lib.types.str;
      default = "Bazarr";
    };
    homepage.description = lib.mkOption {
      type = lib.types.str;
      default = "Subtitle manager";
    };
    homepage.icon = lib.mkOption {
      type = lib.types.str;
      default = "bazarr.svg";
    };
    homepage.category = lib.mkOption {
      type = lib.types.str;
      default = "Arr";
    };
  };
  config = lib.mkIf cfg.enable {
    assertions = [
      {
        assertion = lib.versionAtLeast config.services.bazarr.package.version "1.6.3";
        message = "Bazarr native OIDC requires version 1.6.3 or newer.";
      }
      {
        assertion =
          builtins.match "https://[a-zA-Z0-9]+(-[a-zA-Z0-9]+)*(\\.[a-zA-Z0-9]+(-[a-zA-Z0-9]+)*)*(:[0-9]+)?(/[^?#[:space:]]*)?" cfg.oidcAuthority
          != null;
        message = "Bazarr OIDC requires a valid HTTPS issuer without a query or fragment.";
      }
      {
        assertion = builtins.match ".*[^[:space:]].*" cfg.oidcClientId != null;
        message = "Bazarr OIDC requires a nonempty client ID.";
      }
      {
        assertion =
          cfg.oidcClientSecretFile != null
          && !(lib.hasPrefix "/nix/store/" (toString cfg.oidcClientSecretFile));
        message = "Bazarr OIDC requires a client secret file outside the Nix store.";
      }
      {
        assertion =
          cfg.oidcAllowedSubjectsFile != null && lib.types.externalPath.check cfg.oidcAllowedSubjectsFile;
        message = "Bazarr OIDC requires an allowed-subjects file outside the Nix store.";
      }
      {
        assertion =
          builtins.match "[a-zA-Z0-9-]+(\\.[a-zA-Z0-9-]+)+" cfg.url != null
          && (baseUrl == "/" || builtins.match "/[a-zA-Z0-9/_-]*[a-zA-Z0-9_-]" baseUrl != null);
        message = "Bazarr OIDC requires a hostname and a valid base URL for its HTTPS callback.";
      }
    ];

    services.${service} = {
      enable = true;
      # TODO: Return to stable after verifying the deployed version is not newer.
      #package = pkgs.pkgs-master.bazarr;
      # TODO: Remove once Bazarr releases the fix for #3828.
      package = pkgs.pkgs-master.bazarr.overrideAttrs (oldAttrs: {
        patches = (oldAttrs.patches or [ ]) ++ [
          (pkgs.fetchpatch {
            url = "https://github.com/morpheus65535/bazarr/commit/e02344949d9a31fa9127013fc92792b1212447f0.patch";
            hash = "sha256-Cv7DySNyi2P/hL59PpsGE2W6otFIAs2KcJWmFfmt7PA=";
          })
        ];
      });
      user = homelab.mainUser.name;
      group = homelab.mainUser.group;
      openFirewall = false;
      settings = {
        general.allowed_hosts = [
          cfg.url
          "localhost"
          "127.0.0.1"
        ];
        general.ip = "127.0.0.1";
        general.base_url = lib.mkDefault "/";
        auth = {
          type = "oidc";
          oidc_issuer = cfg.oidcAuthority;
          oidc_client_id = cfg.oidcClientId;
          oidc_redirect_uri = callback;
          oidc_client_secret_file = "/run/credentials/bazarr.service/oidc-client-secret";
        };
      };
    };

    systemd.services.bazarr = {
      script = lib.mkBefore ''
        if ! DYNACONF_AUTH__OIDC_ALLOWED_SUBJECTS="$(${lib.getExe pkgs.python3} -I ${validateOidcSubjects} "$CREDENTIALS_DIRECTORY/oidc-allowed-subjects")"; then
          exit 1
        fi
        export DYNACONF_AUTH__OIDC_ALLOWED_SUBJECTS
      '';
      serviceConfig.LoadCredential =
        lib.optionals (cfg.oidcClientSecretFile != null) [
          "oidc-client-secret:${toString cfg.oidcClientSecretFile}"
        ]
        ++ lib.optionals (cfg.oidcAllowedSubjectsFile != null) [
          "oidc-allowed-subjects:${toString cfg.oidcAllowedSubjectsFile}"
        ];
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
          "= /api/system/ping" = {
            proxyPass = "http://127.0.0.1:${toString config.services.${service}.settings.general.port}";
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
            proxyPass = "http://127.0.0.1:${toString config.services.${service}.settings.general.port}";
            recommendedProxySettings = false;
            extraConfig = ''
              proxy_set_header Host ${cfg.url};
              proxy_set_header X-Real-IP $remote_addr;
              proxy_set_header X-Forwarded-For $remote_addr;
              proxy_set_header X-Forwarded-Host ${cfg.url};
              proxy_set_header X-Forwarded-Proto https;
              proxy_set_header X-Forwarded-Port 443;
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
