{
  config,
  inputs,
  self,
  ...
}:
{
  flake.modules.homeManager.gui =
    {
      config,
      osConfig,
      pkgs,
      lib,
      ...
    }:
    let
      inherit (self.lib) capitalize;
      inherit (pkgs.stdenv.hostPlatform) system isDarwin;

      username = osConfig.my.user.name;
      profileName = "${capitalize username}_Profile";

      zenMcp = pkgs.writeShellApplication {
        name = "zen-mcp";
        runtimeInputs = lib.optionals (!isDarwin) [ pkgs.procps ];
        text = ''
          if pgrep -x zen >/dev/null 2>&1 || pgrep -x zen-twilight >/dev/null 2>&1; then
            echo "zen-mcp: Zen is already running; the debug flags only apply at startup." >&2
            echo "zen-mcp: quit Zen, then run zen-mcp again." >&2
            exit 1
          fi
          exec ${lib.getExe' config.programs.zen-browser.package "zen-twilight"} \
            --marionette --remote-debugging-port=9222 "$@"
        '';
      };
    in
    {
      imports = [
        inputs.zen-browser.homeModules.twilight
      ];

      home.packages = [ zenMcp ];

      programs.zen-browser = {
        enable = true;
        setAsDefaultBrowser = true;
        package = inputs.zen-browser.packages.${system}.twilight;

        languagePacks = [
          "en-US"
          "zh-Tw"
        ];

        profiles = {
          "${profileName}" = {
            isDefault = true;
            name = username;

            mods = [
              "642854b5-88b4-4c40-b256-e035532109df" # Transparent Zen
              "e122b5d9-d385-4bf8-9971-e137809097d0" # No Top Sites
              "f50841b2-5e4a-4534-985d-b7f7b96088c2" # No Highlight Split
            ];

            pins = {
              "Instagram" = {
                id = "9813885d-e361-420a-9018-dfaa1f2cbdb9";
                url = "https://www.instagram.com/direct/t";
                isEssential = true;
                position = 100;
              };
              "Youtube" = {
                id = "c4474b1d-462c-4362-8d79-a7f61f560bd8";
                url = "https://www.youtube.com";
                isEssential = true;
                position = 110;
              };
              "AniGamer" = {
                id = "e73966f0-4a8a-46ca-8200-6be859b6058a";
                url = "https://ani.gamer.com.tw";
                isEssential = true;
                position = 120;
              };
              "Github" = {
                id = "77d6c637-0fcd-456e-b7e6-f161325a2a91";
                url = "https://github.com";
                isEssential = true;
                position = 130;
              };
              "ChatGPT" = {
                id = "3703b7f4-b2c0-4b0e-98c1-f02aa2f7ec09";
                url = "https://chatgpt.com";
                isEssential = true;
                position = 140;
              };
              "Discord" = {
                id = "ff47d812-b089-4fa3-b1b0-ff8d7def5b63";
                url = "https://discord.com/app";
                isEssential = true;
                position = 150;
              };
              "nextcloud" = {
                id = "09f7ca95-9c82-46df-822a-47ffc8fa3eb0";
                url = "https://nextcloud.dnywe.com";
                position = 160;
              };
              "Home" = {
                id = "74bc74e7-fd42-4a44-a9ab-f1b85eef4bae";
                url = "https://www.dnywe.com";
                position = 170;
              };
              "Element" = {
                id = "ad60fc37-6ee7-4591-9760-f5f50a7c948f";
                url = "https://element.dnywe.com";
                position = 190;
              };
            };
            pinsForce = false;

            keyboardShortcuts = [
              # Unbind
              {
                id = "key_netmonitor";
                disabled = true;
              }
              # Binds
              {
                id = "zen-compact-mode-toggle";
                key = "e";
                modifiers = {
                  control = !isDarwin;
                  meta = isDarwin;
                  shift = true;
                };
              }
              # Workspaces
              {
                id = "zen-workspace-forward";
                key = "e";
                modifiers = {
                  control = !isDarwin;
                  meta = isDarwin;
                  alt = true;
                };
              }
              {
                id = "zen-workspace-backward";
                key = "q";
                modifiers = {
                  control = !isDarwin;
                  meta = isDarwin;
                  alt = true;
                };
              }
              # Pins
              {
                id = "key_selectTab1";
                key = "1";
                modifiers = {
                  alt = true;
                };
              }
              {
                id = "key_selectTab2";
                key = "2";
                modifiers = {
                  alt = true;
                };
              }
              {
                id = "key_selectTab3";
                key = "3";
                modifiers = {
                  alt = true;
                };
              }
              {
                id = "key_selectTab4";
                key = "q";
                modifiers = {
                  alt = true;
                };
              }
              {
                id = "key_selectTab5";
                key = "w";
                modifiers = {
                  alt = true;
                };
              }
              {
                id = "key_selectTab6";
                key = "e";
                modifiers = {
                  alt = true;
                };
              }
              {
                id = "key_selectTab7";
                key = "a";
                modifiers = {
                  alt = true;
                };
              }
              {
                id = "key_selectTab8";
                key = "s";
                modifiers = {
                  alt = true;
                };
              }
              {
                id = "key_selectLastTab";
                key = "d";
                modifiers = {
                  alt = true;
                };
              }
            ];
            settings = {
              "zen.workspaces.continue-where-left-off" = true;
              "zen.view.compact.should-enable-at-startup" = true;
              "zen.widget.linux.transparency" = true;
              "zen.view.compact.show-sidebar-and-toolbar-on-hover" = false;
              "zen.tabs.vertical.right-side" = true;
              "zen.urlbar.behavior" = "float";
              "zen.welcome-screen.seen" = true;
              "zen.tabs.show-newtab-vertical" = false;

              # Nebula
              "nebula-tab-loading-animation" = 0;
              "nebula-essentials-gray-icons" = false;
              "nebula-compact-mode-no-sidebar-bg" = true;
              "nebula-disable-container-styling" = true;

              "app.update.auto" = false;
              "app.normandy.first_run" = false;
              "middlemouse.paste" = false;
            };
          };
        };
      };
    };
}
