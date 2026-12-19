{
  perSystem = { pkgs, ... }: {
    packages.ipkvm-os-services = pkgs.callPackage ./ipkvm-os-services { };
  };
}
