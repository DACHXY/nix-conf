{ config, ... }:
let
  inherit (config.flake.public.config) domain;
in
{
  # Exchange ActiveSync in front of the department's IMAP server, so phones
  # get push (EAS Ping -> IMAP IDLE) for the CS mailbox. Credentials are
  # passed through on every request: nothing here stores a password, only
  # per-device sync state under /var/lib/z-push.
  configurations.nixos.dn-cc.module =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      fqdn = "eas.${domain}";
      stateDir = "/var/lib/z-push";
      user = "z-push";

      imapHost = "imap.cs.nycu.edu.tw";
      smtpHost = "smtp.cs.nycu.edu.tw";
      mailDomain = "cs.nycu.edu.tw";
      # ext-imap's c-client sends no SNI, so the server answers with its
      # default certificate (CN=maildirect7.cc.cs.nctu.edu.tw) and the
      # hostname check fails. stunnel does the TLS with SNI and full
      # verification instead; Z-Push talks plain IMAP to it over loopback.
      # Next to Stalwart's 3009x loopback ports (webui bundle is 30101).
      imapTunnelPort = 30100;

      # Kept private in nix-server-security (server-rules.extra.dn-cc.z-push):
      # - allowedUsers: department logins allowed through this server; anyone
      #   else is refused before their password is sent on (401, so the
      #   nginx-eas-auth jail counts it). Lowercase bare logins.
      # - fromAliasDomains: each user may also send as <login>@<domain> (the
      #   department SMTP accepts these for the same login). Offered to the
      #   device as extra SMTP addresses; any other From is still rewritten
      #   to <login>@${mailDomain}.
      inherit (config.server-rules.extra.dn-cc.z-push) allowedUsers fromAliasDomains;

      # Cloudflare drops a request that is idle for 100s, so a held Ping or
      # Sync must answer before that (same limit as Stalwart's maxHeartbeat).
      maxHold = 90;

      phpStrings = l: "array(${lib.concatMapStringsSep ", " (x: "'${x}'") l})";
      # Appended to backend/imap/user_identity.php (no closing `?>` there).
      identityHelpers = ''

        // ---- added by nix-conf (z-push.nix) ----
        define('ZPUSH_ALLOWED_USERS', ${phpStrings allowedUsers});
        define('ZPUSH_FROM_ALIAS_DOMAINS', ${phpStrings fromAliasDomains});

        // Every address the user may send as; the default one first.
        function zpushFromAddresses($username, $domain) {
            $addrs = array(getDefaultEmailValue($username, $domain));
            foreach (ZPUSH_FROM_ALIAS_DOMAINS as $d)
                $addrs[] = $username . '@' . $d;
            return array_values(array_unique(array_map('strtolower', $addrs)));
        }

        // True when a From header is exactly one of those addresses
        // ("Name <addr>" or a bare addr; a single address only).
        function zpushIsAllowedFrom($header, $username, $domain) {
            if (substr_count($header, '@') !== 1)
                return false;
            $addr = preg_match('/<([^<>]*)>\s*$/', $header, $m) ? $m[1] : $header;
            return in_array(strtolower(trim($addr)), zpushFromAddresses($username, $domain), true);
        }
      '';

      # 2.7.x still targets PHP 8.x up to 8.3; ext-imap left core in 8.4 and
      # comes from PECL here either way.
      php = pkgs.php83.buildEnv {
        # sysvshm + sysvsem back IpcSharedMemoryProvider.
        extensions =
          { enabled, all }:
          enabled
          ++ [
            all.imap
            all.sysvshm
          ];
      };

      # Each entry rewrites one `define('NAME', ...)` in the upstream config;
      # the build fails if the define is gone, so a version bump that renames
      # a setting can't silently fall back to the upstream default.
      mainDefines = {
        TIMEZONE = "'Asia/Taipei'";
        # The phone sends user@cs.nycu.edu.tw; the IMAP login is the bare user.
        USE_FULLEMAIL_FOR_LOGIN = "false";
        STATE_DIR = "'${stateDir}/'";
        IPC_PROVIDER = "'IpcSharedMemoryProvider'";
        # Local syslog -> journald, picked up by Alloy like everything else.
        LOGBACKEND = "'syslog'";
        LOGAUTHFAIL = "true";
        # Single user: no device policy (passcode, wipe) to accept.
        PROVISIONING = "false";
        # No heartbeat bound: with one, a longer heartbeat is answered at once
        # with status 5 (out of range), and iOS then waits a minute or two
        # before pinging again -- mail arrived ~2 min late. Requests are held
        # at most maxHold seconds instead (CheckForChanges patch below).
        PING_HIGHER_BOUND_LIFETIME = "false";
        # IMAP has no push here (c-client has no IDLE), so a held Ping polls
        # the pinged folders: every 10s instead of 30s bounds the delay.
        PING_INTERVAL = "10";
        BACKEND_PROVIDER = "'BackendIMAP'";
      };
      imapDefines = {
        IMAP_SERVER = "'127.0.0.1'";
        IMAP_PORT = toString imapTunnelPort;
        IMAP_OPTIONS = "'/notls'";
        IMAP_DEFAULTFROM = "'@${mailDomain}'";
        # Without this BackendIMAP refuses every request (HTTP 500, shown by
        # iOS as "Unable to verify account information"). Names match
        # case-insensitively, so the upstream SENT/DRAFTS/TRASH already fit
        # Dovecot's Sent/Drafts/Trash; only its spam folder is named Junk.
        IMAP_FOLDER_CONFIGURED = "true";
        IMAP_FOLDER_SPAM = "'Junk'";
        IMAP_SMTP_METHOD = "'smtp'";
        SYSTEM_MIME_TYPES_MAPPING = "'${pkgs.mailcap}/etc/mime.types'";
      };
      # Implicit TLS straight from PHP: its stream wrapper does send SNI, so
      # the certificate verifies without a tunnel. `imap_username` and
      # `imap_password` are placeholders Z-Push swaps for the credentials of
      # the current request.
      smtpParams = "array('host' => 'ssl://${smtpHost}', 'port' => 465, 'auth' => true, 'username' => 'imap_username', 'password' => 'imap_password')";

      setDefines =
        file: defines:
        lib.concatStrings (
          lib.mapAttrsToList (name: value: ''
            setDefine ${file} ${name} ${lib.escapeShellArg value}
          '') defines
        );

      z-push = pkgs.stdenvNoCC.mkDerivation (finalAttrs: {
        pname = "z-push";
        version = "2.7.7";

        src = pkgs.fetchFromGitHub {
          owner = "Z-Hub";
          repo = "Z-Push";
          tag = finalAttrs.version;
          hash = "sha256-4Z7rvD3+Xgz3Xn0RsxredbFBN39/uc6dlo2BsKnJDj8=";
        };

        dontBuild = true;

        installPhase = ''
          runHook preInstall

          setDefine() {
            local file=$1 name=$2 value=$3
            grep -qE "^\s*define\(['\"]$name['\"]," "$file" \
              || { echo "z-push: no define('$name') in $file" >&2; exit 1; }
            sed -i -E "s|^(\s*define\(['\"]$name['\"],\s*).*\);|\1$value);|" "$file"
          }

          cd src
          ${setDefines "config.php" mainDefines}
          ${setDefines "backend/imap/config.php" imapDefines}
          substituteInPlace backend/imap/config.php \
            --replace-fail '$imap_smtp_params = array();' \
                           ${lib.escapeShellArg "$imap_smtp_params = ${smtpParams};"}
          # PHP treats retries=0 as "c-client default", i.e. 3 LOGIN attempts
          # per request; a phone with a stale password would then burn the
          # department's failed-login budget three times as fast.
          substituteInPlace backend/imap/imap.php \
            --replace-fail 'OP_HALFOPEN, 0, $this->imapParams' \
                           'OP_HALFOPEN, 1, $this->imapParams'
          # A failed IMAP login is always reported as 401, even when the
          # department's server says it is temporarily down ([UNAVAILABLE],
          # seen as a ~20s auth-backend blip) or can't be reached at all. The
          # phone then asks for the password again, and the nginx-eas-auth
          # jail counts each one as a wrong password -- a longer outage would
          # ban the phone. Answer 503 + Retry-After for those instead.
          substituteInPlace backend/imap/imap.php \
            --replace-fail ${lib.escapeShellArg ''
              ZLog::Write(LOGLEVEL_ERROR, sprintf("BackendIMAP->Logon(): can't connect as user '%s' on '%s': %s", $username, $this->server, imap_last_error()));
                          return false;''} \
                           ${lib.escapeShellArg ''
              $imapError = imap_last_error();
                          ZLog::Write(LOGLEVEL_ERROR, sprintf("BackendIMAP->Logon(): can't connect as user '%s' on '%s': %s", $username, $this->server, $imapError));
                          if (preg_match('/\[UNAVAILABLE\]|Connection refused|Connection timed out|Can.t connect/i', (string) $imapError))
                              throw new ServiceUnavailableException("IMAP server temporarily unavailable: " . $imapError);
                          return false;''}
          # Same during a request: imap_reconnect() ignores a failed re-login
          # and leaves $this->mbox false, so the next imap_* call (e.g. in a
          # Ping's ChangesSink) dies with a TypeError and the phone gets 500.
          substituteInPlace backend/imap/imap.php \
            --replace-fail ${lib.escapeShellArg ''
              $this->mbox = @imap_open($this->server, $this->username, $this->password, OP_HALFOPEN, 1, $this->imapParams);''} \
                           ${lib.escapeShellArg ''
              $this->mbox = @imap_open($this->server, $this->username, $this->password, OP_HALFOPEN, 1, $this->imapParams);
                          if (!$this->mbox)
                              throw new ServiceUnavailableException("BackendIMAP->imap_reconnect(): " . imap_last_error());''}

          # Settings/UserInformation reports the bare login (no domain, since
          # USE_FULLEMAIL_FOR_LOGIN strips the domain) as the account's SMTP
          # address, so iOS has no real address to offer as From. Report the
          # same IMAP_DEFAULTFROM-derived address GetUserDetails() already uses,
          # plus the alias addresses (fromAliasDomains) as extra SMTP addresses.
          substituteInPlace backend/imap/imap.php \
            --replace-fail '$emailaddresses->smtpaddress[] = $this->username;' \
                           '$emailaddresses->smtpaddress = zpushFromAddresses($this->username, $this->domain);' \
            --replace-fail 'primarysmtpaddress = $this->username;' \
                           'primarysmtpaddress = getDefaultEmailValue($this->username, $this->domain);' \
            --replace-fail '$userinformation->emailaddresses[] = $this->username;' \
                           '$userinformation->emailaddresses = zpushFromAddresses($this->username, $this->domain);'

          cat >> backend/imap/user_identity.php <<'PHP'
          ${identityHelpers}
          PHP

          # Only allowedUsers may log in (checked before the password goes to
          # the department's IMAP server).
          substituteInPlace backend/imap/imap.php \
            --replace-fail '        // open the IMAP-mailbox' \
                           ${lib.escapeShellArg ''
              if (!in_array(strtolower($username), ZPUSH_ALLOWED_USERS, true)) {
                          ZLog::Write(LOGLEVEL_WARN, sprintf("BackendIMAP->Logon(): user '%s' is not allowed on this server", $username));
                          return false;
                      }

                      // open the IMAP-mailbox''}

          # Keep a From the user is allowed to send as (an alias picked on the
          # device); anything else is still rewritten to the default address.
          substituteInPlace backend/imap/imap.php \
            --replace-fail ${lib.escapeShellArg ''
              $from = getDefaultFromValue($this->username, $this->domain);

                      if (isset($headers["from"])) {''} \
                           ${lib.escapeShellArg ''
              $from = getDefaultFromValue($this->username, $this->domain);

                      foreach (array("from", "From") as $k) {
                          if (isset($headers[$k]) && zpushIsAllowedFrom($headers[$k], $this->username, $this->domain)) {
                              ZLog::Write(LOGLEVEL_INFO, sprintf("BackendIMAP->setFromHeaderValue(): keeping allowed From: %s", $headers[$k]));
                              return;
                          }
                      }

                      if (isset($headers["from"])) {''}

          # Hold Ping/Sync-wait for at most maxHold seconds whatever heartbeat
          # the device asks for, and answer "no changes" then; the device
          # simply pings again, so one is always pending.
          substituteInPlace lib/core/synccollections.php \
            --replace-fail 'public function CheckForChanges($lifetime = 600, $interval = 30, $onlyPingable = false) {' \
                           ${lib.escapeShellArg ''
              public function CheckForChanges($lifetime = 600, $interval = 30, $onlyPingable = false) {
                      $lifetime = min($lifetime, ${toString maxHold});''}

          mkdir -p $out/share
          cp -r . $out/share/z-push

          runHook postInstall
        '';

        meta = {
          description = "Exchange ActiveSync server with pluggable backends";
          homepage = "https://github.com/Z-Hub/Z-Push";
          license = lib.licenses.agpl3Only;
          platforms = lib.platforms.all;
        };
      });

      root = "${z-push}/share/z-push";

    in
    {
      users.users.${user} = {
        isSystemUser = true;
        group = user;
      };
      users.groups.${user} = { };

      systemd.tmpfiles.rules = [
        "d ${stateDir} 0750 ${user} ${user} -"
      ];

      services.stunnel = {
        enable = true;
        clients.z-push-imap = {
          accept = "127.0.0.1:${toString imapTunnelPort}";
          connect = "${imapHost}:993";
          # SNI defaults to the connect host; also verify the name, not just
          # the chain (verifyChain + system CA bundle are module defaults).
          checkHost = imapHost;
        };
      };

      services.phpfpm.pools.z-push = {
        inherit user;
        group = user;
        phpPackage = php;
        settings = {
          "listen.owner" = config.services.nginx.user;
          "listen.group" = config.services.nginx.group;
          # Every open Ping holds a worker for up to 90s.
          pm = "dynamic";
          "pm.max_children" = 16;
          "pm.start_servers" = 2;
          "pm.min_spare_servers" = 1;
          "pm.max_spare_servers" = 4;
          "catch_workers_output" = true;
        };
        phpOptions = ''
          date.timezone = Asia/Taipei
          memory_limit = 256M
          upload_max_filesize = 40M
          post_max_size = 40M
        '';
      };

      # ==== fail2ban: wrong EAS passwords ==== #
      # Matched on nginx's access log, not Z-Push's LOGAUTHFAIL line: that
      # one embeds the client-supplied username verbatim, so a crafted login
      # could plant "IP: <someone else>" and get a third party banned. Here
      # the address is the line's first field, set by nginx (real_ip from
      # CF-Connecting-IP, which only Cloudflare can deliver past origin pull).
      # Only POSTs count: devices probe with unauthenticated OPTIONS first.
      environment.etc."fail2ban/filter.d/nginx-eas-auth.local".text = ''
        [Definition]
        failregex = ^<HOST> - .* "${lib.escapeRegex fqdn}" "POST /Microsoft-Server-ActiveSync[^"]*" "[^"]*" "[^"]*" 401
      '';

      services.fail2ban.jails.nginx-eas-auth.settings = {
        enabled = true;
        filter = "nginx-eas-auth";
        logpath = "/var/log/nginx/access.log";
        backend = "auto";
        # Generic nginx map ban, see services/fail2ban.nix.
        action = "nginx-ban";
        # Below the department's own lockout, so a guesser is stopped here
        # before it can lock the real account.
        maxretry = 5;
        findtime = 600;
        # Short first ban: a phone still holding an old password is the most
        # likely offender (bantime-increment still escalates repeats).
        bantime = "1h";
      };

      # TLS, Cloudflare origin-pull and access policy for this vhost live with
      # the others in services/nginx.nix; this only adds the endpoint.
      services.nginx.virtualHosts.${fqdn} = {
        locations."/".return = "404";
        locations."/Microsoft-Server-ActiveSync".extraConfig = ''
          include ${config.services.nginx.package}/conf/fastcgi_params;
          fastcgi_param SCRIPT_FILENAME ${root}/index.php;
          fastcgi_param PHP_VALUE "include_path=.:${root}/";
          fastcgi_pass unix:${config.services.phpfpm.pools.z-push.socket};
          # Ping holds the request up to maxHold seconds, and a
          # large initial Sync can take longer than nginx's 60s default.
          fastcgi_read_timeout 300s;
          client_max_body_size 40m;
        '';
      };
    };
}
