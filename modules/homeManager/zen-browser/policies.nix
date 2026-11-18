{
  config,
  inputs,
  self,
  ...
}:
let
  inherit (config.flake.public.config.ca) csrootca;
in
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
      inherit (pkgs.stdenv.hostPlatform) isDarwin;
      inherit (lib) optionalAttrs;
    in
    {
      programs.zen-browser.policies = {
        AutofillAddressEnabled = true;
        AutofillCreditCardEnabled = false;
        DisableAppUpdate = true;
        DisableFeedbackCommands = true;
        DisableFirefoxStudies = true;
        DisablePocket = true;
        DisableTelemetry = true;
        DontCheckDefaultBrowser = true;
        NoDefaultBookmarks = true;
        OfferToSaveLogins = false;
        Certificates = {
          Install = [
            csrootca
          ];
        };
        EnableTrackingProtection = {
          Value = true;
          Locked = true;
          Cryptomining = true;
          Fingerprinting = true;
        };
        SanitizeOnShutdown = {
          FormData = true;
          Cache = true;
        };

        Preferences = {
          "browser.aboutConfig.showWarning" = false;
          "media.videocontrols.picture-in-picture.video-toggle.enabled" = true;
          "browser.shell.checkDefaultBrowser" = false;
          "browser.shell.didSkipDefaultBrowserCheckOnFirstRun" = true;
          "browser.tabs.allow_transparent_browser" = true;
          "toolkit.legacyUserProfileCustomizations.stylesheets" = true;
          "font.language.group" = "zh-TW";
          "network.http.http3.enabled" = true;
          "network.socket.ip_addr_any.disabled" = true; # disallow bind to 0.0.0.0
          "sidebar.expandOnHover" = false;
          "browser.ctrlTab.sortByRecentlyUsed" = true;
          "browser.tabs.insertAfterCurrent" = true;
          "signon.rememberSignons" = false;
          "extensions.formautofill.creditCards.enabled" = false;
        }
        // (optionalAttrs (!isDarwin) {
          "font.name.sans-serif.ja" = "Noto Sans CJK JP";
          "font.name.sans-serif.zh-TW" = "PingFang TC";
          "font.name.serif.ja" = "Noto Serif CJK JP";
          "font.name.serif.zh-TW" = "Noto Serif CJK TC";
          "font.name.monospace.zh-TW" = "Noto Sans Mono CJK TC";
          "font.name.monospace.ja" = "Noto Sans Mono CJK JP";
          "font.name.monospace.x-western" = "CaskaydiaCove Nerd Font Mono";
        });

        ExtensionSettings =
          let
            mkExtensionSettings = builtins.mapAttrs (
              _: pluginId: {
                install_url = "https://addons.mozilla.org/firefox/downloads/latest/${pluginId}/latest.xpi";
                installation_mode = "force_installed";
              }
            );
          in
          (mkExtensionSettings {
            "{446900e4-71c2-419f-a6a7-df9c091e268b}" = "bitwarden-password-manager";
            "{4f391a9e-8717-4ba6-a5b1-488a34931fcb}" = "bonjourr-startpage";
            "addon@darkreader.org" = "darkreader";
            "firefox@ghostery.com" = "ghostery";
            "{7a7a4a92-a2a0-41d1-9fd7-1e92480d612d}" = "styl-us";
            "firefox@tampermonkey.net" = "tampermonkey";
            "user-agent-switcher@ninetailed.ninja" = "uaswitcher";
            "{d7742d87-e61d-4b78-b8a1-b469842139fa}" = "vimium-ff";
            "{91aa3897-2634-4a8a-9092-279db23a7689}" = "zen-internet";
            "tether" = "tether@tether.com";
          })
          // {
            "moz-addon-prod@7tv.app" = {
              install_url = "https://extension.7tv.gg/v3.1.13/ext.xpi";
              installation_mode = "force_installed";
            };
          };
      };
    };
}
