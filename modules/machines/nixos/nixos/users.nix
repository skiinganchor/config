{
  self,
  config,
  lib,
  pkgs,
  sops-nix,
  ...
}:

let
  homelab = config.homelab;
  allUsers = [ homelab.mainUser ] ++ homelab.extraUsers;
  vimSettings = builtins.toJSON { "vim.useSystemClipboard" = true; };
  podmanRuntimeDir = u: "/run/user/${toString u.uid}";

  mkSystemUser =
    u:
    lib.nameValuePair u.name (
      {
        isNormalUser = true;
        shell = pkgs.zsh;
        extraGroups = [
          "dialout" # Enable for WebSerial writing firmware to microcontrollers like ESP32
          "render" # For video transcoding
          "video" # For video transcoding
          "podman"
        ]
        ++ lib.optionals u.hasSudo [ "wheel" ];
        packages = u.pkgs;
      }
      // lib.optionalAttrs (u.uid != null) { inherit (u) uid; }
      // lib.optionalAttrs (u.passwordSecretName != null) {
        hashedPasswordFile = config.sops.secrets.${u.passwordSecretName}.path;
      }
    );

  mkHomeManagerUser =
    u:
    lib.nameValuePair u.name {
      home = {
        username = u.name;
        homeDirectory = "/home/${u.name}";
      };

      services.goa-nextcloud.accounts = u.accounts;

      # User-scoped ~/.config/containers configuration.
      xdg.configFile = {
        "containers/registries.conf".text = ''
          [registries.search]
          registries = ['docker.io']
        '';
      }
      // lib.optionalAttrs (u.uid != null) {
        "containers/containers.conf".text = ''
          [engine]
          tmp_dir = "${podmanRuntimeDir u}/libpod/tmp"
        '';
        "containers/storage.conf".text = ''
          [storage]
          driver = "overlay"
          graphroot = "/home/${u.name}/.local/share/containers/storage"
          runroot = "${podmanRuntimeDir u}/containers"
        '';
      };

      # Keep clipboard yanks working for both local VSCodium and remote editors.
      programs.vscodium.profiles.default.userSettings."vim.useSystemClipboard" = true;

      programs.git = {
        settings.user = {
          name = if u.gitUserName != null then u.gitUserName else config.homelab.git.userName;
          email = if u.gitEmail != null then u.gitEmail else config.homelab.git.email;
        };
        includes = lib.optionals homelab.git.createWorkspaces (
          map (ws: {
            condition = "gitdir:~/${ws.folderName}/";
            path = "~/${ws.folderName}/.gitconfig";
          }) homelab.git.workspaces
        );
        # Global excludes so individual projects don't need to exclude oh-my-openagent files
        ignores = [
          ".omo/*"
          ".omo/rules/"
          ".omo/rules/**"
        ];
      };

      home.file = {
        ".vscode-server/data/Machine/settings.json".text = vimSettings;
        ".vscodium-server/data/Machine/settings.json".text = vimSettings;
      }
      // lib.optionalAttrs homelab.git.createWorkspaces (
        lib.listToAttrs (
          map (ws: {
            name = "${ws.folderName}/.gitconfig";
            value = {
              text = ''
                [user]
                  email = ${ws.email}
                  name = ${ws.userName}
                ${lib.optionalString (ws.sshKeyFile != null) ''
                  [core]
                    sshCommand = "ssh -i ${ws.sshKeyFile} -o IdentitiesOnly=yes"
                ''}
              '';
            };
          }) homelab.git.workspaces
        )
      );
    };
in
{
  # mainUser should always have sudo regardless of what local.nix sets.
  # mkDefault loses to any explicit assignment, but wins over the submodule
  # field default of false — so a user can still override it if they want.
  homelab.mainUser.hasSudo = lib.mkDefault true;

  sops.secrets = lib.listToAttrs (
    lib.concatMap (
      u:
      lib.optional (u.passwordSecretName != null) (
        lib.nameValuePair u.passwordSecretName { neededForUsers = true; }
      )
    ) allUsers
  );

  users.users = lib.listToAttrs (map mkSystemUser allUsers);

  home-manager.users = lib.listToAttrs (map mkHomeManagerUser allUsers);

  home-manager.sharedModules = [
    sops-nix.homeManagerModules.sops
    (import "${self}/src/home.nix")
    (import "${self}/modules/dots/ghostty/default.nix")
    (import "${self}/modules/dots/vscodium/default.nix")
    {
      imports = [ "${self}/modules/gui/features/ambidextrous-weekly-switch.nix" ];
      _module.args.umbrielPackage =
        if config.programs.umbriel.enable or false then config.programs.umbriel.package else null;
    }
    (import "${self}/modules/gui/gnome/dconf.nix")
    (import "${self}/modules/gui/gnome/gnome-terminal.nix")
    (import "${self}/modules/gui/goa-nextcloud")
    (import "${self}/modules/opencode")
    (import "${self}/modules/dots/zsh/default.nix")
    { programs.zsh.initContent = lib.mkAfter ''eval "$(devenv hook zsh)"''; }
  ];
}
