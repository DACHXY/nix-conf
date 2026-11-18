# Overseas exit. Hysteria 2 on UDP/443 terminates here and leaves through the
# GCE public IP; the client never touches the Taiwan box.
{ config, ... }:
let
  inherit (config.flake.public.config) domain;
in
{
  configurations.nixos.dn-gcp.module =
    { ... }:
    {
      services.proxy-egress = {
        enable = true;
        hostname = "px1.${domain}";
        # Password lives in secret.yaml under sing-box.danny.
        credentialSource = "sops";
        users.danny = "sing-box/danny";
      };
    };
}
