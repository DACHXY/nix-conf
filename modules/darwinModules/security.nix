{ ... }:
{
  flake.modules.darwin.security =
    { config, ... }:
    {
      # Touch ID (and Apple Watch) for sudo, plus pam-reattach so it also
      # works inside tmux/screen sessions (e.g. Ghostty + tmux).
      security.pam.services.sudo_local = {
        touchIdAuth = true;
        reattach = true;
      };

      # On macOS sops looks for its age identities in
      # ~/Library/Application Support/sops/age/keys.txt, not ~/.config.
      # Point it at the XDG copy, which holds the Secure Enclave (Touch ID)
      # identity from age-plugin-se (installed in modules/nix/nix-sops.nix).
      home-manager.users.${config.my.user.name} =
        { config, ... }:
        {
          home.file."Library/Application Support/sops/age/keys.txt".source =
            config.lib.file.mkOutOfStoreSymlink "${config.xdg.configHome}/sops/age/keys.txt";
        };
    };
}
