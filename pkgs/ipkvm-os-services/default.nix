{
  lib,
  rustPlatform,
  fetchFromGitHub,
  pkg-config,
  ffmpeg-full,
  libdrm,
  libva,
  libglvnd,
  openssl,
  meson,
  ninja,
  libcap,
  libseccomp,
  stdenv,
  openh264,
  nv-codec-headers-12,
  addDriverRunpath,
}:
let
  libdrmtap = stdenv.mkDerivation {
    pname = "libdrmtap-ipkvm";
    version = "0.5.4";
    src = fetchFromGitHub {
      owner = "fxd0h";
      repo = "libdrmtap";
      rev = "5da68a3a368db569716d0d0f11cefacbb11b2290";
      hash = "sha256-d7I0DIoUl1XefJgcwwBDI3aSFt0tfdU4SvVBEAHYCYM=";
    };
    patches = [
      ./0001-gate-the-per-grab-plane-log.patch
      ./0002-read-atomic-cursor-coordinates.patch
    ];
    nativeBuildInputs = [
      meson
      ninja
      pkg-config
    ];
    buildInputs = [
      libdrm
      libva
      libglvnd
      libcap
      libseccomp
    ];
    mesonFlags = [
      "-Degl=enabled"
      "-Dhelper=enabled"
    ];
    postInstall = ''
      test -x "$out/libexec/drmtap-helper"
    '';
    postFixup = ''
      patchelf --add-rpath ${lib.makeLibraryPath [ libglvnd ]} "$out/lib/libdrmtap.so.0"
    '';
  };
in
rustPlatform.buildRustPackage rec {
  pname = "ipkvm-os-services";
  version = "0.4.7";
  src = fetchFromGitHub {
    owner = "jetkvm";
    repo = "os-services";
    rev = "v${version}";
    hash = "sha256-NHd7CaDWUNofWmr5BE7f7xebGQtbXU4DtxD1I1891WE=";
  };
  cargoHash = "sha256-rwJJFlhVX9cyGIWZpBsmSluIGZNyz1UBtDjcMYpWTiE=";
  passthru = { inherit libdrmtap; };
  patches = [
    ./nix-libraries.patch
    ./nixos-managed.patch
  ];
  postPatch = ''
    substituteInPlace Cargo.toml --replace-fail 'openssl-sys = { version = "0.9", features = ["vendored"] }' 'openssl-sys = "0.9"'
    substituteInPlace src/video/kms/native/kms_capture.cpp \
      --replace-fail 'config.helper_path = helper;' 'config.helper_path = helper; else config.helper_path = "/run/wrappers/bin/drmtap-helper";'
    cmp src/video/kms/native/drmtap.h ${libdrmtap.src}/include/drmtap.h
  '';
  nativeBuildInputs = [
    pkg-config
    rustPlatform.bindgenHook
    addDriverRunpath
  ];
  buildInputs = [
    ffmpeg-full
    libdrm
    libva
    libglvnd
    nv-codec-headers-12
    openssl
  ];
  preCheck = ''
    export HOME="$TMPDIR"
    export SHELL="${stdenv.shell}"
  '';
  LIBDRM_INCLUDE_DIR = "${libdrm.dev}/include/libdrm";
  postFixup = ''
    patchelf --add-rpath ${
      lib.makeLibraryPath [
        libdrmtap
        openh264
      ]
    } "$out/bin/ipkvm-os-services"
    addDriverRunpath "$out/bin/ipkvm-os-services"
  '';
  meta = {
    description = "Video, clipboard, terminal and file transfer over USB for IP-KVM devices";
    homepage = "https://github.com/jetkvm/os-services";
    license = lib.licenses.mit;
    mainProgram = "ipkvm-os-services";
    platforms = [ "x86_64-linux" ];
  };
}
