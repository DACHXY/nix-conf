{
  config,
  ...
}:
let
  inherit (config.flake.public.config) domain;
  inherit (config.flake.public.config.services) matrix mas stalwart;
  inherit (config.flake.public.config.machines) dn-server;
in
{
  configurations.nixos.dn-cc.module =
    {
      lib,
      pkgs,
      config,
      ...
    }:
    let
      inherit (builtins) fetchurl;
      inherit (lib)
        concatStringsSep
        mkForce
        mkAfter
        optionalString
        mkBefore
        ;

      serverRules = config.server-rules;
      matrixDomain = matrix.hostname;
      matrixAuthDomain = mas.hostname;

      # ==== Utils ==== #
      mkAllowedList = allowedList: concatStringsSep "\n" (map (v: "allow ${v};") allowedList);

      # ==== Cloudflare ==== #
      cloudflareCert = fetchurl {
        url = "https://developers.cloudflare.com/ssl/static/authenticated_origin_pull_ca.pem";
        sha256 = "sha256:0hxqszqfzsbmgksfm6k0gp0hsx9k1gqx24gakxqv0391wl6fsky1";
      };

      # ==== Cloudflare Proxy ==== #
      realIpsFromList = lib.strings.concatMapStringsSep "\n" (x: "set_real_ip_from  ${x};");
      fileToList = x: lib.strings.splitString "\n" (builtins.readFile x);
      cfipv4 = fileToList (
        pkgs.fetchurl {
          url = "https://www.cloudflare.com/ips-v4";
          sha256 = "0ywy9sg7spafi3gm9q5wb59lbiq0swvf0q3iazl0maq1pj1nsb7h";
        }
      );
      cfipv6 = fileToList (
        pkgs.fetchurl {
          url = "https://www.cloudflare.com/ips-v6";
          sha256 = "1ad09hijignj6zlqvdjxv7rjj8567z357zfavv201b9vx3ikk7cy";
        }
      );

      # ==== Allowed List ==== #
      accessAllowedVar = "$allow_access";
      ipAllowedVar = "$allow_ip";
      allowedCountries = serverRules.rule.default.allowed.countryCode;
      allowedIPv4 = serverRules.rule.default.allowed.ipv4;

      # ==== geoip ==== #
      geoAllowedVar = "$allowed_country";
      geoDBCountry = fetchurl {
        url = "https://nextcloud.dnywe.com/s/geodb/download";
        sha256 = "sha256:0ir3bmni7756zfma8xfr1bnbszsizaas4gs3sq4zd4qgjl3rhm66";
      };
      geoIpConfig = ''
        if (${geoAllowedVar} = 1) {
          set ${accessAllowedVar} 1;
        }
      '';

      # ==== Proxy Config ==== #
      locationProxyPass = {
        proxyWebsockets = true;
        proxyPass = "https://${dn-server.ip}";
        extraConfig = ''
          proxy_ssl_server_name on;
          limit_req zone=raw_limit burst=150 nodelay;
          limit_req_status 429;
        '';
      };

      mkProxyConfig =
        {
          limitGeo ? true,
          verifyClient ? true,
        }:
        {
          forceSSL = true;
          useACMEHost = domain;

          extraConfig = mkBefore ''
            # Must start defined: an unset variable is "", so the final
            # `= 0` check never fired and geo-limited vhosts let every
            # country through. Deny by default where the geo limit applies.
            set ${accessAllowedVar} ${if limitGeo then "0" else "1"};

            # fail2ban bans (services/fail2ban.nix); iptables can't see
            # clients behind Cloudflare.
            if ($f2b_banned) {
              return 403;
            }

            ${optionalString verifyClient ''
              ssl_client_certificate ${cloudflareCert};
              ssl_verify_client on;
            ''}

            ${optionalString limitGeo geoIpConfig}

            if ($http_user_agent ~* "GPTBot") {
              set ${accessAllowedVar} 0;
            }

            if ($http_user_agent ~* "bot") {
              set ${accessAllowedVar} 0;
            }

            if (${ipAllowedVar} = 1) {
              set ${accessAllowedVar} 1;
            }

            if (${accessAllowedVar} = 0) {
              return 403;
            }
          '';
        };
    in

    {
      networking.firewall.allowedTCPPorts = [
        80
        443
      ];

      users.users.nginx.extraGroups = [ "acme" ];

      services.nginx = {
        enable = true;
        additionalModules = with pkgs.nginxModules; [ geoip2 ];

        appendHttpConfig = ''
          geoip2 ${geoDBCountry} {
            auto_reload 5m;
            $geoip2_country_code country iso_code;
            $geoip2_country_name country names en;
          }

          map $geoip2_country_code ${geoAllowedVar} {
            default 0;
            ${concatStringsSep "\n" (map (c: "${c} 1;") allowedCountries)}
          }

          geo ${ipAllowedVar} {
            default 0;
            ${concatStringsSep "\n" (map (v: "${v} 1;") allowedIPv4)}
          }
        '';

        commonHttpConfig = ''
          log_format main '$remote_addr - $remote_user [$time_local] '
                              '"$host" "$request" "$geoip2_country_code" "$geoip2_country_name" $status $body_bytes_sent '
                              'upstream_status=$upstream_status '
                              'upstream_addr=$upstream_addr '
                              '"$http_referer" "$http_user_agent"';

          access_log /var/log/nginx/access.log main;

          # Cloudflare Proxy
          ${realIpsFromList cfipv4}
          ${realIpsFromList cfipv6}
          real_ip_header CF-Connecting-IP;
          real_ip_recursive on;

          limit_req_zone $binary_remote_addr zone=raw_limit:10m rate=100r/s;
        '';

        defaultListen = mkForce [
          { addr = "0.0.0.0"; }
        ];

        enableReload = true;
        clientMaxBodySize = "40M";
        mapHashMaxSize = 4096;
        recommendedGzipSettings = true;
        recommendedOptimisation = true;
        recommendedTlsSettings = true;
        recommendedProxySettings = true;

        virtualHosts = {
          # ==== Main Domain ==== #
          "${domain}" = {
            useACMEHost = domain;
            forceSSL = true;

            extraConfig = ''
              if ($f2b_banned) {
                return 403;
              }
            '';

            locations."/".extraConfig = ''
              return 404;
            '';

            # Matrix server
            locations."= /.well-known/matrix/server" = locationProxyPass;
            locations."= /.well-known/matrix/client" = locationProxyPass;
          };

          # Default
          "default-ssl" = {
            default = true;
            forceSSL = true;
            useACMEHost = domain;

            extraConfig = ''
              ${geoIpConfig}
            '';

            locations."/" = {
              return = "444";
            };
          };

          # Serves the pinned WebUI bundle on loopback for Application.resourceUrl.
          "stalwart-webui" = {
            listen = [
              {
                addr = "127.0.0.1";
                port = stalwart.webuiPort;
              }
            ];

            locations."= /webui.zip" = {
              alias = "${pkgs.stalwart-webui}/webui.zip";
            };
          };

          "nextcloud.${domain}" = (mkProxyConfig { }) // {
            locations."/" = locationProxyPass;
            locations."^~ /s/geodb" = locationProxyPass // {
              extraConfig = mkBefore ''
                ${mkAllowedList allowedIPv4}
                deny all;
              '';
            };
          };

          "login.${domain}" = (mkProxyConfig { }) // {
            locations."/" = locationProxyPass;
            locations."^~ /admin" = locationProxyPass // {
              extraConfig = mkBefore ''
                ${mkAllowedList allowedIPv4}
                deny all;
              '';
            };
          };

          "stalwart.${domain}" =
            let
              managePort = stalwart.managementPort;
            in
            (
              mkProxyConfig {
                limitGeo = true;
                verifyClient = false;
              }
              // {
                serverAliases = [
                  "autoconfig.${domain}"
                  "autodiscover.${domain}"
                ];

                locations."/.well-known/autoconfig/mail/config-v1.1.xml" = {
                  recommendedProxySettings = true;
                  proxyPass = "http://127.0.0.1:${toString managePort}";
                };

                locations."/mail/config-v1.1.xml" = {
                  recommendedProxySettings = true;
                  proxyPass = "http://127.0.0.1:${toString managePort}";
                };

                locations."/.well-known/jmap" = {
                  recommendedProxySettings = true;
                  proxyPass = "http://127.0.0.1:${toString managePort}";
                };

                locations."/" = {
                  recommendedProxySettings = true;
                  proxyPass = "http://127.0.0.1:${toString managePort}";
                  extraConfig = ''
                    ${mkAllowedList allowedIPv4}
                    deny all;
                  '';
                };
              }
            );

          # Stalwart's fqdn is mx2.<domain> (the submission hostname), and 1.0
          # advertises it as the OAuth issuer in /.well-known/oauth-*
          # authorization-server, so mail clients follow discovery here. Without
          # a vhost nginx drops the connection (default-ssl returns 444).
          # No geo/bot/IP filtering: clients authenticate from anywhere.
          "mx2.${domain}" =
            (mkProxyConfig {
              limitGeo = false;
              verifyClient = false;
            })
            // {
              locations."/" = {
                recommendedProxySettings = true;
                proxyPass = "http://127.0.0.1:${toString stalwart.managementPort}";
              };
            };

          # RFC 8461 requires this exact hostname; Stalwart (MtaSts object in
          # stalwart.nix) generates and serves the policy body itself.
          "mta-sts.${domain}" =
            (mkProxyConfig {
              limitGeo = false;
              verifyClient = false;
            })
            // {
              locations."/.well-known/mta-sts.txt" = {
                recommendedProxySettings = true;
                proxyPass = "http://127.0.0.1:${toString stalwart.managementPort}";
              };

              locations."/" = {
                return = "404";
              };
            };

          # ==== Exchange ActiveSync (z-push.nix) ==== #
          # Only reachable through Cloudflare (origin pull), and only from the
          # allowed countries / IPs like the other vhosts. Abroad, the phone
          # gets 403 and stops syncing until it is back.
          "eas.${domain}" = mkProxyConfig { };

          # ==== Matrix ===== #
          "${matrixDomain}" = (mkProxyConfig { limitGeo = false; }) // {
            locations."/" = locationProxyPass;
          };
          "${matrixAuthDomain}" = (mkProxyConfig { limitGeo = false; }) // {
            locations."/" = locationProxyPass;
            locations."^~ /livekit/sfu/" = locationProxyPass // {
              extraConfig = mkAfter ''
                proxy_send_timeout 120;
                proxy_read_timeout 120;
                proxy_buffering off;

                proxy_set_header Accept-Encoding gzip;
                proxy_set_header Upgrade $http_upgrade;
                proxy_set_header Connection "upgrade";
              '';
              priority = 400;
            };
          };

          # ==== Matrix Web client ==== #
          "element.${domain}" = (mkProxyConfig { }) // {
            locations."/" = locationProxyPass;
          };

          # ==== Netbird ==== #
          "netbird.${domain}" =
            (mkProxyConfig {
              limitGeo = true;
              verifyClient = false;
            })
            // {
              locations."/" = {
                proxyWebsockets = true;
                recommendedProxySettings = true;
                extraConfig = ''
                  proxy_pass http://${dn-server.ip};
                  proxy_set_header Host $host;
                '';
              };

              locations."/management.ManagementService/" = {
                extraConfig = ''
                  client_body_timeout 1d;
                  grpc_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
                  grpc_pass grpc://${dn-server.ip}:8011;
                  grpc_read_timeout 1d;
                  grpc_send_timeout 1d;
                  grpc_socket_keepalive on;
                '';
              };

              locations."/signalexchange.SignalExchange/" = {
                extraConfig = ''
                  client_body_timeout 1d;
                  grpc_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
                  grpc_pass grpc://${dn-server.ip}:8012;
                  grpc_read_timeout 1d;
                  grpc_send_timeout 1d;
                  grpc_socket_keepalive on;
                '';
              };
            };
        };
      };
    };
}
