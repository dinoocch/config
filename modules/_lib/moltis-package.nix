{
  lib,
  stdenv,
  fetchurl,
  autoPatchelfHook,
  makeWrapper,
  versionCheckHook,
  zlib,
}:
stdenv.mkDerivation rec {
  pname = "moltis";
  version = "20261023.01";

  # The upstream flake doesn't build the generated frontend assets. Use a
  # hash-pinned release that ships both the binary and its web/WASM assets.
  src = fetchurl {
    url = "https://github.com/moltis-org/moltis/releases/download/${version}/moltis-${version}-x86_64-unknown-linux-gnu.tar.gz";
    hash = "sha256-kDjdhkbZ3bItq+U7nRsWQ5vT9MVNgXuKyuYwnJEQ3CQ=";
  };

  sourceRoot = ".";
  nativeBuildInputs = [
    autoPatchelfHook
    makeWrapper
  ];
  buildInputs = [
    stdenv.cc.cc.lib
    zlib
  ];
  dontBuild = true;

  installPhase = ''
    runHook preInstall
    install -Dm755 moltis "$out/bin/moltis"
    cp -r share "$out/share"
    wrapProgram "$out/bin/moltis" \
      --set MOLTIS_SHARE_DIR "$out/share/moltis"
    runHook postInstall
  '';

  doInstallCheck = true;
  nativeInstallCheckInputs = [ versionCheckHook ];

  meta = {
    description = "Persistent personal agent server with an authenticated web UI";
    homepage = "https://moltis.org";
    license = lib.licenses.mit;
    sourceProvenance = [ lib.sourceTypes.binaryNativeCode ];
    platforms = [ "x86_64-linux" ];
    mainProgram = "moltis";
  };
}
