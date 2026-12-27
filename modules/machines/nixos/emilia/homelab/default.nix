{
  config,
  lib,
  my-secrets,
  pkgs,
  sops-nix,
  ...
}:
let
  mainUserName = "share";
  mainUserGroup = "users";
  secretsPath = builtins.toString my-secrets;
  wg = config.homelab.networks.local.wireguard-ext;
  wgBase = lib.strings.removeSuffix ".1" wg.cidr.v4;
  aurralLandlock = pkgs.writeShellScript "aurral-landlock" ''
    landrunArgs=(
      --unrestricted-network
      --rox ${lib.escapeShellArg builtins.storeDir}
      --ro /mnt/media/music
      --ro /mnt/media/music/library
      --rw /mnt/media/music/aurral
      --rw /mnt/media/music/import
      --rw /var/lib/aurral
      --rw /tmp
      --rw /dev/null
      --ro /dev/urandom
      --ro /proc
      --ro /etc/hosts
      --ro /etc/resolv.conf
      --ro /etc/nsswitch.conf
      --ro /etc/passwd
      --ro /etc/group
      --ro /etc/ssl/certs/ca-certificates.crt
    )
    if [[ -e /etc/localtime ]]; then
      landrunArgs+=(--ro /etc/localtime)
    fi
    if [[ -n ''${CREDENTIALS_DIRECTORY:-} ]]; then
      landrunArgs+=(--ro "$CREDENTIALS_DIRECTORY")
    fi
    # landrun requires explicit environment passthrough. Pass names only so
    # values supplied by systemd never appear in command-line arguments.
    while IFS= read -r -d "" entry; do
      name="''${entry%%=*}"
      [[ "$name" =~ ^[A-Za-z_][A-Za-z0-9_]*$ ]] || continue
      landrunArgs+=(--env "$name")
    done < <(${lib.getExe' pkgs.coreutils "env"} -0)

    exec ${lib.getExe pkgs.landrun} "''${landrunArgs[@]}" -- "$@"
  '';
in
{
  imports = [
    sops-nix.nixosModules.sops
  ];

  # Reserve the NFS identity for the account created by services.aurral.
  users.users.aurral.uid = 1201;
  users.groups.aurral.gid = 1201;

  # The NFS server manages the curated library and its ACLs.
  systemd.tmpfiles.settings.navidromeDirs.${config.homelab.services.navidrome.musicDir} =
    lib.mkForce
      { };

  sops = {
    secrets = {
      "alertson-ip" = { };
      "aurral/env-file" = {
        restartUnits = [ "aurral.service" ];
      };
      "bazarr/oidc-allowed-subjects" = {
        owner = "root";
        mode = "0400";
        restartUnits = [ "bazarr.service" ];
      };
      "bazarr/oidc-client-secret" = {
        owner = "root";
        mode = "0400";
        restartUnits = [ "bazarr.service" ];
      };
      "db-password" = { };
      "fail2ban/ignoreip" = {
        owner = "root";
        mode = "0400";
        restartUnits = [ "fail2ban.service" ];
      };
      "homepage/env-file" = {
        restartUnits = [ "homepage-dashboard.service" ];
      };
      "keycloak/db-password" = { };
      "keycloak/oauth2-proxy-env-file" = { };
      "matrix/mas/encryption" = { };
      "matrix/mas/signing-key-ec-1" = { };
      "matrix/mas/signing-key-ec-2" = { };
      "matrix/mas/signing-key-ec-3" = { };
      "matrix/mas/signing-key-rsa" = { };
      "matrix/mas/synapse-shared-secret" = {
        owner = "matrix-synapse";
      };
      "matrix/oidc-client-secret" = { };
      "matrix/registration-secret" = {
        owner = "matrix-synapse";
      };
      "lidarr/env-file" = {
        owner = "root";
        mode = "0400";
        restartUnits = [ "lidarr.service" ];
      };
      "navidrome/env-file" = { };
      "nextcloud/admin-password" = { };
      "nextcloud/db-password" = {
        key = "db-password";
        owner = "nextcloud";
        group = "nextcloud";
        mode = "0440";
      };
      "nextcloud/secrets" = { };
      "ntfy/env-file" = { };
      "radarr/env-file" = {
        owner = "root";
        mode = "0400";
        restartUnits = [ "radarr.service" ];
      };
      "sonarr/env-file" = {
        owner = "root";
        mode = "0400";
        restartUnits = [ "sonarr.service" ];
      };
      "slskd/env-file" = { };
      "stirling-pdf/env-file" = {
        restartUnits = [ "stirling-pdf.service" ];
      };
      "wireguard-netns/config" = {
        sopsFile = "${secretsPath}/secrets/shared.yaml";
      };
    };
    templates = {
      "grafana-upstream.conf" = {
        owner = "root";
        group = config.services.nginx.group;
        mode = "0440";
        reloadUnits = [ "nginx.service" ];
        content = ''
          upstream grafana_backend {
            server ${config.sops.placeholder."alertson-ip"}:3000;
          }
        '';
      };
      "slskd-health-allow.conf" = {
        owner = "root";
        group = config.services.nginx.group;
        mode = "0440";
        reloadUnits = [ "nginx.service" ];
        content = ''
          allow ${config.sops.placeholder."alertson-ip"};
        '';
      };
    };
  };

  systemd.services = {
    aurral = lib.mkIf config.services.aurral.enable {
      # slskd creates the completed-download directory in its pre-start hook.
      after = lib.optionals config.services.slskd.enable [ "slskd.service" ];
      unitConfig.RequiresMountsFor = [
        "/mnt/media/music/library"
        "/mnt/media/music/import"
      ];
      serviceConfig = {
        # landrun execs the upstream command, keeping catatonit as PID 1.
        ExecStart = lib.mkForce "${aurralLandlock} ${lib.getExe pkgs.catatonit} -- ${lib.getExe config.services.aurral.package}";
        SupplementaryGroups = [ "users" ];
        PrivateTmp = true;
      };
    };
    # Otherwise setupSecrets installs the template during activation, before
    # services start. Keep the same ordering if systemd activation is enabled.
    nginx = {
      requires = lib.optionals config.sops.useSystemdActivation [ "sops-install-secrets.service" ];
      after = lib.optionals config.sops.useSystemdActivation [ "sops-install-secrets.service" ];
    };
    bazarr = {
      requires = lib.optionals config.sops.useSystemdActivation [ "sops-install-secrets.service" ];
      after = lib.optionals config.sops.useSystemdActivation [ "sops-install-secrets.service" ];
    };
    slskd.restartTriggers = [ config.sops.secrets."wireguard-netns/config".sopsFileHash ];
    wg_client.restartTriggers = [ config.sops.secrets."wireguard-netns/config".sopsFileHash ];
  };

  homelab = {
    baseDomain = "tapirus.cc";
    firewallLogging = false;
    mainUser = {
      name = mainUserName;
      group = mainUserGroup;
      pkgs = [ ];
    };
    networks.local.wireguard-ext = {
      id = 15;
      cidr = {
        v4 = "10.2.0.1";
        v6 = null;
      };
      dhcp = {
        v4 = false;
        v6 = false;
      };
    };
    nfs_client = {
      enable = true;
      mounts = {
        # rw makes it not readonly
        # hard and intr are often helpful for better behavior during network issues
        media = {
          remoteHost = "192.168.41.5";
          remotePath = "/media";
          localPath = "/mnt/media";
          fsType = "nfs";
          options = [
            "rw"
            "hard"
            "intr"
            "vers=4.1"
          ];
          owner = mainUserName;
          group = mainUserGroup;
        };
        nextcloud = {
          remoteHost = "192.168.41.5";
          remotePath = "/ndata";
          localPath = "/mnt/nextcloud";
          fsType = "nfs";
          options = [
            "rw"
            "hard"
            "intr"
            "vers=4.1"
          ];
          owner = "nextcloud";
          group = "nextcloud";
        };
      };
    };
    monitoring.healthCheckAllowFile = config.sops.templates."slskd-health-allow.conf".path;

    services = {
      enable = true;
      # Homepage runs on Emilia. Loopback reaches these backends directly;
      # slskd's socket proxy bridges the host and WireGuard namespaces.
      aurral.homepage.siteMonitor = "http://127.0.0.1:${toString config.services.aurral.port}/api/health/live";
      bazarr.homepage.siteMonitor = "http://127.0.0.1:${toString config.services.bazarr.settings.general.port}/api/system/ping";
      lidarr.homepage.siteMonitor = "${
        config.services.nginx.virtualHosts.${config.homelab.services.lidarr.url}.locations."/".proxyPass
      }/ping";
      navidrome.homepage.siteMonitor = "http://127.0.0.1:${toString config.services.navidrome.settings.Port}/ping";
      prowlarr.homepage.siteMonitor = "${
        config.services.nginx.virtualHosts.${config.homelab.services.prowlarr.url}.locations."/".proxyPass
      }/ping";
      radarr.homepage.siteMonitor = "${
        config.services.nginx.virtualHosts.${config.homelab.services.radarr.url}.locations."/".proxyPass
      }/ping";
      slskd.homepage.siteMonitor = "http://127.0.0.1:${toString config.services.slskd.settings.web.port}/health";
      sonarr.homepage.siteMonitor = "${
        config.services.nginx.virtualHosts.${config.homelab.services.sonarr.url}.locations."/".proxyPass
      }/ping";

      # These entries have no verified unauthenticated health URL reachable
      # from Homepage. A login page or redirect is not an application check.
      audiobookshelf.homepage.siteMonitor = null;
      deluge.homepage.siteMonitor = null;
      grafana.homepage.siteMonitor = null;
      homeassistant.homepage.siteMonitor = null;
      immich.homepage.siteMonitor = null;
      jellyfin.homepage.siteMonitor = null;
      keycloak.homepage.siteMonitor = null;
      kvm.homepage.siteMonitor = null;
      nextcloud.homepage.siteMonitor = null;
      paperless.homepage.siteMonitor = null;
      prometheus.homepage.siteMonitor = null;
      sabnzbd.homepage.siteMonitor = null;
      seerr.homepage.siteMonitor = null;
      stirling-pdf.homepage.siteMonitor = null;
      vaultwarden.homepage.siteMonitor = null;
      audiobookshelf.enable = false;
      aurral = {
        enable = true;
        environment = {
          TRUST_PROXY = "true";
          AUTH_PROXY_ENABLED = "false";
          OIDC_ENABLED = "true";
          OIDC_ISSUER = "https://${config.homelab.services.keycloak.url}/realms/sacred";
          OIDC_CLIENT_ID = "aurral";
          OIDC_REDIRECT_URI = "https://${config.homelab.services.aurral.url}/sso/callback";
        };
        environmentFile = config.sops.secrets."aurral/env-file".path;
      };
      bazarr = {
        enable = true;
        oidcAuthority = "https://${config.homelab.services.keycloak.url}/realms/sacred";
        oidcAllowedSubjectsFile = config.sops.secrets."bazarr/oidc-allowed-subjects".path;
        oidcClientSecretFile = config.sops.secrets."bazarr/oidc-client-secret".path;
      };
      deluge.enable = false;
      fail2ban.enable = true;
      hermes-agent = {
        enable = true;
        addToSystemPackages = true;
        profilesFile = "${secretsPath}/secrets/hermes-emilia.yaml";
        backend = {
          mode = "dashboard";
          host = "0.0.0.0";
          port = 9119;
        };
        garmin.enable = true;
      };
      homeassistant.enable = true;
      homepage = {
        enable = true;
        environmentFile = config.sops.secrets."homepage/env-file".path;
      };
      immich.enable = false;
      jellyfin.enable = false;
      keycloak = {
        enable = true;
        oauth2ProxyEnvFile = config.sops.secrets."keycloak/oauth2-proxy-env-file".path;
      };
      kvm.enable = true;
      lidarr = {
        enable = true;
        oidcAuthority = "https://${config.homelab.services.keycloak.url}/realms/sacred";
        environmentFile = config.sops.secrets."lidarr/env-file".path;
      };
      mariadb.enable = true;
      matrix = {
        enable = true;
        calls.enable = false;
        registrationSecretFile = config.sops.secrets."matrix/registration-secret".path;
        # ntfy (UnifiedPush gateway) is resolved via /etc/hosts before DNS is
        # consulted, so Synapse reaches it on loopback — but its default
        # ip_range_blacklist drops 127.0.0.0/8. Whitelist the loopback the
        # push actually targets; the LAN IP covers the path if /etc/hosts
        # ever stops shadowing it.
        ipRangeWhitelist = [
          "127.0.0.1"
          "192.168.31.21"
        ];
        mas = {
          enable = true;
          encryptionSecretFile = config.sops.secrets."matrix/mas/encryption".path;
          signingKeyFiles = map (name: config.sops.secrets."matrix/mas/${name}".path) [
            "signing-key-rsa"
            "signing-key-ec-1"
            "signing-key-ec-2"
            "signing-key-ec-3"
          ];
          sharedSecretFile = config.sops.secrets."matrix/mas/synapse-shared-secret".path;
          upstreamOAuth2 = {
            providerId = "01KT73JSNJTTJ5MDCAEJ7NX2A2";
            clientId = "matrix-auth";
            clientSecretFile = config.sops.secrets."matrix/oidc-client-secret".path;
          };
        };
      };
      navidrome = {
        enable = true;
        environmentFile = config.sops.secrets."navidrome/env-file".path;
      };
      netboot-xyz.enable = false;
      nextcloud = {
        enable = true;
        contextAgent.enable = true;
        dbUser = "ncadmin";
        dbPassFile = config.sops.secrets."db-password".path;
        ncDbPassFile = config.sops.secrets."nextcloud/db-password".path;
        secretsJsonFile = config.sops.secrets."nextcloud/secrets".path;
      };
      grafana.proxy = {
        enable = true;
        upstream = "http://grafana_backend";
        upstream-config-file = config.sops.templates."grafana-upstream.conf".path;
      };
      nginx.enable = true;
      ntfy = {
        enable = true;
        environmentFile = config.sops.secrets."ntfy/env-file".path;
      };
      paperless.enable = false;
      prowlarr.enable = true;
      radarr = {
        enable = true;
        oidcAuthority = "https://${config.homelab.services.keycloak.url}/realms/sacred";
        environmentFile = config.sops.secrets."radarr/env-file".path;
      };
      sabnzbd = {
        enable = true;
        host = "0.0.0.0";
      };
      seerr.enable = true;
      slskd = {
        enable = true;
        environmentFile = config.sops.secrets."slskd/env-file".path;
      };
      sonarr = {
        enable = true;
        oidcAuthority = "https://${config.homelab.services.keycloak.url}/realms/sacred";
        environmentFile = config.sops.secrets."sonarr/env-file".path;
      };
      stirling-pdf = {
        enable = true;
        environmentFile = config.sops.secrets."stirling-pdf/env-file".path;
      };
      vaultwarden.enable = false;
      wireguard-netns = {
        enable = true;
        configFile = config.sops.secrets."wireguard-netns/config".path;
        privateIP = "${wgBase}.2";
        dnsIP = wg.cidr.v4;
      };
    };
    timeZone = "Europe/Amsterdam";
  };

  services.fail2ban.jails.INCLUDES.settings = {
    before = "paths-nixos.conf";
    after = config.sops.secrets."fail2ban/ignoreip".path;
  };
}
