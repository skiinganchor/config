{ lib, ... }:
{
  fileSystems."/".fsType = lib.mkDefault "tmpfs";
  homelab.mainUser = {
    name = "rick";
    group = "rick";
    uid = 1000;
  };
  homelab.services.wireguard-netns.enable = lib.mkForce false;
}
