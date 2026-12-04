# NetBird 0.84.1 ahead of nixpkgs (pinned nixpkgs ships 0.82.0, nixpkgs
# master only 0.83.2). Every component (client, ui, management, signal,
# relay, …) is `netbird.override { componentName = …; }`, so overriding the
# base derivation bumps the whole set — clients and the self-hosted server on
# dn-server stay on the same version.
# Delete this file once nixpkgs carries >= 0.84.1.
{ ... }:
let
  version = "0.84.1";
  srcHash = "sha256-M1ATAwUM9JAXXzX8zjlfOs4r7cIto287rXYOgoWnxkM=";
  vendorHash = "sha256-PVwfCc3U3Px1IYafpkoC9GRdurwFlysmokO7IQWxbiE=";
  pnpmHash = "sha256-fcV0AeT1TZRtm/sTqZSYPE88Eh0tS/PHckN8Ef11RjM="; # frontend lockfile unchanged since 0.82.0

  overlay = final: prev: {
    netbird = prev.netbird.overrideAttrs (
      finalAttrs: old: {
        inherit version vendorHash;
        src = old.src.override {
          tag = "v${version}";
          hash = srcHash;
        };
        pnpmDeps = final.fetchPnpmDeps {
          pname = "netbird";
          inherit (finalAttrs) version src;
          sourceRoot = "${finalAttrs.src.name}/client/ui/frontend";
          pnpm = final.pnpm_11;
          fetcherVersion = 4;
          hash = pnpmHash;
        };
      }
    );
  };
in
{
  # Shared pkgs instance (modules/nix/instance.nix), like stalwart.nix.
  # dn-notebook gets NetBird from the Homebrew tap, not from this.
  nixpkgs.overlays = [ overlay ];
}
