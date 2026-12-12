{ lib, stdenvNoCC, fetchzip, binutils }:

# Jailer copies Firecracker into an empty chroot. A dynamically linked build
# cannot run there; upstream supports the matching static musl release pair.
stdenvNoCC.mkDerivation rec {
  pname = "firecracker-jailed";
  version = "1.18.0";

  src = fetchzip {
    url = "https://github.com/firecracker-microvm/firecracker/releases/download/v${version}/firecracker-v${version}-x86_64.tgz";
    hash = "sha256-Dh4YZNy1B0soyo/uiw/L/Ro739ZUb3rtACbK4nimaYE=";
  };

  dontBuild = true;
  dontStrip = true;
  nativeInstallCheckInputs = [ binutils ];
  doInstallCheck = true;

  installPhase = ''
    runHook preInstall
    install -Dm555 firecracker-v${version}-x86_64 "$out/bin/firecracker"
    install -Dm555 jailer-v${version}-x86_64 "$out/bin/jailer"
    for notice in LICENSE NOTICE THIRD-PARTY; do
      install -Dm444 "$notice" "$out/share/licenses/firecracker/$notice"
    done
    runHook postInstall
  '';

  installCheckPhase = ''
    runHook preInstallCheck
    for executable in firecracker jailer; do
      "$out/bin/$executable" --version
      if readelf -l "$out/bin/$executable" | grep -q INTERP; then
        echo "$executable must be statically linked for the jail" >&2
        exit 1
      fi
    done
    runHook postInstallCheck
  '';

  meta = {
    description = "Matching upstream static Firecracker and jailer binaries";
    homepage = "https://github.com/firecracker-microvm/firecracker";
    license = lib.licenses.asl20;
    platforms = [ "x86_64-linux" ];
    sourceProvenance = [ lib.sourceTypes.binaryNativeCode ];
    mainProgram = "firecracker";
  };
}
