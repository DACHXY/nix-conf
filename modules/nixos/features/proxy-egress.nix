# Hysteria 2 exit node: one sing-box server per host, each an independent exit.
# Nothing here routes traffic to the other host — that job belongs to wg0 and is
# deliberately kept out of the proxy config (`route.final` is always direct).
#
# Schema checked against sing-box 1.14.4 (nixpkgs pin) with `sing-box check`:
#   * 1.12 renamed DNS servers to typed objects (`type`/`server`), the legacy
#     `address` form is deprecated.
#   * 1.14 removed the implicit domain resolver: `route.default_domain_resolver`
#     is mandatory, and `dns.independent_cache` is gone.
{ ... }:
{
  flake.modules.nixos.proxy-egress =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      cfg = config.services.proxy-egress;
      inherit (lib)
        attrNames
        baseNameOf
        concatMapStringsSep
        mkEnableOption
        mkIf
        mkOption
        nameValuePair
        optionalAttrs
        types
        mapAttrs'
        mapAttrsToList
        optional
        ;
      inherit (config.sops) secrets;

      # Where a user's password is read from at start-up, never baked into the
      # store: sops → /run/secrets/, generated → /var/lib/sing-box/ (created on
      # first start, for when the sops key is not at hand).
      passwordPath =
        key:
        if cfg.credentialSource == "generated" then
          "/var/lib/sing-box/${baseNameOf key}"
        else
          secrets.${key}.path;

      doh = {
        cloudflare = {
          tag = "doh-cloudflare";
          server = "1.1.1.1";
        };
        quad9 = {
          tag = "doh-quad9";
          server = "9.9.9.9";
        };
      };
      primary = doh.${cfg.dnsPrimary};
      # The second resolver is only a fallback for a rule that wants it; `final`
      # never falls through to it, so one host cannot silently mix resolvers.
      fallback = doh.${if cfg.dnsPrimary == "cloudflare" then "quad9" else "cloudflare"};

      # What an unauthenticated QUIC probe gets. A static page, not a reverse
      # proxy: it must not depend on any other service being up.
      masqueradePage = pkgs.writeTextDir "index.html" ''
        <!doctype html>
        <html><head><title>Welcome to nginx!</title></head>
        <body><h1>Welcome to nginx!</h1>
        <p>If you see this page, the web server is successfully installed and working.</p>
        </body></html>
      '';
    in
    {
      options.services.proxy-egress = {
        enable = mkEnableOption "sing-box Hysteria 2 exit node";

        hostname = mkOption {
          type = types.str;
          example = "px1.dnywe.com";
          description = ''
            Public hostname of this exit. Sent as the TLS SNI the client pins
            and must be covered by `certName`'s certificate.
          '';
        };

        certName = mkOption {
          type = types.str;
          default = "dnywe.com";
          description = ''
            Which `security.acme.certs.<name>` holds the certificate
            (DNS-01 wildcard, so no inbound TCP/80 is needed).
          '';
        };

        port = mkOption {
          type = types.port;
          default = 443;
          description = "UDP port Hysteria 2 listens on (QUIC, so UDP only).";
        };

        dnsPrimary = mkOption {
          type = types.enum [
            "cloudflare"
            "quad9"
          ];
          default = "cloudflare";
          description = ''
            DoH resolver this exit uses for the domain names it has to resolve
            itself (destination domains arriving over the tunnel).
          '';
        };

        users = mkOption {
          type = types.attrsOf types.str;
          default = { };
          example = {
            danny = "sing-box/danny";
          };
          description = ''
            Family member → secret key holding their Hysteria 2 password.
            Deleting one entry revokes exactly that password. Under
            `credentialSource = "generated"` only the last path component is
            used, as the file name under /var/lib/sing-box.
          '';
        };

        credentialSource = mkOption {
          type = types.enum [
            "sops"
            "generated"
          ];
          default = "sops";
          description = ''
            `sops` keeps passwords declarative in the host's secret.yaml.
            `generated` writes a random password once on first start to
            /var/lib/sing-box/<name> instead — deployable without the sops
            key, but the password then leaves the repo (read it as root and
            back it up), and revoking means deleting the file.
          '';
        };
      };

      config = mkIf cfg.enable {
        warnings = optional (cfg.users == { }) ''
          services.proxy-egress (${cfg.hostname}): no users configured, so
          sing-box is not started. Add e.g. `users.danny = "sing-box/danny";`
          in this host's services/proxy-egress.nix.
        '';

        # The password itself never enters the nix store: sops decrypts it to
        # /run/secrets/, and sing-box's own ExecStartPre substitutes it into
        # /run/sing-box/config.json (0700, owner sing-box).
        sops.secrets = optionalAttrs (cfg.credentialSource == "sops") (
          mapAttrs' (name: key: nameValuePair key { mode = "0400"; }) cfg.users
        );

        # Stopgap credential store: a random password per user, written once and
        # kept. Idempotent, so a restart never rotates it behind the clients'
        # back; delete the file to revoke.
        systemd.services.sing-box-credentials = mkIf (cfg.credentialSource == "generated") {
          description = "Generate initial sing-box credentials";
          wantedBy = [ "sing-box.service" ];
          before = [ "sing-box.service" ];
          serviceConfig = {
            Type = "oneshot";
            User = "sing-box";
            Group = "sing-box";
            StateDirectory = "sing-box";
            StateDirectoryMode = "0700";
          };
          script = concatMapStringsSep "\n" (name: ''
            f=/var/lib/sing-box/${baseNameOf cfg.users.${name}}
            if [ ! -s "$f" ]; then
              (umask 077; tr -dc 'a-zA-Z0-9' < /dev/urandom | head -c 24 > "$f")
            fi
          '') (attrNames cfg.users);
        };

        # /var/lib/acme/<cert> is chmod g=rX, so group membership is enough to
        # read the key — no need to hand sing-box ownership of the cert.
        users.groups.acme.members = [ "sing-box" ];

        security.acme.certs.${cfg.certName}.reloadServices = [ "sing-box.service" ];

        services.sing-box = {
          # An inbound with zero users has no authenticator, so keep the daemon
          # down until at least one credential exists.
          enable = cfg.users != { };

          settings = {
            # warn: auth failures are worth seeing, usernames stay out of logs.
            log = {
              level = "warn";
              timestamp = true;
            };

            dns = {
              # IP literals, so resolving the resolver needs no bootstrap DNS.
              # No `detour`: sing-box 1.14 refuses `detour = "direct"` when the
              # target is a plain direct outbound ("detour to an empty direct
              # outbound makes no sense", which `sing-box check` does not catch).
              # With `route.final = "direct"` these queries take that same path
              # anyway, so the route stays explicit and loop-free.
              servers = mapAttrsToList (_: s: {
                type = "https";
                inherit (s) tag server;
                path = "/dns-query";
              }) {
                primary = primary;
                fallback = fallback;
              };
              final = primary.tag;
              strategy = "prefer_ipv4";
              cache_capacity = 4096;
            };

            inbounds = [
              {
                type = "hysteria2";
                tag = "hy2-in";
                listen = "::";
                listen_port = cfg.port;

                # One credential per person: sing-box matches on the password
                # alone (no userpass alias like the official server), so the
                # name is a label for revocation, not something the client sends.
                users = mapAttrsToList (name: key: {
                  inherit name;
                  password = {
                    _secret = passwordPath key;
                  };
                }) cfg.users;

                # No up_mbps/down_mbps: both are unset, and this makes clients
                # use BBR instead of trusting a client-declared Brutal rate.
                ignore_client_bandwidth = true;

                tls = {
                  enabled = true;
                  server_name = cfg.hostname;
                  alpn = [ "h3" ];
                  certificate_path = "${config.security.acme.certs.${cfg.certName}.directory}/fullchain.pem";
                  key_path = "${config.security.acme.certs.${cfg.certName}.directory}/key.pem";
                };

                masquerade = {
                  type = "file";
                  directory = masqueradePage;
                };
              }
            ];

            outbounds = [
              {
                type = "direct";
                tag = "direct";
              }
            ];

            route = {
              final = "direct";
              default_domain_resolver = primary.tag;
            };
          };
        };

        # dn-server mkForce's its per-interface port lists (firewall-ports.nix),
        # so there the same port has to be listed in that file instead.
        networking.firewall.allowedUDPPorts = [ cfg.port ];
      };
    };
}
