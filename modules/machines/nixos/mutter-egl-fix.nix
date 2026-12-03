{ lib, ... }:
{
  # TODO: Remove when Mutter reports an error for failed Wayland EGL binds
  # that return EGL_SUCCESS, and the fix is present in the pinned nixpkgs.
  nixpkgs.overlays = [
    (_final: prev: {
      mutter = prev.mutter.overrideAttrs (old: {
        patches = (old.patches or [ ]) ++ lib.optionals (lib.versions.majorMinor old.version == "51.1") [
          ./mutter-wayland-egl-error.patch
        ];
      });
    })
  ];
}
