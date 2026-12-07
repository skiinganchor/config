{ lib, path }:
{
  enable = lib.mkEnableOption "automatic monitoring for this service" // {
    default = true;
  };
  path = lib.mkOption {
    type = lib.types.str;
    default = path;
    description = "Path of the unauthenticated application health endpoint.";
  };
  conditions = lib.mkOption {
    type = lib.types.listOf lib.types.str;
    default = [ "[STATUS] == 200" ];
    description = "Gatus condition expressions used to determine service health.";
  };
  ignoreRedirect = lib.mkOption {
    type = lib.types.bool;
    default = true;
    description = "Do not follow redirects, so an authentication redirect cannot appear healthy.";
  };
}
