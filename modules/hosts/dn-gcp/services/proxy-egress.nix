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
        # No sops key at hand yet, so the password is generated once at first
        # start into /var/lib/sing-box/danny (read it with sudo, back it up).
        credentialSource = "generated";
        users.danny = "sing-box/danny";
      };
    };
}
