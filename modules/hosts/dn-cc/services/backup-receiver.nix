{
  configurations.nixos.dn-cc.module =
    {
      lib,
      config,
      pkgs,
      ...
    }:
    let
      # dn-server's offsite public key. Until the real half of
      # /var/lib/backup-offsite/id_ed25519.pub (dn-server) is pasted here the
      # placeholder authorizes nobody: the key list stays empty.
      dnServerBackupKey = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAILkh98VrD6dACXoHgp0PF7Vn7bBTEbS6yOA1g6vQE2Aa backup@dn-server";

      # rrsync is write-only (`-wo`) and confined to the backup directory, so
      # even a compromised dn-server can only drop archives, not read or delete
      # anything else over this key.
      authorizedKeys = map (
        key:
        ''restrict,from="10.20.0.2",command="${lib.getExe pkgs.rrsync} -wo /var/backup/dn-server" ${key}''
      ) [ dnServerBackupKey ];

      # Refreshes the archive stats that dn-server's Prometheus scrapes over
      # wg0 (job "backup"). Same shape as dn-gcp's backup-receiver.nix.
      receiverStatusScript = pkgs.writeShellApplication {
        name = "backup-receiver-status";
        runtimeInputs = [
          pkgs.coreutils
          pkgs.findutils
        ];
        text = ''
          dir=/var/backup/dn-server
          if [ ! -d "$dir" ]; then
            echo "no backup dir: $dir" >&2
            exit 1
          fi
          now=$(date +%s)
          newest=$(find "$dir" -maxdepth 1 -name '*.tar.age' -printf '%T@\n' \
            | sort -rn | head -n1 | cut -d. -f1)
          # Empty when the receiver has no archives yet.
          [ -n "$newest" ] || newest=0
          count=$(find "$dir" -maxdepth 1 -name '*.tar.age' | wc -l)
          total=$(du -sb "$dir" | cut -f1)
          printf 'backup_newest_timestamp_seconds %s\nbackup_archive_count %s\nbackup_total_bytes %s\nbackup_status_last_run_timestamp_seconds %s\n' \
            "$newest" "$count" "$total" "$now" \
            > /var/lib/prometheus-node-exporter-textfiles/backup.prom
        '';
      };
    in
    {
      users.groups.backup = { };

      users.users.backup = {
        isSystemUser = true;
        group = "backup";
        home = "/var/backup/dn-server";
        createHome = true;
        homeMode = "0700";
        # sshd runs the forced command through the login shell.
        shell = pkgs.bashInteractive;
        openssh.authorizedKeys.keys = lib.optionals (
          !lib.hasInfix "PLACEHOLDER" dnServerBackupKey
        ) authorizedKeys;
      };

      # Additive: modules/networking/ssh-server.nix allows the normal user and
      # this list is merged in, so danny stays.
      services.openssh.settings.AllowUsers = [ "backup" ];

      systemd.services.backup-receiver-prune = {
        description = "Delete dn-server backups older than 30 days";
        serviceConfig = {
          Type = "oneshot";
          ExecStart = "${pkgs.findutils}/bin/find /var/backup/dn-server -maxdepth 1 -name '*.tar.age' -type f -mtime +30 -delete";
        };
      };

      # This exporter exists only to serve the textfile the timer below
      # refreshes: every default collector is off, so RSS stays ~10MB.
      services.prometheus.exporters.node = {
        enable = true;
        port = 9000;
        extraFlags = [
          "--collector.disable-defaults"
          "--collector.textfile"
          "--collector.textfile.directory=/var/lib/prometheus-node-exporter-textfiles"
        ];
      };

      # dn-server scrapes this over the WireGuard link; everything else stays
      # default-dropped.
      networking.firewall.interfaces.wg0.allowedTCPPorts = [ 9000 ];

      systemd.tmpfiles.rules = [
        "d /var/lib/prometheus-node-exporter-textfiles 0755 root root -"
      ];

      systemd.services.backup-receiver-status = {
        description = "Refresh the backup archive stats for node_exporter";
        serviceConfig = {
          Type = "oneshot";
          ExecStart = lib.getExe receiverStatusScript;
        };
      };

      systemd.timers.backup-receiver-status = {
        enable = true;
        description = "Hourly refresh of the backup archive stats";
        timerConfig = {
          OnCalendar = "hourly";
          Persistent = true;
          Unit = "backup-receiver-status.service";
        };
        wantedBy = [ "timers.target" ];
      };

      systemd.timers.backup-receiver-prune = {
        enable = true;
        description = "Delete dn-server backups older than 30 days";
        timerConfig = {
          OnCalendar = "*-*-* 04:15:00";
          Persistent = true;
          Unit = "backup-receiver-prune.service";
        };
        wantedBy = [ "timers.target" ];
      };
    };
}
