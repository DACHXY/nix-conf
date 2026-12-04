{ ... }:
let
  # The left monitor (DELL U2724DE, DP-1 here) is shared with dn-notebook over
  # USB-C; the right one (U2422HE) always belongs to dn-cscc.
  # `monitor-swap mac|cscc|toggle` hands the shared monitor over:
  #   - DDC/CI input select (VCP 0x60) via ddcutil;
  #   - kanshi profile dn-cscc / dn-cscc-mac (kanshi.nix) turns DP-1 on/off,
  #     so niri/umbriel move windows to HDMI-A-1 instead of leaving them on a
  #     screen that shows the Mac.
  # The Mac side is left alone (it keeps the display while dn-cscc has it).
  # lan-mouse (networking/lan-mouse.nix) needs no change: the Mac is left of
  # dn-cscc in both modes.
  monitorModel = "DELL U2724DE";
  # MCCS input codes. Verify with `ddcutil --model "DELL U2724DE" capabilities`
  # (Feature 60) after the first deploy.
  inputDP = "0x0f";
  inputUSBC = "0x19"; # shown by ddcutil as "Unrecognized value" (Dell USB-C)
in
{
  configurations.nixos.dn-cscc.module =
    { config, pkgs, ... }:
    let
      inherit (config.networking) hostName;
      monitorSwap = pkgs.writeShellApplication {
        name = "monitor-swap";
        runtimeInputs = with pkgs; [
          coreutils
          gawk
          gnugrep
          ddcutil
          kanshi
          libnotify
          wlr-randr
        ];
        text = ''
          # Keybinds and bar buttons inherit the session env; from a plain
          # shell (e.g. over ssh) pick the wayland display whose kanshi is alive.
          if [ -z "''${WAYLAND_DISPLAY:-}" ]; then
            for sock in "$XDG_RUNTIME_DIR"/wayland-[0-9]*; do
              case "$sock" in *.lock) continue ;; esac
              if WAYLAND_DISPLAY="$(basename "$sock")" timeout 2 kanshictl status >/dev/null 2>&1; then
                WAYLAND_DISPLAY="$(basename "$sock")"
                export WAYLAND_DISPLAY
                break
              fi
            done
          fi

          kanshi() { kanshictl "$@"; }

          enabled() {
            wlr-randr 2>/dev/null | awk -v o="$1" '/^[^ ]/{cur=$1} cur==o && /Enabled:/{print $2}' | grep -qx yes
          }

          notify() {
            echo "monitor-swap: $*" >&2
            if [ -n "''${WAYLAND_DISPLAY:-}" ]; then
              notify-send -a monitor-swap "Monitor swap" "$*" || true
            fi
          }

          input() {
            ddcutil --model "${monitorModel}" setvcp 60 "$1" \
              || notify "DDC input switch failed; switch the monitor input by hand"
          }

          current() {
            if kanshi status 2>/dev/null | grep -q "Current profile: ${hostName}-mac"; then
              echo mac
            else
              echo cscc
            fi
          }

          to_mac() {
            input ${inputUSBC}
            kanshi switch ${hostName}-mac
          }

          to_cscc() {
            # DP-1 is still disabled, so this goes over the inactive input's
            # DDC line; Dell monitors normally accept it.
            input ${inputDP}
            # Right after the input switch the DP link isn't up yet and the
            # compositor silently skips enabling DP-1 while kanshi reports
            # success, so re-apply until it is really on.
            kanshi switch ${hostName} || true
            for _ in $(seq 15); do
              sleep 1
              if enabled DP-1; then return 0; fi
              wlr-randr --output DP-1 --on || true
            done
            notify "DP-1 did not come back on; run: monitor-swap cscc"
            return 1
          }

          case "''${1:-toggle}" in
            mac) to_mac ;;
            cscc) to_cscc ;;
            toggle) if [ "$(current)" = mac ]; then to_cscc; else to_mac; fi ;;
            status) current ;;
            *)
              echo "usage: monitor-swap {mac|cscc|toggle|status}" >&2
              exit 2
              ;;
          esac
        '';
      };
    in
    {
      hardware.i2c.enable = true;
      users.users.${config.my.user.name}.extraGroups = [ config.hardware.i2c.group ];

      environment.systemPackages = [
        pkgs.ddcutil
        monitorSwap
      ];

      home-manager.users.${config.my.user.name} =
        { config, ... }:
        let
          inherit (config.wm.keybinds) mod separator;

          # `desk` = monitor + KVM together. Going to the Mac unlocks the
          # lan-mouse key first (kvm, networking/lan-mouse.nix) and only swaps
          # the monitor once that worked; coming back drops the KVM and
          # returns the monitor. The lock-screen hook stays `kvm off` only, so
          # locking dn-cscc doesn't take the monitor away from the Mac.
          desk = pkgs.writeShellApplication {
            name = "desk";
            text = ''
              to_mac() {
                # kvm on needs a tty for the PicoKey PIN prompt.
                if [ ! -t 0 ]; then
                  exec ${config.wm.app.terminal.run} sh -c 'desk mac || { echo; read -r -p "Press Enter to close" _; }'
                fi
                kvm on
                monitor-swap mac
              }

              to_cscc() {
                kvm off
                monitor-swap cscc
              }

              case "''${1:-toggle}" in
                mac) to_mac ;;
                cscc) to_cscc ;;
                toggle) if [ "$(monitor-swap status)" = mac ]; then to_cscc; else to_mac; fi ;;
                *)
                  echo "usage: desk {mac|cscc|toggle}" >&2
                  exit 2
                  ;;
              esac
            '';
          };
        in
        {
          home.packages = [ desk ];

          wm.keybinds.spawn."${mod}${separator}CTRL${separator}O" = "desk toggle";

          # Bar button: left = monitor + KVM together (desk), right / middle =
          # monitor only (to the Mac / back to dn-cscc).
          programs.noctalia.settings = {
            bar.default.end = [ "monitor_swap" ];
            widget.monitor_swap = {
              type = "custom_button";
              glyph = "device-desktop";
              tooltip = "Left: monitor + KVM ⇄ Mac · Right: monitor → Mac · Middle: monitor → dn-cscc";
              actions = {
                left = "exec desk toggle";
                right = "exec monitor-swap mac";
                middle = "exec monitor-swap cscc";
              };
            };
          };
        };
    };
}
