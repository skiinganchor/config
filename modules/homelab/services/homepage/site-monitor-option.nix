{ lib, url }:
lib.mkOption {
  type = lib.types.nullOr lib.types.str;
  default = "https://${url}";
  description = "URL checked by Homepage; null disables site monitoring.";
}
