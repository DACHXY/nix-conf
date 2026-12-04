{
  lib,
  ...
}:
# Stalwart 1.2 is not in the pinned nixpkgs yet (it still ships 0.16.26), and
# bumping the flake for it would rebuild the whole system. These are the
# upstream release binaries instead: no build, no cargoHash, easy to delete
# once nixpkgs carries `stalwart_1_2`.
let
  # Only the two mail hosts (x86_64-linux) use these.
  target = "x86_64-unknown-linux-gnu";

  mkStalwart =
    final: version: srcHash:
    final.stdenv.mkDerivation {
      pname = "stalwart";
      inherit version;

      src = final.fetchurl {
        url = "https://github.com/stalwartlabs/stalwart/releases/download/v${version}/stalwart-${target}.tar.gz";
        hash = srcHash;
      };

      nativeBuildInputs = [ final.autoPatchelfHook ];
      buildInputs = [ final.stdenv.cc.cc.lib ];

      dontConfigure = true;
      dontBuild = true;
      sourceRoot = ".";

      installPhase = ''
        runHook preInstall
        install -Dm755 stalwart $out/bin/stalwart
        runHook postInstall
      '';

      meta = {
        description = "Secure, modern, all-in-one mail and collaboration server (upstream release binary)";
        homepage = "https://github.com/stalwartlabs/stalwart";
        license = lib.licenses.agpl3Only;
        mainProgram = "stalwart";
        platforms = [ "x86_64-linux" ];
      };
    };

  # WebAdmin bundle; the server only loads a bundle matching its own major (2.x for 1.x).
  mkWebui =
    final: version: hash:
    final.runCommand "stalwart-webui-${version}"
      {
        src = final.fetchurl {
          url = "https://github.com/stalwartlabs/webui/releases/download/v${version}/webui.zip";
          inherit hash;
        };
      }
      ''
        mkdir -p $out
        cp $src $out/webui.zip
      '';
in
{
  # Every host in this repo shares one pkgs instance (see
  # modules/nix/instance.nix), so the overlay goes there, not on a host.
  nixpkgs.overlays = [
    (
      final: _prev:
      let
        # Fixed release, hash-pinned: the server only loads the bundle whose
        # major matches its own (2.x for Stalwart 1.x).
        webui_2 = mkWebui final "2.1.2" "sha256-Z3R6w3eIzemS2wuo7hszzj5W2VZSSrEk03Y41SVmvnA=";
      in
      {
      stalwart_1_2 = mkStalwart final "1.2.2" "sha256-LBr8eq+AnslA5/bt+hfSGTrWiT79kaduPV2SOzZlg9I=";

      stalwart-webui = webui_2;

      # stalwart-cli comes from nixpkgs (2.0.0): it speaks the 1.2.x server's
      # JMAP schema and its `apply` authenticates with the STALWART_USER /
      # STALWART_PASSWORD that stalwart-bootstrap.service already exports.
      }
    )
  ];
}
