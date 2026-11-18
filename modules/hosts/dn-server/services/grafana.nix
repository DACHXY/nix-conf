{ config, self, ... }:
let
  inherit (self.lib.grafana) mkDashboard;
  inherit (config.flake.public.config) domain;
  inherit (config.flake.public.config.services) oidc mailserver prometheus;
  inherit (config.flake.public.config.services.grafana) hostname endpoint;

  smtpHost = mailserver.hostname;
  email = "grafana@${domain}";
in
{
  configurations.nixos.dn-server.module =
    { pkgs, ... }@nixosArgs:
    let
      datasourceTemplate = [
        {
          current = {
            text = "Prometheus";
            value = "prometheus-dn-server";
          };
          label = "DS_PROMETHEUS";
          name = "DS_PROMETHEUS";
          options = [ ];
          query = "prometheus";
          refresh = 1;
          regex = "";
          type = "datasource";
        }
      ];

      pdnsRecursorSrc = pkgs.fetchurl {
        name = "pdns-recursor-grafana-dashboard.json";
        url = "https://grafana.com/api/dashboards/20448/revisions/3/download";
        sha256 = "sha256-8lgo+A3dnFLanhGJWCKAo/iPYSMiove17xvMolgq9nI=";
      };

      pdnsRecursorDashboard = mkDashboard {
        inherit pkgs;
        name = "pdns-recursor";
        src = "${pdnsRecursorSrc}";
        templateList = datasourceTemplate;
        conf = {
          dontUnpack = true;
        };
      };

      stalwartSpamDashboard = pkgs.writeTextDir "stalwart-spam.json" (
        builtins.toJSON (
          import ./_grafana/stalwart-spam.nix {
            lokiUid = "loki-dn-server";
            promUid = "prometheus-dn-server";
          }
        )
      );

      # Both Stalwart dashboards (stable uids: stalwart-spam, stalwart-account)
      # are seeded from git by the "Stalwart" file provider below.
      stalwartAccountDashboard = pkgs.writeTextDir "stalwart-account.json" (
        builtins.toJSON (
          import ./_grafana/stalwart-account.nix {
            lokiUid = "loki-dn-server";
          }
        )
      );

      # Flat directory, one JSON per dashboard, so the provider can load both.
      stalwartDashboards = pkgs.linkFarm "stalwart-dashboards" [
        {
          name = "stalwart-spam.json";
          path = "${stalwartSpamDashboard}/stalwart-spam.json";
        }
        {
          name = "stalwart-account.json";
          path = "${stalwartAccountDashboard}/stalwart-account.json";
        }
      ];

      backupDashboard = pkgs.writeTextDir "backups.json" (
        builtins.toJSON (
          import ./_grafana/backup.nix {
            promUid = "prometheus-dn-server";
          }
        )
      );
    in
    {
      sops.secrets = {
        "grafana/password" = {
          mode = "0660";
          owner = "grafana";
          group = "grafana";
        };
        "grafana/client_secret" = {
          mode = "0660";
          owner = "grafana";
          group = "grafana";
        };
      };

      services.postgresql = {
        ensureDatabases = [ "grafana" ];
        ensureUsers = [
          {
            name = "grafana";
            ensureDBOwnership = true;
          }
        ];
      };

      services.grafana = {
        enable = true;
        settings = {
          server = {
            http_addr = "127.0.0.1";
            http_port = 31003;
            root_url = endpoint;
            domain = hostname;
          };
          smtp = {
            enabled = true;
            user = "grafana";
            password = "$__file{${nixosArgs.config.sops.secrets."grafana/password".path}}";
            host = smtpHost;
            from_address = email;
            cert_file = nixosArgs.config.security.pki.caBundle;
          };
          security = {
            admin_email = email;
            admin_password = "$__file{${nixosArgs.config.sops.secrets."grafana/password".path}}";
            secret_key = "$__file{${nixosArgs.config.sops.secrets."grafana/password".path}}";
          };
          database = {
            type = "postgres";
            user = "grafana";
            name = "grafana";
            host = "/var/run/postgresql";
          };
          "auth.generic_oauth" =
            let
              OIDCBaseUrl = "${oidc.issuer}/protocol/openid-connect";
            in
            {
              enabled = true;
              allow_sign_up = true;
              client_id = "grafana";
              client_secret = "$__file{${nixosArgs.config.sops.secrets."grafana/client_secret".path}}";
              scopes = "openid email profile offline_access roles";
              email_attribute_path = "email";
              login_attribute_path = "username";
              name_attribute_path = "username";
              auth_url = "${OIDCBaseUrl}/auth";
              token_url = "${OIDCBaseUrl}/token";
              api_url = "${OIDCBaseUrl}/userinfo";
              role_attribute_path = "contains(roles[*], 'admin') && 'Admin' || contains(roles[*], 'editor') && 'Editor' || 'Viewer'";
            };
        };

        provision.datasources.settings = {
          prune = true;
          datasources = [
            {
              uid = "prometheus-dn-server";
              name = "Prometheus";
              url = prometheus.endpoint;
              type = "prometheus";
            }
          ];
        };
        # Only the PDNS dashboard stays file-provisioned. The Stalwart spam
        # dashboard is deliberately NOT provisioned: Grafana.s file provider
        # re-imports its file every poll, which silently reverted API/UI edits
        # (the dashboard id even changed and its version reset to 1).
        # `stalwartSpamDashboard` below still holds the seed JSON, so re-adding
        # a provider entry here and rebuilding re-seeds a fresh Grafana.
        provision.dashboards.settings.providers = [
          {
            name = "PDNSRecursor";
            type = "file";
            options.path = "${pdnsRecursorDashboard}";
          }
          {
            # Seeded from git, but still editable in the UI: allowUiUpdates
            # makes Grafana keep UI edits in its database and only re-apply a
            # file when that file's content actually changes (the behaviour
            # we want, unlike the read-only default that lost earlier edits).
            name = "Stalwart";
            type = "file";
            disableDeletion = false;
            updateIntervalSeconds = 60;
            allowUiUpdates = true;
            options.path = "${stalwartDashboards}";
          }
          {
            name = "Backups";
            type = "file";
            disableDeletion = false;
            updateIntervalSeconds = 60;
            allowUiUpdates = true;
            options.path = "${backupDashboard}";
          }
        ];
      };

      # Both seeds are built so a broken dashboard expression fails eval/build
      # instead of sitting unnoticed in git. The same directory is written to
      # the Grafana file provider above, so a rebuild alone makes them appear;
      # pull the raw JSON out with
      #   nix build .#nixosConfigurations.dn-server.config.system.build.stalwartDashboards
      system.build.stalwartDashboards = stalwartDashboards;

      services.nginx.virtualHosts."${hostname}" = {
        forceSSL = true;
        useACMEHost = domain;

        locations."/" = {
          proxyPass = "http://127.0.0.1:${toString nixosArgs.config.services.grafana.settings.server.http_port}";
          proxyWebsockets = true;
          recommendedProxySettings = true;
        };
      };
    };
}
