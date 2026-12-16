{
  config,
  lib,
  my-secrets,
  sops-nix,
  ...
}:
let
  secretsPath = builtins.toString my-secrets;
  hermes = config.homelab.services.hermes-agent;
in
{
  imports = [
    sops-nix.nixosModules.sops
    (import ./boot.nix)
    (import ./disko-config.nix)
    (import ./users.nix)
    ../../../homelab/services/matrix/mas.nix
    ./homelab
  ];

  sops.defaultSopsFile = "${secretsPath}/secrets/emilia.yaml";
  sops.age.keyFile = "/etc/sops/age/keys.txt";
  sops.secrets."acme/environment-file" = {
    sopsFile = "${secretsPath}/secrets/shared.yaml";
  };
  sops.secrets."ssh/wookie" = {
    sopsFile = "${secretsPath}/secrets/ssh-authorized-keys.yaml";
    key = "wookie";
    owner = "wookie";
    mode = "0400";
  };

  # TODO: remove temporary workaround for https://github.com/NixOS/nixpkgs/issues/499166
  documentation.doc.enable = false;

  services = {
    openssh.authorizedKeysFiles = lib.mkAfter [ "/run/secrets/ssh/%u" ];
    qemuGuest.enable = true;
  };

  networking = {
    firewall.enable = false;
    nftables = {
      enable = true;
      ruleset = ''
        table inet filter {
          chain input {
            type filter hook input priority 0;
            policy drop;

            ct state established,related accept
            iifname "lo" accept

            ip protocol icmp accept
            ip6 nexthdr icmpv6 accept

            tcp dport 443 accept comment "443 Nginx"
            # LAN/WireGuard only — the router must never forward these;
            # restricting the source here keeps them private even if it does
            # 22 SSH, 5055 Seerr, 7878 Radarr, 8686 Lidarr, 8989 Sonarr,
            # 9100 Prometheus node exporter, 9558 Prometheus systemd exporter
            ip saddr { 192.168.0.0/16, 10.0.0.0/8 } tcp dport { 22, 5055, 7878, 8686, 8989, 9100, 9558 } accept comment "LAN services"
            ip6 saddr { fe80::/10, fc00::/7 } tcp dport { 22, 5055, 7878, 8686, 8989, 9100, 9558 } accept comment "same ports/services as IPv4, for link-local/ULA IPv6 LAN clients"
            ${lib.optionalString (hermes.enable && hermes.backend.mode != "none") ''
              ip saddr { 192.168.0.0/16, 10.0.0.0/8 } tcp dport ${toString hermes.backend.port} accept
              ip6 saddr { fe80::/10, fc00::/7 } tcp dport ${toString hermes.backend.port} accept
            ''}
            ${lib.optionalString config.homelab.services.matrix.calls.enable ''
              tcp dport 7881 accept comment "LiveKit TURN TCP"
              udp dport { 7881, 50000-60000 } accept comment "LiveKit TURN UDP and WebRTC media"
            ''}

            ${lib.optionalString config.homelab.firewallLogging ''
              # Log packets that are about to hit the chain's drop policy.
              limit rate 5/second burst 10 packets log prefix "nft-input-drop: "
            ''}
          }

          chain forward {
            type filter hook forward priority 0;
            policy drop;
          }

          chain output {
            type filter hook output priority 0;
            policy accept;
          }
        }
      '';
    };
    useDHCP = false;
    hostName = "emilia";
    interfaces.eth0.useDHCP = true;
  };

  security.acme = {
    acceptTerms = true;
    defaults.email = "gradient_stiffen452@simplelogin.com";
    certs.${config.homelab.baseDomain} = {
      reloadServices = [ "nginx.service" ];
      domain = "${config.homelab.baseDomain}";
      extraDomainNames = [ "*.${config.homelab.baseDomain}" ];
      dnsProvider = "cloudflare";
      dnsResolver = "1.1.1.1:53";
      dnsAuthoritativePropagationCheck = true;
      dnsRecursivePropagationCheck = true;
      group = config.services.nginx.group;
      environmentFile = config.sops.secrets."acme/environment-file".path;
      # Disable ARI checks to prevent potential lego crashes
      # See: https://github.com/nixos/nixpkgs/issues/448921
      extraLegoRenewFlags = [ "--ari-disable" ];
    };
  };
}
