{ config, ... }:
{
  configurations.nixos.dn-gcp.module = {
    imports =
      (with config.flake.modules; [
        nixos.server
        nixos.danny-minimal
        # jp.dnywe.com: the wildcard cert is DNS-01 (no inbound TCP/80), and it
        # needs `acme/cloudflare` in this host's secret.yaml.
        nixos.danny-acme
        nixos.proxy-egress
        generic.dnywe
      ])
      ++ [
        # Force-disables the desktop stack that the shared base profile pulls in.
        ./_minimal.nix
      ];
  };
}
