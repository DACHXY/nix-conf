{
  lib,
  ...
}:
# nixpkgs still packages Bulwark 1.14.2, and 1.22 switched the build to
# turbopack plus worker scripts, so re-packaging from source means forking the
# nixpkgs derivation. Upstream ships a standalone tarball instead: no build,
# easy to delete once nixpkgs carries 1.22.
let
  mkBulwark =
    final: version: srcHash:
    final.stdenv.mkDerivation {
      pname = "bulwark";
      inherit version;

      src = final.fetchurl {
        url = "https://github.com/bulwarkmail/webmail/releases/download/${version}/bulwark-standalone-${version}-linux-amd64.tar.gz";
        hash = srcHash;
      };

      sourceRoot = "bulwark-standalone";

      # No autoPatchelfHook: it rewrites sharp's libvips-cpp RUNPATH, and the
      # result segfaults on first image (sharp's prebuilt binaries already
      # carry the RUNPATH they need).
      nativeBuildInputs = [ final.makeWrapper ];

      dontConfigure = true;
      dontBuild = true;

      installPhase = ''
        runHook preInstall
        mkdir -p $out
        cp -R . $out/
        makeWrapper ${final.nodejs}/bin/node $out/bin/bulwark \
          --add-flags "$out/server.js" \
          --set NODE_ENV production
        # sharp picks its native build by libc, so the musl copies can never be
        # loaded here.
        rm -rf $out/node_modules/@img/*-linuxmusl-*
        runHook postInstall
      '';

      meta = {
        description = "Modern, self-hosted webmail client for Stalwart Mail Server (upstream standalone build)";
        homepage = "https://bulwarkmail.org";
        license = lib.licenses.agpl3Only;
        mainProgram = "bulwark";
        platforms = [ "x86_64-linux" ];
      };
    };
in
{
  # Same shared pkgs instance as the stalwart overlay (modules/nix/instance.nix).
  nixpkgs.overlays = [
    (
      final: _prev:
      {
        bulwark_1_22 = mkBulwark final "1.22.0" "sha256-64G6gi3Gol19iFOEMOMHFF3Lv9cr3he1oepLoUkXNxU=";
      }
    )
  ];
}
