{ config, ... }:
let
  # The flake's own config (host IPs live in modules/config/public-config.nix),
  # as opposed to the NixOS `config` inside the module below.
  globalConfig = config;
in
{
  configurations.nixos.dn-server.module =
    {
      lib,
      config,
      pkgs,
      ...
    }:
    let
      inherit (lib) mkIf;
      backupAt = "*-*-* 03:00:00";
      backupPath = "/mnt/backup_dn";
      backupScript = pkgs.writeShellScript "backup-nextcloud.sh" ''
        nextcloudPath="${config.services.nextcloud.datadir}"

        if [ ! -d "$nextcloudPath" ]; then
          echo "nextcloud path not found: $nextcloudPath"
          exit 1
        fi

        backupPath="${backupPath}"
        nextcloudBakPath="$backupPath"

        if [ ! -d "$backupPath" ]; then
          echo "Backup device is not mounted: $backupPath"
          exit 1
        fi

        echo "Start syncing..."
        ${lib.getExe pkgs.rsync} -rh --delete "$nextcloudPath" "$nextcloudBakPath"
        echo "Data dir backup completed."
      '';

      # The exFAT disk that holds the nightly dumps has no permissions at all
      # (mode 777 everywhere) and there is no offsite copy. Everything that
      # leaves the internal disk is age-encrypted to these three keys first, so
      # the disk -- and dn-cc -- only ever see ciphertext. No private key lives
      # on the server.
      ageRecipients = [
        "age1uc7rnxprh7372xrsmvg9qjgztd4tgrznymnw85ndkkvqtfmm24cqrme4er"
        "age1re6fndpj0hntw3hp04wv48s0947lgxw5w2y9jmxazx763ux8qggs045u2n"
        "age1zjr036sqst5spej96gvc279ql4cjmx78e3mk8cwgz9mylw60pdtq04c2h0"
      ];
      # Offsite receivers. dn-cc (over wg2) and dn-gcp (over wg0) both run
      # rrsync and only ever see ciphertext — the same keypair authorizes both,
      # and neither holds a decryption key.
      offsiteTargets = [
        globalConfig.flake.public.config.machines.dn-cc.ip
        globalConfig.flake.public.config.machines.gcp.ip
      ];
      encryptedDir = "/var/backup/encrypted";
      offsiteDir = "/var/lib/backup-offsite";
      # node_exporter textfile (read by the master-server scrape job). The
      # dashboard's only source of truth for this host's backup state.
      textfileDir = "/var/lib/prometheus-node-exporter-textfiles";

      # Generates the offsite keypair on first run; the public half has to be
      # pasted into modules/hosts/dn-cc/services/backup-receiver.nix.
      offsiteKeyScript = pkgs.writeShellApplication {
        name = "backup-offsite-key";
        runtimeInputs = [
          pkgs.coreutils
          pkgs.openssh
        ];
        text = ''
          dir=${offsiteDir}
          if [ ! -f "$dir/id_ed25519" ]; then
            ssh-keygen -q -t ed25519 -N "" -C backup@dn-server -f "$dir/id_ed25519"
          fi
          [ -f "$dir/known_hosts" ] || : > "$dir/known_hosts"
          chmod 0600 "$dir/known_hosts"
        '';
      };

      encryptedBackupScript = pkgs.writeShellApplication {
        name = "backup-encrypted";
        runtimeInputs = [
          pkgs.age
          pkgs.coreutils
          pkgs.findutils
          pkgs.gnutar
          pkgs.gzip
          pkgs.rsync
          pkgs.openssh
          pkgs.util-linux
        ];
        text = ''
          postgresDir=${config.services.postgresqlBackup.location}
          # The vaultwarden module has no dataDir option; this is its StateDirectory.
          vaultwardenDir=/var/lib/vaultwarden
          outDir=${encryptedDir}
          offsiteDir=${offsiteDir}
          name="dn-server-$(date +%F).tar.age"

          if [ ! -d "$postgresDir" ]; then
            echo "no database dumps in $postgresDir" >&2
            exit 1
          fi
          if [ ! -d "$vaultwardenDir" ]; then
            echo "no vaultwarden data in $vaultwardenDir" >&2
            exit 1
          fi

          install -d -m 0700 "$outDir"
          tmp=$(mktemp -d)
          trap 'rm -rf "$tmp"' EXIT

          # tar | age in one pipeline: the plaintext archive never reaches a disk.
          # The .prev rotation copies of the dumps and vaultwarden's caches are
          # regenerable, so they are left out.
          tar -cz -f - \
            --exclude='*.prev.*' \
            --exclude='vaultwarden/icon_cache' \
            --exclude='vaultwarden/tmp' \
            -C "$(dirname "$postgresDir")" "$(basename "$postgresDir")" \
            -C "$(dirname "$vaultwardenDir")" "$(basename "$vaultwardenDir")" \
            | age ${lib.concatMapStrings (recipient: "-r ${recipient} ") ageRecipients}\
            > "$tmp/$name"

          mv "$tmp/$name" "$outDir/$name"

          if mountpoint -q ${backupPath}; then
            install -d -m 0700 ${backupPath}/encrypted
            cp "$outDir/$name" ${backupPath}/encrypted/
            find ${backupPath}/encrypted -maxdepth 1 -name '*.tar.age' -type f -mtime +14 -delete
          else
            echo "warning: ${backupPath} is not mounted, skipping the disk copy" >&2
          fi

          # The newest 14 archives stay on the internal disk, the one just written
          # included; anything past that is about a fortnight of dailies.
          find "$outDir" -maxdepth 1 -name '*.tar.age' -type f -printf '%T@ %p\n' \
            | sort -rn \
            | tail -n +15 \
            | cut -d' ' -f2- \
            | xargs -r rm -f

          # Offsite last: a failure here fails the unit, after the local copies
          # above are in place. Both receivers run rrsync (write-only), so a
          # compromised dn-server can only drop archives, never read or delete.
          for offsite in ${toString offsiteTargets}; do
            rsync -e "ssh -i $offsiteDir/id_ed25519 -o IdentitiesOnly=yes -o StrictHostKeyChecking=accept-new -o UserKnownHostsFile=$offsiteDir/known_hosts" \
              -- "$outDir/$name" "backup@$offsite:"
          done
        '';
      };

      # Runs as ExecStartPost: a failed backup never refreshes the textfile,
      # so the ages on the dashboard keep growing instead of lying.
      backupMetricsScript = pkgs.writeShellApplication {
        name = "backup-write-metrics";
        runtimeInputs = [
          pkgs.coreutils
          pkgs.findutils
          pkgs.util-linux
        ];
        text = ''
          outDir=${encryptedDir}
          now=$(date +%s)
          newest=$(find "$outDir" -maxdepth 1 -name '*.tar.age' -printf '%T@\n' \
            | sort -rn | head -n1 | cut -d. -f1)
          # Empty before the first successful run.
          [ -n "$newest" ] || newest=0
          count=$(find "$outDir" -maxdepth 1 -name '*.tar.age' | wc -l)
          total=$(du -sb "$outDir" | cut -f1)
          printf 'backup_last_success_timestamp_seconds %s\nbackup_newest_timestamp_seconds %s\nbackup_archive_count %s\nbackup_total_bytes %s\nbackup_status_last_run_timestamp_seconds %s\nbackup_exfat_mounted %s\n' \
            "$now" "$newest" "$count" "$total" "$now" \
            "$(mountpoint -q ${backupPath} && echo 1 || echo 0)" \
            > ${textfileDir}/backup.prom
        '';
      };

      # OnFailure hook: push to ntfy (same secret + basic-auth pattern as
      # dn-cc's fail2ban action). Requires NTFY_USER in dn-server's "ntfy"
      # secret; if the var is missing this notify fails silently without
      # affecting the backup itself.
      backupNotifyScript = pkgs.writeShellApplication {
        name = "backup-notify-failure";
        runtimeInputs = [ pkgs.curl ];
        text = ''
          set -o allexport
          # shellcheck disable=SC1091  # the sops secret only exists at runtime
          source "${config.sops.secrets."ntfy".path}"
          set +o allexport
          curl -sS -u "$NTFY_USER" \
            -H "Title: backup-encrypted failed on ${config.networking.hostName}" \
            -H "Tags: warning" \
            -d "systemctl status backup-encrypted.service" \
            "${globalConfig.flake.public.config.services.ntfy.endpoint}/backups"
        '';
      };
    in
    lib.mkMerge [
      {
        services.postgresqlBackup = {
          enable = true;
          startAt = backupAt;
          pgdumpOptions = "--no-owner";
          databases = [
            "nextcloud"
            "vaultwarden"
            "paperless"
            "keycloak"
            "pdns"
            "powerdnsadmin"
            "roundcube"
            "grafana"
            "crowdsec"
            "netbird"
            "forgejo"
          ];
          # Root/postgres-only, on the internal disk: the dumps are plaintext,
          # so they must not sit on a world-readable exFAT volume.
          location = "/var/backup/postgresql";
        };

        systemd = {
          tmpfiles.rules = [
            "d ${encryptedDir} 0700 root root -"
            "d ${textfileDir} 0755 root root -"
          ];

          services.backup-encrypted = {
            description = "Encrypted backup of the PostgreSQL dumps and Vaultwarden";
            # Failure notification: the notify unit is a oneshot that only ever
            # runs when this unit enters the failed state.
            unitConfig = {
              OnFailure = [ "backup-encrypted-notify.service" ];
            };
            serviceConfig = {
              Type = "oneshot";
              StateDirectory = "backup-offsite";
              StateDirectoryMode = "0700";
              ExecStartPre = lib.getExe offsiteKeyScript;
              ExecStart = lib.getExe encryptedBackupScript;
              ExecStartPost = lib.getExe backupMetricsScript;
              # Writable: the archive directory, the exFAT disk, the textfile
              # directory and the state directory (offsite key). The dumps and
              # the Vaultwarden data are only read.
              ReadWritePaths = [
                encryptedDir
                backupPath
                textfileDir
              ];
              ProtectSystem = "strict";
              ProtectHome = true;
              PrivateTmp = true;
              NoNewPrivileges = true;
              RestrictSUIDSGID = true;
              RestrictAddressFamilies = [
                "AF_UNIX"
                "AF_INET"
                "AF_INET6"
                "AF_NETLINK"
              ];
            };
          };

          services.backup-encrypted-notify = {
            description = "Push an ntfy notification after backup-encrypted failed";
            serviceConfig = {
              Type = "oneshot";
              ExecStart = lib.getExe backupNotifyScript;
            };
          };

          timers.backup-encrypted = {
            enable = true;
            description = "Encrypted backup of the PostgreSQL dumps and Vaultwarden";
            timerConfig = {
              # Half an hour after postgresqlBackup dumps the databases.
              OnCalendar = "*-*-* 03:30:00";
              Persistent = true;
              Unit = "backup-encrypted.service";
            };
            wantedBy = [ "timers.target" ];
          };
        };
      }

      (mkIf config.services.nextcloud.enable {
        systemd.timers."nextcloud-backup" = {
          enable = true;
          description = "Nextcloud backup";
          timerConfig = {
            OnCalendar = backupAt;
            Persistent = true;
            OnUnitActiveSec = "1d";
            AccuracySec = "1h";
            Unit = "nextcloud-backup.service";
          };
          wantedBy = [ "timers.target" ];
        };

        systemd.services."nextcloud-backup" = {
          enable = true;
          script = "${backupScript}";
          serviceConfig = {
            User = "nextcloud";
          };
        };
      })
    ];
}
