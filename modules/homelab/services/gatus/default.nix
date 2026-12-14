{ config
, lib
, pkgs
, self
, ...
}:
let
  service = "gatus";
  cfg = config.homelab.services.${service};
  inherit (config) homelab;
  port = 8080;
  # Services with dedicated metadata receive strict application health checks.
  # Other services retain the legacy HTTP availability behavior for compatibility.
  endpointsOf =
    svcs:
    lib.mapAttrsToList
      (
        name: svc:
        let
          healthCheck = svc.healthCheck or null;
          dedicated = healthCheck != null;
          path = if dedicated then healthCheck.path else "";
          url = "https://${lib.removeSuffix "/" svc.url}${
            if path == "" then "" else "/${lib.removePrefix "/" path}"
          }";
        in
        {
          inherit name;
          inherit url;
          conditions = if dedicated then healthCheck.conditions else [ "[STATUS] < 500" ];
          client."ignore-redirect" = if dedicated then healthCheck.ignoreRedirect else false;
        }
      )
      (
        lib.filterAttrs
          (
            name: svc:
            name != service
            && lib.isAttrs svc
            && (svc.enable or false)
            && (svc ? url)
            && svc.url != null
            && (!(svc ? healthCheck) || svc.healthCheck.enable)
          )
          svcs
      );
  # The own host is read from the local config, going through `self` would recurse
  # back here. It comes first, so a service enabled on two hosts yields one check.
  endpointsByName =
    lib.foldl'
      (acc: svcs: acc // lib.listToAttrs (map (e: lib.nameValuePair e.name e) (endpointsOf svcs)))
      { }
      (
        [ config.homelab.services ]
        ++ map (host: host.config.homelab.services or { }) (
          lib.attrValues (lib.removeAttrs self.nixosConfigurations [ config.networking.hostName ])
        )
      );
  endpoints = lib.attrValues endpointsByName;
  configFile = (pkgs.formats.yaml { }).generate "gatus.yaml" {
    web = {
      inherit port;
      read-buffer-size = 32768;
    };
    inherit endpoints;
  };
in
{
  options.homelab.services.${service} = {
    enable = lib.mkEnableOption service;
    url = lib.mkOption {
      type = lib.types.str;
      default = "uptime.${homelab.baseDomain}";
    };
    homepage = {
      siteMonitor = import ../homepage/site-monitor-option.nix { inherit lib; inherit (cfg) url; };
      name = lib.mkOption {
        type = lib.types.str;
        default = "Gatus";
      };
      description = lib.mkOption {
        type = lib.types.str;
        default = "Service monitoring tool";
      };
      icon = lib.mkOption {
        type = lib.types.str;
        default = "gatus.svg";
      };
      category = lib.mkOption {
        type = lib.types.str;
        default = "Services";
      };
    };
  };

  config = lib.mkIf cfg.enable {
    services.gatus = {
      enable = true;
      inherit configFile;
    };

    services.nginx.virtualHosts."${cfg.url}" = {
      forceSSL = true;
      enableACME = false;
      sslCertificate = "/var/lib/acme/${homelab.baseDomain}/fullchain.pem";
      sslCertificateKey = "/var/lib/acme/${homelab.baseDomain}/key.pem";
      extraConfig = ''
        add_header Strict-Transport-Security "max-age=63072000; includeSubDomains; preload" always;
      '';
      locations."/".proxyPass = "http://127.0.0.1:${toString port}";
    };
  };
}
