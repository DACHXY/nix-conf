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

      username = osConfig.my.user.name;
      profileName = "${capitalize username}_Profile";
    in
    {
      programs.zen-browser.profiles."${profileName}".search = {
        default = "google";
        force = true;
        privateDefault = "ddg";
      };
    };
}
