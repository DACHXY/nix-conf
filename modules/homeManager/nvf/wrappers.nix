{ inputs, config, ... }:
{
  flake.modules.nixos.nvf = nixosArgs: {
    home-manager.users.${nixosArgs.config.my.user.name}.imports = [
      config.flake.modules.homeManager.nvf
    ];
  };

  flake.modules.darwin.nvf = darwinArgs: {
    home-manager.users.${darwinArgs.config.my.user.name}.imports = [
      config.flake.modules.homeManager.nvf
    ];
  };
}
