# Backup status across the fleet, from the node_exporter textfiles only:
#   - dn-server writes its .prom as ExecStartPost of backup-encrypted
#     (services/backup.nix), scraped via the master-server job.
#   - dn-cc and dn-gcp write theirs hourly via backup-receiver-status
#     (their services/backup-receiver.nix), scraped via the "backup" job.
#
# All facts are raw timestamps/counts/bytes; every "age" is computed here in
# PromQL with time() - ..., so a dead writer or a dead exporter shows up as
# a growing age (or "No data") instead of a frozen green panel.
{ promUid }:
let
  ds = {
    type = "prometheus";
    uid = promUid;
  };

  instant = refId: expr: { inherit refId expr; };

  # Age = time() - stored timestamp. Red at 26h: the pipeline is daily with
  # an hour of margin (dumps 03:00, archive 03:30, prune 04:15/04:30).
  ageExpr = metric: ''time() - max by (machine) (${metric}{machine=~"$machine"})'';

  thresholds = redAt: {
    mode = "absolute";
    steps = [
      {
        color = "green";
        value = null;
      }
      {
        color = "red";
        value = redAt;
      }
    ];
  };

  stat =
    {
      id,
      title,
      x,
      y,
      w,
      expr,
      unit,
      redAt,
      mappings ? [ ],
    }:
    {
      inherit id title;
      type = "stat";
      gridPos = {
        inherit x y w;
        h = 4;
      };
      datasource = ds;
      targets = [ (instant "A" expr) ];
      options = {
        reduceOptions = {
          values = false;
          calcs = [ "lastNotNull" ];
          fields = "";
        };
        colorMode = "background";
        graphMode = "none";
        textMode = "auto";
      };
      fieldConfig = {
        defaults = {
          inherit unit mappings;
          thresholds = thresholds redAt;
        };
        overrides = [ ];
      };
    };
in
{
  uid = "backups";
  title = "Backups";
  tags = [ "backup" ];
  timezone = "browser";
  refresh = "5m";
  schemaVersion = 39;
  time = {
    from = "now-7d";
    to = "now";
  };

  templating.list = [
    {
      name = "machine";
      label = "Machine";
      type = "query";
      datasource = ds;
      definition = ''label_values(backup_archive_count, machine)'';
      query = {
        query = ''label_values(backup_archive_count, machine)'';
        refId = "StandardVariableQuery";
      };
      refresh = 1;
      includeAll = true;
      multi = true;
      allValue = ".*";
      current = {
        selected = true;
        text = [ "All" ];
        value = [ "$__all" ];
      };
    }
  ];

  panels = [
    (stat {
      id = 1;
      title = "Newest archive age";
      x = 0;
      y = 0;
      w = 6;
      expr = ageExpr "backup_newest_timestamp_seconds";
      unit = "s";
      redAt = 93600; # 26h
    })
    (stat {
      id = 2;
      title = "Last success (dn-server)";
      x = 6;
      y = 0;
      w = 6;
      expr = ''time() - backup_last_success_timestamp_seconds'';
      unit = "s";
      redAt = 93600; # 26h
    })
    (stat {
      id = 3;
      title = "exFAT disk (dn-server)";
      x = 12;
      y = 0;
      w = 6;
      expr = "backup_exfat_mounted";
      unit = "none";
      redAt = 1;
      mappings = [
        {
          type = "value";
          options = {
            "0" = {
              color = "red";
              index = 1;
              text = "not mounted";
            };
            "1" = {
              color = "green";
              index = 0;
              text = "mounted";
            };
          };
        }
      ];
    })
    (stat {
      id = 4;
      title = "Status script freshness";
      x = 18;
      y = 0;
      w = 6;
      expr = ageExpr "backup_status_last_run_timestamp_seconds";
      unit = "s";
      # Receivers refresh hourly, dn-server daily: red only after 2 days.
      redAt = 172800;
    })
    (stat {
      id = 5;
      title = "Archives per machine";
      x = 0;
      y = 4;
      w = 8;
      expr = ''max by (machine) (backup_archive_count{machine=~"$machine"})'';
      unit = "none";
      redAt = 100000; # effectively never red
    })
    (stat {
      id = 6;
      title = "Archive bytes per machine";
      x = 8;
      y = 4;
      w = 8;
      expr = ''max by (machine) (backup_total_bytes{machine=~"$machine"})'';
      unit = "bytes";
      redAt = 1000000000000; # effectively never red
    })
    {
      id = 7;
      title = "Newest archive age history";
      type = "timeseries";
      gridPos = {
        x = 0;
        y = 8;
        w = 24;
        h = 8;
      };
      datasource = ds;
      targets = [
        (instant "A" (ageExpr "backup_newest_timestamp_seconds"))
      ];
      fieldConfig = {
        defaults = {
          unit = "s";
          custom = {
            drawStyle = "line";
            lineWidth = 1;
            fillOpacity = 0;
            showPoints = "never";
            spanNulls = true;
          };
        };
        overrides = [ ];
      };
      options = {
        legend = {
          showLegend = true;
          displayMode = "list";
          placement = "bottom";
        };
        tooltip = {
          mode = "multi";
          sort = "desc";
        };
      };
    }
    {
      id = 8;
      title = "How to read this";
      type = "text";
      gridPos = {
        x = 0;
        y = 16;
        w = 24;
        h = 6;
      };
      options = {
        mode = "markdown";
        content = ''
          **Sources** — node_exporter textfiles, one `.prom` per host:

          * dn-server: written by `backup-encrypted` ExecStartPost (daily 03:30). Its scrape job is `master-server`.
          * dn-cc / dn-gcp: written hourly by `backup-receiver-status`; scraped via job `backup` over WireGuard.

          * **Newest archive age** red at 26h = one daily cycle plus margin.
          * **Status script freshness** red at 48h = the status writer itself is dead, so every other number here may be stale.
          * A missing machine = its exporter or the WireGuard path is down; the panel shows "No data" rather than a frozen value.
          * `Archives` are retained dailies: dn-server keeps 14, receivers keep 30.
        '';
      };
    }
  ];
}
