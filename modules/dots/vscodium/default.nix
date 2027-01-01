{ pkgs, inputs, ... }:
{
  programs.vscodium = {
    enable = true;
    package = pkgs.vscodium;
    mutableExtensionsDir = false;

    profiles.default.extensions =
      (with pkgs.vscode-extensions; [
        eamodio.gitlens
        golang.go
        jnoortheen.nix-ide
        mechatroner.rainbow-csv
        signageos.signageos-vscode-sops
        yzhang.markdown-all-in-one
      ])
      ++ [
        inputs.nix-vscode-extensions.extensions.${pkgs.stdenv.hostPlatform.system}.open-vsx.datakurre.devenv
      ];
  };
}
