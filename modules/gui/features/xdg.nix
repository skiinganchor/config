{ lib, pkgs, ... }:
let
  mimeTypes = {
    "brave-browser.desktop" = [
      "text/html"
      "application/xhtml+xml"
      "x-scheme-handler/http"
      "x-scheme-handler/https"
      "x-scheme-handler/about"
      "x-scheme-handler/unknown"
    ];
    "dev.noctalia.luciole.desktop" = [ "inode/directory" ];
    "codium.desktop" = [
      "text/csv" # .csv
      # Generic text
      "text/plain"

      # YAML, JSON, TOML, INI
      "text/yaml"
      "application/x-yaml"
      "application/json"
      "application/toml"
      "text/x-ini"

      # Shell & scripting
      "text/x-shellscript" # .sh, .bash
      "application/x-shellscript"
      "application/x-sh"
      "text/x-python"
      "text/x-perl"
      "text/x-ruby"
      "text/x-php"

      # Markup & config
      "application/xml"
      "text/xml"
      "text/markdown" # .md
      "text/x-readme"

      # Programming source files
      "text/x-c"
      "text/x-c++src"
      "text/x-java"
      "text/x-go"
      "text/x-rustsrc"
      "text/x-haskell"
      "text/x-scala"
      "text/x-ocaml"

      # Web development
      "text/css"
      "application/javascript"
      "application/x-javascript"
      "text/javascript"
      "text/x-typescript"

      # SQL
      "application/sql"

      # LaTeX
      "application/x-tex"
      "text/x-tex"

      # Docker and DevOps
      "text/x-dockerfile-config" # some systems
      "text/x-makefile"

      # Misc dev
      "application/x-nix" # .nix files
      "application/x-patch" # .diff, .patch
    ];
    "codium-url-handler.desktop" = [
      "x-scheme-handler/vscode"
      "x-scheme-handler/vscodium"
    ];
    "org.gnome.Evince.desktop" = [ "application/pdf" ];
    "org.gnome.eog.desktop" = map (type: "image/${type}") [
      "bmp"
      "gif"
      "jpeg"
      "jpg"
      "pjpeg"
      "png"
      "tiff"
      "webp"
      "x-bmp"
      "x-gray"
      "x-icb"
      "x-ico"
      "x-png"
      "x-portable-anymap"
      "x-portable-bitmap"
      "x-portable-graymap"
      "x-portable-pixmap"
      "x-xbitmap"
      "x-xpixmap"
      "x-pcx"
      "svg+xml"
      "svg+xml-compressed"
      "vnd.wap.wbmp"
      "x-icns"
    ];
    "vlc.desktop" =
      (map (type: "video/${type}") [
        "x-ogm+ogg"
        "3gp"
        "3gpp"
        "3gpp2"
        "dv"
        "divx"
        "fli"
        "flv"
        "mp2t"
        "mp4"
        "mp4v-es"
        "mpeg"
        "mpeg-system"
        "msvideo"
        "ogg"
        "quicktime"
        "vivo"
        "vnd.divx"
        "vnd.mpegurl"
        "vnd.rn-realvideo"
        "vnd.vivo"
        "webm"
        "x-anim"
        "x-avi"
        "x-flc"
        "x-fli"
        "x-flic"
        "x-flv"
        "x-m4v"
        "x-matroska"
        "x-mjpeg"
        "x-mpeg"
        "x-mpeg2"
        "x-ms-asf"
        "x-ms-asf-plugin"
        "x-ms-asx"
        "x-msvideo"
        "x-ms-wm"
        "x-ms-wmv"
        "x-ms-wmx"
        "x-ms-wvx"
        "x-nsv"
        "x-theora"
        "x-theora+ogg"
        "x-ogm"
        "avi"
        "x-mpeg-system"
      ])
      ++ (map (type: "audio/${type}") [
        "aac"
        "flac"
        "mp4"
        "mpeg"
        "ogg"
        "opus"
        "vnd.wave"
        "webm"
        "x-aac"
        "x-aiff"
        "x-ape"
        "x-flac"
        "x-m4a"
        "x-matroska"
        "x-mp3"
        "x-mpegurl"
        "x-ms-wma"
        "x-musepack"
        "x-opus+ogg"
        "x-pn-realaudio"
        "x-scpls"
        "x-speex"
        "x-vorbis+ogg"
        "x-wav"
      ])
      ++ [
        "application/ogg"
        "application/vnd.apple.mpegurl"
        "application/x-mpegurl"
      ];
    "onlyoffice-desktopeditors.desktop" = [
      # Word processing
      "application/vnd.openxmlformats-officedocument.wordprocessingml.document" # .docx
      "application/msword" # .doc
      "application/vnd.oasis.opendocument.text" # .odt
      "application/rtf" # .rtf

      # Spreadsheets
      "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet" # .xlsx
      "application/vnd.ms-excel" # .xls
      "application/vnd.oasis.opendocument.spreadsheet" # .ods

      # Presentations
      "application/vnd.openxmlformats-officedocument.presentationml.presentation" # .pptx
      "application/vnd.ms-powerpoint" # .ppt
      "application/vnd.oasis.opendocument.presentation" # .odp

      # Templates & misc
      "application/vnd.ms-word.document.macroEnabled.12" # .docm
      "application/vnd.ms-excel.sheet.macroEnabled.12" # .xlsm
      "application/vnd.ms-powerpoint.presentation.macroEnabled.12" # .pptm
    ];
  };
  associations = lib.concatMapAttrs (app: types: lib.genAttrs types (_: [ app ])) mimeTypes;
in
{
  environment.systemPackages = with pkgs; [
    eog
    evince
    pkgs-unstable.luciole
    onlyoffice-desktopeditors
    vlc
    vscodium
  ];

  # Luciole's Trash and remote folders go through GVfs.
  services.gvfs.enable = true;
  # Provides Luciole's file chooser backend; each session's portal config selects it.
  xdg.portal.extraPortals = [ pkgs.pkgs-unstable.luciole ];

  xdg.mime = {
    enable = true;
    addedAssociations = associations;
    defaultApplications = associations;
  };

  # ~/.config/mimeapps.list takes precedence over /etc/xdg/mimeapps.list (and is what
  # the flatpak OpenURI portal consults), and apps like VS Code rewrite it to claim
  # http/https. Owning it from home-manager keeps it in sync with the system defaults.
  home-manager.sharedModules = [
    {
      xdg.mimeApps = {
        enable = true;
        associations.added = associations;
        defaultApplications = associations;
      };
      xdg.configFile."mimeapps.list".force = true;
    }
  ];
}
