# Taiwan exit. Same sing-box module, its own credential and its own SNI, so
# revoking or rotating one exit says nothing about the other.
#
# The home router must forward UDP/443 here as well as TCP/443 — without that
# forward the endpoint is unreachable no matter what this file says.
{ config, ... }:
let
  inherit (config.flake.public.config) domain;
in
{
  configurations.nixos.dn-server.module =
    { ... }:
    {
      services.proxy-egress = {
        enable = true;
        hostname = "px2.${domain}";
        # Password generated once into /var/lib/sing-box/danny on first start;
        # switch to credentialSource = "sops" once the FIDO key is back.
        credentialSource = "generated";
        users.danny = "sing-box/danny";
      };
    };
}
