{
  perSystem = { pkgs, ... }: {
    devShells = {
      default = pkgs.mkShell {
        nativeBuildInputs = [ ];
      };

      python = pkgs.mkShell {
        nativeBuildInputs = with pkgs; [
          uv
          python313
        ];

        LD_LIBRARY_PATH =
          with pkgs;
          lib.makeLibraryPath [
            stdenv.cc.cc
            zlib
          ];
      };

      go = pkgs.mkShell {
        nativeBuildInputs = with pkgs; [
          libcap
          go
          gcc
          delve
        ];
        NIX_HARDENING_ENABLE = "";
      };
    };
  };
}
