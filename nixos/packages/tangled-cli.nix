{ lib, stdenvNoCC, fetchFromGitHub, makeWrapper, nodejs, git, openssh, libsecret }:

# tgl uses Node's standard library only; there is no npm dependency closure.
stdenvNoCC.mkDerivation {
  pname = "tangled-cli";
  version = "0.5.0";

  src = fetchFromGitHub {
    owner = "OviiiOne";
    repo = "tangled-cli";
    rev = "6f0b02d1ee8c5a57e0443b61ef4705d204d1b94c";
    hash = "sha256-JeLiRx0cbrAB3k/hgg1dEu1Xfy2GrFanPka3onqwWCA=";
  };

  nativeBuildInputs = [ makeWrapper ];
  dontBuild = true;
  doInstallCheck = true;

  installPhase = ''
    runHook preInstall
    mkdir -p "$out/lib/tangled-cli" "$out/bin"
    cp -r bin src package.json "$out/lib/tangled-cli/"
    install -Dm444 LICENSE "$out/share/licenses/tangled-cli/LICENSE"
    makeWrapper ${nodejs}/bin/node "$out/bin/tgl" \
      --add-flags "$out/lib/tangled-cli/bin/tgl.js" \
      --prefix PATH : ${lib.makeBinPath [ git openssh libsecret ]}
    runHook postInstall
  '';

  installCheckPhase = ''
    runHook preInstallCheck
    "$out/bin/tgl" --version
    "$out/bin/tgl" pr create --help
    runHook postInstallCheck
  '';

  meta = {
    description = "Tangled forge CLI with repository DID and pull request support";
    homepage = "https://tangled.org/oviiione.eu/tangled-cli";
    license = lib.licenses.mit;
    platforms = lib.platforms.linux;
    mainProgram = "tgl";
  };
}
