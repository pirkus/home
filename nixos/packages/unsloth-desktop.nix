{
  lib,
  buildFHSEnv,
  cacert,
  dpkg,
  fetchurl,
  glib-networking,
  runCommand,
}:
let
  pname = "unsloth-desktop";
  version = "0.1.935-beta";
  src = fetchurl {
    url = "https://github.com/unslothai/unsloth/releases/download/v${version}/Unsloth-Desktop-Ubuntu.deb";
    hash = "sha256-X85Df9LdOuoqOqrlp64SW3Ot7YkYhDdkUqJXTpAyp24=";
  };

  desktop = runCommand "${pname}-${version}-unwrapped" { nativeBuildInputs = [ dpkg ]; } ''
    dpkg-deb -x ${src} extracted
    install -Dm755 extracted/usr/bin/unsloth-studio "$out/bin/unsloth-studio"
    mkdir -p "$out/lib" "$out/share"
    cp -r extracted/usr/lib/Unsloth "$out/lib/"
    cp -r extracted/usr/share/{applications,icons} "$out/share/"
  '';
in
buildFHSEnv {
  inherit pname version;
  includeClosures = true;

  targetPkgs = pkgs: with pkgs; [
    desktop
    webkitgtk_4_1
    gtk3
    libsoup_3
    glib-networking
    gsettings-desktop-schemas
    hicolor-icon-theme
    shared-mime-info
    libayatana-appindicator
    libnghttp2
    gst_all_1.gst-plugins-good
    gst_all_1.gst-plugins-bad
    gst_all_1.gst-libav
    nodejs_24
    cacert
    gcc
    pciutils
    vulkan-loader
  ];

  profile = ''
    export SSL_CERT_FILE="${cacert}/etc/ssl/certs/ca-bundle.crt"
    export GIO_EXTRA_MODULES="${glib-networking}/lib/gio/modules:$GIO_EXTRA_MODULES"
    export WEBKIT_DISABLE_DMABUF_RENDERER=1
    export CC=gcc
  '';

  runScript = "/usr/bin/unsloth-studio";

  extraInstallCommands = ''
    install -Dm644 ${desktop}/share/applications/Unsloth.desktop \
      "$out/share/applications/unsloth-desktop.desktop"
    substituteInPlace "$out/share/applications/unsloth-desktop.desktop" \
      --replace-fail "Exec=unsloth-studio" "Exec=unsloth-desktop"
    cp -r ${desktop}/share/icons "$out/share/"
  '';

  meta = {
    description = "Desktop application for running and training AI models locally";
    homepage = "https://unsloth.ai/";
    license = lib.licenses.agpl3Only;
    mainProgram = pname;
    platforms = [ "x86_64-linux" ];
    sourceProvenance = [ lib.sourceTypes.binaryNativeCode ];
  };
}
