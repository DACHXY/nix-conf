{
  # `xo` opens a file/URL on the live desktop session from a headless SSH
  # login, which has no DISPLAY/WAYLAND_DISPLAY (X11Forwarding is off, so
  # `ssh -X` cannot help). The compositor socket is found by probing; see the
  # script for the D-Bus gotcha.
  flake.modules.nixos.gui =
    { config, pkgs, ... }:
    let
      xo = pkgs.writeShellApplication {
        name = "xo";
        runtimeInputs = with pkgs; [
          xdg-utils
          wl-clipboard
        ];
        text = ''
          uid="$(id -u)"
          runtime="''${XDG_RUNTIME_DIR:-/run/user/$uid}"

          for sock in "$runtime"/wayland-[0-9]*; do
            [ -S "$sock" ] || continue
            name="''${sock##*/}"
            # a stale socket accepts the connect syscall and is refused later,
            # so only a real protocol round-trip proves the compositor is live
            if err="$(WAYLAND_DISPLAY="$name" XDG_RUNTIME_DIR="$runtime" \
                wl-paste --list-types 2>&1 >/dev/null)"; then
              :
            else
              case "$err" in
                *"Failed to connect"*) continue ;;
              esac
            fi

            export XDG_RUNTIME_DIR="$runtime"
            export WAYLAND_DISPLAY="$name"
            # xdg-open exits 0 even when the application dies on startup, so
            # without the session bus it reports success and opens nothing.
            export DBUS_SESSION_BUS_ADDRESS="unix:path=$runtime/bus"
            exec xdg-open "$@"
          done

          echo "xo: no live Wayland session for uid $uid — are you on the desktop host?" >&2
          exit 1
        '';
      };
    in
    {
      home-manager.users.${config.my.user.name}.home.packages = [ xo ];
    };
}
