{ pkgs, ... }:
{
  programs.vscodium = {
    enable = true;
    package = pkgs.vscodium;
    argvSettings."password-store" = "gnome-libsecret";
    profiles.default.extensions = with pkgs.vscode-extensions; [
      jnoortheen.nix-ide
      mechatroner.rainbow-csv
      signageos.signageos-vscode-sops
      yzhang.markdown-all-in-one
    ];
  };
}
