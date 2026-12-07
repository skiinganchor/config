{ config
, lib
, pkgs
, self
, ...
}:
let
  service = "gatus";
  cfg = config.homelab.services.${service};
  homelab = config.homelab;
  port = 8080;
  # Every enabled homelab service with a public name gets a monitor, no matter
  # which host runs it, so enabling a service also enables its check. Anything
  # below 500 counts as up: login redirects and 401s are healthy, only 5xx means
  # the backend is broken.
  endpointsOf =
    svcs:
    lib.mapAttrsToList
      (
        name: svc:
        {
          inherit name;
          url = "https://${svc.url}";
          conditions = [ "[STATUS] < 500" ];
        }
      )
      (
        lib.filterAttrs
          (
            name: svc:
            name != service && lib.isAttrs svc && (svc.enable or false) && (svc ? url) && svc.url != null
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
  # Written out line by line: the settings option runs the values through a YAML
  # generator, which quotes them and the quotes would end up inside the phone
  # number. `${...}` is left for gatus, which expands the environment at startup.
  endpointLines =
    e:
    [
      "- name: ${e.name}"
      "  url: ${e.url}"
      "  conditions:"
      "    - '[STATUS] < 500'"
    ];
  configFile = pkgs.writeText "gatus.yaml" (
    lib.concatStringsSep "\n"
      (
        [
          "web:"
          "  port: ${toString port}"
          "endpoints:"
        ]
        ++ lib.concatMap endpointLines endpoints
      )
    + "\n"
  );
in
{
  options.homelab.services.${service} = {
    enable = lib.mkEnableOption service;
    url = lib.mkOption {
      type = lib.types.str;
      default = "uptime.${homelab.baseDomain}";
    };
    homepage.siteMonitor = import ../homepage/site-monitor-option.nix { inherit lib; inherit (cfg) url; };
    homepage.name = lib.mkOption {
      type = lib.types.str;
      default = "Gatus";
    };
    homepage.description = lib.mkOption {
      type = lib.types.str;
      default = "Service monitoring tool";
    };
    homepage.icon = lib.mkOption {
      type = lib.types.str;
      default = "gatus.svg";
    };
    homepage.category = lib.mkOption {
      type = lib.types.str;
      default = "Services";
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
