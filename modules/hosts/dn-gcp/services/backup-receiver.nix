{
  configurations.nixos.dn-gcp.module =
    {
      lib,
      pkgs,
      ...
    }:
    let
      # dn-server's offsite public key — the same keypair that already pushes
      # to dn-cc (modules/hosts/dn-cc/services/backup-receiver.nix). One key,
      # two receivers: the private half never leaves dn-server.
      dnServerBackupKey = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAILkh98VrD6dACXoHgp0PF7Vn7bBTEbS6yOA1g6vQE2Aa backup@dn-server";

      # dn-server reaches this box over wg0, so the connection arrives from its
      # wg0 hub address (10.30.0.1), not from any public IP.
      authorizedKeys = map (
        key:
        ''restrict,from="10.30.0.1",command="${lib.getExe pkgs.rrsync} -wo /var/backup/dn-server" ${key}''
      ) [ dnServerBackupKey ];

      # Refreshes the archive stats that dn-server's Prometheus scrapes over
      # wg0 (job "backup"). Same shape as dn-cc's backup-receiver.nix.
      # --collector.disable-defaults keeps this e2-micro's exporter at ~10MB
      # RSS (measured 28MB with defaults on dn-server) — it only serves the
      # textfile the timer below refreshes.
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

      # NOTE: `AllowUsers` is NOT set here. dn-gcp forces it in access.nix with
      # `lib.mkForce [ "danny" "root" ]` (a recovery channel), and a non-forced
      # `AllowUsers = [ "backup" ]` here would be silently overridden. The list
      # in access.nix therefore already includes "backup".

      # This exporter exists only to serve the textfile the timer below
      # refreshes: every default collector is off.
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

      systemd.services.backup-receiver-prune = {
        description = "Delete dn-server backups older than 30 days";
        serviceConfig = {
          Type = "oneshot";
          ExecStart = "${pkgs.findutils}/bin/find /var/backup/dn-server -maxdepth 1 -name '*.tar.age' -type f -mtime +30 -delete";
        };
      };

      systemd.timers.backup-receiver-prune = {
        enable = true;
        description = "Delete dn-server backups older than 30 days";
        timerConfig = {
          # dn-server lands the archive at 03:30; give the rsync a margin.
          OnCalendar = "*-*-* 04:30:00";
          Persistent = true;
          Unit = "backup-receiver-prune.service";
        };
        wantedBy = [ "timers.target" ];
      };
    };
}
