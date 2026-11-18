{ ... }:
{
  flake.modules.darwin.security =
    { pkgs, ... }:
    {
      # Touch ID (and Apple Watch) for sudo, plus pam-reattach so it also
      # works inside tmux/screen sessions (e.g. Ghostty + tmux).
      security.pam.services.sudo_local = {
        touchIdAuth = true;
        reattach = true;
      };

      # age-plugin-se: the Secure Enclave identity in
      # ~/.config/sops/age/keys.txt, so `sops edit` asks for Touch ID
      # instead of the PicoKey. sops finds the plugin on $PATH, so it has
      # to be installed here.
      environment.systemPackages = [ pkgs.age-plugin-se ];
    };
}
