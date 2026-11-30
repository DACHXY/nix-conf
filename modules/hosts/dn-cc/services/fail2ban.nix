{ config, ... }:
let
  ntfyHostname = config.flake.public.config.services.ntfy.hostname;
  inherit (config.flake.public.config) domain;
in
{
  configurations.nixos.dn-cc.module =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      inherit (config.networking) hostName;
      allowedIPv4 = config.server-rules.rule.default.allowed.ipv4;
      ntfyScript = pkgs.writeShellScript "" ''
        set -o allexport
        source "${config.sops.secrets."ntfy".path}"
        set +o allexport

        NTFY_URL="https://${ntfyHostname}"
        ${pkgs.curl}/bin/curl -u "$NTFY_USER" \
             -H "$1" \
             -d "$2" \
             "$NTFY_URL/fail2ban"
      '';
      nginxAccessLogPath = "/var/log/nginx/access.log";
      nginxErrorLogPath = "/var/log/nginx/error.log";
      enableNotify = false;

      # ==== Banning behind Cloudflare ==== #
      # Web clients reach nginx through Cloudflare, so an iptables ban on the
      # client address never matches a packet. Each jail instead keeps its
      # bans as `geo` entries in its own map; nginx includes all of them as
      # $f2b_banned (checked by every vhost in nginx.nix) and reloads on change.
      # One file per jail, so one jail unbanning never lifts another's ban.
      banDir = "/var/lib/nginx-ban";
      banScript = pkgs.writeShellScript "nginx-ban" ''
        set -euo pipefail
        op=$1 jail=$2 ip=''${3:-}
        [[ $jail =~ ^[A-Za-z0-9_-]+$ ]] || { echo "bad jail name: $jail" >&2; exit 1; }
        map=${banDir}/$jail.map
        # nginx runs (and `nginx -t`s on reload) as the nginx user, while
        # fail2ban's umask would leave the map root-only: the reload then
        # fails and the ban silently never takes effect.
        umask 022
        exec 9>${banDir}/.lock
        ${pkgs.util-linux}/bin/flock 9
        case "$op" in
          # fail2ban re-bans everything from its DB after a start, so the
          # map only has to be emptied, never reconciled.
          flush) : > "$map" ;;
          ban)
            ${pkgs.gnugrep}/bin/grep -qxF "$ip 1;" "$map" 2>/dev/null \
              || echo "$ip 1;" >> "$map"
            ;;
          unban)
            ${pkgs.gnugrep}/bin/grep -vxF "$ip 1;" "$map" > "$map.new" || true
            mv "$map.new" "$map"
            ;;
        esac
        # Maps written before the umask fix are still 0600.
        chmod 0644 "$map"
        # Fail loudly: fail2ban logs a failed action, a silent reload failure
        # would leave the ban recorded but not enforced.
        ${pkgs.systemd}/bin/systemctl reload nginx.service
      '';

      action = lib.concatStringsSep "\n           " (
        [ "nginx-ban" ] ++ lib.optional enableNotify "ntfy"
      );

      # ==== Filters ==== #
      # All on nginx.nix's `main` log_format:
      #   $remote_addr - $remote_user [$time_local] "$host" "$request"
      #   "$country_code" "$country_name" $status $bytes upstream_status=...
      #   upstream_addr=... "$http_referer" "$http_user_agent"
      # The stock nginx filters expect the request right after the date, so
      # none of them could match this. <HOST> is always the first field
      # (real_ip from CF-Connecting-IP), which a client cannot forge; the
      # free-text fields after it can only decide whether a line matches.
      # `.*` covers $remote_user, which may contain spaces. fail2ban cuts the
      # timestamp out before matching, leaving `[]` behind.
      pre = ''^<HOST> - .* \[\] "[^"]*" '';
      # "$request" "cc" "country" $status
      reqStatus = req: status: ''${pre}"${req}" "[^"]*" "[^"]*" ${status} '';

      filters = {
        # Well-known scanner targets; nothing on dn-cc serves these.
        nginx-url-probe.failregex = [
          (reqStatus ''[A-Z]+ /+(?:wp-|wordpress|xmlrpc\.php|(?:php)?my-?admin|pma/|mysqladmin|cgi-bin/|boaform|\.env|\.git/|\.aws/|\.ssh/|vendor/phpunit|roundcube|horde|HNAP1|actuator/|solr/|owa/auth)[^"]*'' ''\d+'')
          # Raw binary (TLS/SMB/RDP probes) where an HTTP request line belongs.
          ''${pre}"[^"]*\\x[0-9A-Fa-f]{2}''
        ];

        # Script extensions that failed. Status-gated: Nextcloud legitimately
        # serves /index.php, /remote.php, /ocs/v2.php with 2xx/3xx.
        nginx-noscript.failregex = [
          (reqStatus ''[A-Z]+ [^" ]*\.(?:php\d?|aspx?|jsp|cgi|pl|exe|dll|cfm|sh)(?:[?/][^" ]*)? [^"]*'' "(?:400|403|404|405|444)")
        ];

        # Bursts of 404s. App APIs that 404 in normal use (Matrix media and
        # profiles, Nextcloud previews/avatars, favicons) are not counted.
        nginx-404 = {
          failregex = [ (reqStatus ''[^"]*'' "404") ];
          ignoreregex = [
            ''^\S+ - .* \[\] "[^"]*" "[A-Z]+ /+(?:_matrix/|_synapse/|remote\.php|ocs/|index\.php|apps/|avatar/|core/preview|favicon|apple-touch-icon|robots\.txt|\.well-known/)''
          ];
        };

        # Scanner/exploit-kit user agents (the last field of the line).
        nginx-bad-user-agent.failregex = [
          ''${pre}.*"[^"]*(?i:sqlmap|nikto|nmap|masscan|zgrab|nuclei|dirbuster|gobuster|feroxbuster|ffuf|wpscan|nessus|acunetix|openvas|w3af|jorgee|zmeu|l9explore|l9tcpid)[^"]*"$''
        ];

        # Keycloak answers a wrong password with the login form again (200)
        # and a success with a redirect (302). With OTP enabled, a correct
        # password also returns 200 (the OTP form), hence the margin.
        nginx-keycloak-login.failregex = [
          ''^<HOST> - .* \[\] "login\.${lib.escapeRegex domain}" "POST /realms/[^/]+/login-actions/authenticate[^"]*" "[^"]*" "[^"]*" 200 ''
        ];
      };

      mkFilter =
        def:
        let
          lines = l: lib.concatStringsSep "\n            " l;
        in
        ''
          [Definition]
          failregex = ${lines (def.failregex or [ ])}
          ignoreregex = ${lines (def.ignoreregex or [ ])}
        '';

      accessJail = filter: extra: {
        enabled = true;
        inherit filter action;
        logpath = nginxAccessLogPath;
        backend = "auto";
      }
      // extra;
    in
    {
      sops.secrets."ntfy" = {
        sopsFile = ../secret.yaml;
        mode = "0600";
      };

      environment.etc = {
        # Define an action that will trigger a Ntfy push notification upon the issue of every new ban
        "fail2ban/action.d/ntfy.local".text = lib.mkDefault (
          lib.mkAfter ''
            [Definition]
            norestored = 1
            actionban = ${ntfyScript} "Title: \"<ip>\" has been banned" "\"<name>\" jail has banned \"<ip>\" from accessing [${hostName}] after <failures> attempts of hacking the system."
          ''
        );

        "fail2ban/action.d/nginx-ban.local".text = ''
          [Definition]
          actionstart = ${banScript} flush <name>
          actionstop = ${banScript} flush <name>
          actioncheck =
          actionban = ${banScript} ban <name> <ip>
          actionunban = ${banScript} unban <name> <ip>
        '';
      }
      // lib.mapAttrs' (
        name: def: lib.nameValuePair "fail2ban/filter.d/${name}.local" { text = mkFilter def; }
      ) filters;

      systemd.tmpfiles.rules = [
        "d ${banDir} 0755 root root -"
        # Repairs maps an earlier version left root-only (see banScript), so
        # the activation's nginx reload can read them.
        "z ${banDir}/*.map 0644 root root -"
      ];
      systemd.services.fail2ban.serviceConfig.ReadWritePaths = [ banDir ];

      services.nginx.appendHttpConfig = ''
        geo $f2b_banned {
          default 0;
          include ${banDir}/*.map;
        }
      '';

      services.fail2ban = {
        enable = true;
        maxretry = 5;
        ignoreIP = allowedIPv4;
        bantime = "24h";
        bantime-increment = {
          enable = true;
          multipliers = "1 32 64";
          maxtime = "1y";
          overalljails = true;
        };

        jails = {
          # Direct TCP, not proxied: the default iptables action works here.
          sshd.settings = {
            backend = "systemd";
            mode = "aggressive";
          };

          nginx-url-probe.settings = accessJail "nginx-url-probe" {
            maxretry = 2;
            findtime = 600;
          };
          nginx-noscript.settings = accessJail "nginx-noscript" {
            maxretry = 5;
            findtime = 600;
          };
          nginx-404.settings = accessJail "nginx-404" {
            maxretry = 20;
            findtime = 300;
          };
          nginx-bad-user-agent.settings = accessJail "nginx-bad-user-agent" {
            maxretry = 2;
            findtime = 600;
          };
          nginx-login-bruteforce.settings = accessJail "nginx-keycloak-login" {
            maxretry = 8;
            findtime = 600;
          };

          # Stock filters on the error log, whose format is nginx's own.
          nginx-http-auth.settings = {
            enabled = true;
            filter = "nginx-http-auth";
            inherit action;
            logpath = nginxErrorLogPath;
            backend = "auto";
            maxretry = 5;
            findtime = 600;
          };
          nginx-limit-req.settings = {
            enabled = true;
            filter = "nginx-limit-req";
            inherit action;
            logpath = nginxErrorLogPath;
            backend = "auto";
            maxretry = 10;
            findtime = 300;
          };
        };
      };
    };
}
