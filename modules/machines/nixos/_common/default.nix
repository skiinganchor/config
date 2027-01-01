{
  config,
  inputs,
  pkgs,
  self,
  ...
}:
let
  homelab = config.homelab;
in
{
  system = {
    stateVersion = self.stateVersion;
  };

  services.ntp = {
    enable = true;
  };

  # weekly service to free up with SSD firmware blocks no longer in use
  services.fstrim.enable = true;

  # exports metrics for metrics store
  services.prometheus.exporters = {
    systemd = {
      enable = true;
      openFirewall = false;
    };
    node = {
      enable = true;
      openFirewall = false;
    };
  };

  # Per-unit memory and IO accounting feed the systemd Prometheus exporter
  # and its Grafana dashboard (systemd_unit_memory_bytes, systemd_unit_io_*).
  systemd.settings.Manager = {
    DefaultMemoryAccounting = "yes";
    DefaultIOAccounting = "yes";
  };

  # BBR is a Google algorithm that optimizes outgoing TCP traffic by estimating bandwidth and latency instead of relying on packet loss.
  # May improve remote transfers (e.g., Nextcloud/Jellyfin); does not directly affect incoming TCP or UDP.
  boot.kernelModules = [ "tcp_bbr" ];
  boot.kernel.sysctl."net.ipv4.tcp_congestion_control" = "bbr";

  nix.gc.automatic = true;

  home-manager = {
    useGlobalPkgs = true;
    backupFileExtension = "bak";
    extraSpecialArgs = {
      inherit (self) stateVersion;
      inherit homelab;
    };
  };

  imports = [
    ./nix
    ../../../dots/nixvim
  ];

  # Preserve SSH agent socket across sudo so nixos-rebuild can fetch
  # git+ssh:// flake inputs (e.g. my-secrets) without needing a separate key.
  security.sudo.extraConfig = ''
    Defaults env_keep += "SSH_AUTH_SOCK"
  '';

  homelab.motd = {
    enable = true;
    monitoredServices = [
      "prometheus-node-exporter"
      "prometheus-systemd-exporter"
    ];
  };

  programs.zsh.enable = true;

  environment.systemPackages = with pkgs; [
    bleachbit # system cleaner
    ghostty.terminfo
    iperf3
    jq
    kitty.terminfo
    ncdu
    tmux
    wget
  ];
}
