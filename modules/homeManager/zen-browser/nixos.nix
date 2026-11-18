{
  config,
  inputs,
  self,
  ...
}:
{
  flake.modules.nixos.gui =
    { config, ... }:
    {
      home-manager.users.${config.my.user.name} =
        {
          osConfig,
          config,
          pkgs,
          ...
        }:
        let
          inherit (self.lib) capitalize;
          username = osConfig.my.user.name;
          profileName = "${capitalize username}_Profile";

          # Same official icon as the darwin module, but as a PNG: the desktop
          # entry is `zen-twilight.desktop` with Icon=zen-twilight, so a file
          # in the user hicolor tree shadows the packaged icon by name.
          zenIcon = pkgs.fetchurl {
            name = "Zen-3D-Dark.png";
            url = "https://raw.githubusercontent.com/zen-browser/branding-archive/main/Official/PNG/Zen-3D-Dark.png";
            hash = "sha256-gUn0jJ6BcnDZwHmEgSeVw5an7m8WARwxgyXTf+uWPY8=";
          };
        in
        {
          xdg.dataFile."icons/hicolor/512x512/apps/zen-twilight.png".source = zenIcon;
          programs.zen-browser.profiles.${profileName} = {
            keyboardShortcuts = [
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
          };

          systemd.user.tmpfiles.rules = [
            ''
              L+ ${config.home.homeDirectory}/.zen - - - - ${config.home.homeDirectory}/.config/zen
            ''
          ];

          xdg.mimeApps =
            let
              value = "zen-twilight.desktop";
              associations = builtins.listToAttrs (
                map
                  (name: {
                    inherit name value;
                  })
                  [
                    "application/x-extension-shtml"
                    "application/x-extension-xhtml"
                    "application/x-extension-html"
                    "application/x-extension-xht"
                    "application/x-extension-htm"
                    "x-scheme-handler/unknown"
                    "x-scheme-handler/mailto"
                    "x-scheme-handler/chrome"
                    "x-scheme-handler/about"
                    "x-scheme-handler/https"
                    "x-scheme-handler/http"
                    "application/xhtml+xml"
                    "application/json"
                    "application/pdf"
                    "text/html"
                  ]
              );
            in
            {
              enable = true;
              associations.added = associations;
              defaultApplications = associations;
            };
        };
    };
}
