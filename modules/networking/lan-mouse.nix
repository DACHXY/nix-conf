{ lib, inputs, ... }:
let
  # lan-mouse from the pinned `nixpkgs-lan-mouse` input (see flake.nix): the
  # Mac's Accessibility grant is tied to the exact binary.
  lanMouseFor =
    pkgs:
    (import inputs.nixpkgs-lan-mouse {
      inherit (pkgs.stdenv.hostPlatform) system;
    }).lan-mouse;

  # Software KVM between dn-notebook (left) and dn-cscc (right): the pointer
  # crosses the shared screen edge and keyboard input follows it.
  #
  # Traffic goes over NetBird: dn-cscc's eno1 is closed (see its
  # firewall-ports.nix), but the NetBird client accepts everything on nb-wt0.
  # `ips` are the NetBird addresses, in case vnet.dn DNS isn't up yet.
  port = 4242;

  peers = {
    dn-notebook = {
      hostname = "notebook-dn.vnet.dn";
      ips = [ "100.104.173.164" ];
    };
    dn-cscc = {
      hostname = "cscc-dn.vnet.dn";
      ips = [ "100.104.150.125" ];
    };
  };

  # Each side only accepts connections from certificates listed here
  # (fingerprint = name of the peer). dn-notebook's cert lives at
  # ~/.config/lan-mouse/lan-mouse.pem; dn-cscc's is age-encrypted to the FIDO
  # keys and only decrypted by `kvm on` (see below).
  fingerprints = {
    "d3:04:78:a3:79:82:e6:ad:bd:a0:53:08:48:b3:7f:ec:12:19:89:f5:6f:38:b1:5a:22:af:7b:25:e8:6c:ea:01" =
      "dn-cscc";
    "02:52:78:33:32:d6:1d:c1:ae:82:71:cd:40:33:d6:cb:76:aa:66:1b:6b:01:e0:e5:ee:e5:24:db:4c:f4:12:36" =
      "dn-notebook";
  };

  settingsFor = self: position: peer: {
    inherit port;
    authorized_fingerprints = lib.filterAttrs (_: name: name != self) fingerprints;
    clients = [
      {
        inherit position port;
        inherit (peers.${peer}) hostname ips;
        activate_on_startup = true;
      }
    ];
  };

  hmModule =
    settings:
    { config, pkgs, ... }:
    let
      configFile = (pkgs.formats.toml { }).generate "lan-mouse.toml" settings;
    in
    lib.mkMerge [
      {
        home.packages = [ (lanMouseFor pkgs) ];
        xdg.configFile."lan-mouse/config.toml".source = configFile;
      }
      (lib.mkIf pkgs.stdenv.hostPlatform.isDarwin (
        let
          # macOS only lets .app bundles into Privacy & Security →
          # Accessibility / Input Monitoring, and checks the code that runs after
          # exec, so bundle the real binary (not nixpkgs' binary wrapper; the
          # daemon needs none of its GTK env). copyApps puts a real copy at a
          # stable path; re-grant the permissions after lan-mouse updates
          # (new cdhash).
          # The patch also turns media keys (volume, play/pause, next/prev,
          # brightness) into the system-defined events macOS expects.
          # dn-cscc's PC keyboard sends Win (evdev Meta) where a Mac has
          # Option and Alt where it has Command; the patch lets the Mac side
          # remap keys it receives, so only forwarded input is affected.
          # evdev codes: LeftAlt 56, RightAlt 100, LeftMeta 125, RightMeta 126,
          # RightShift 54; "fn" = the Mac fn/globe key.
          lanMouse = (lanMouseFor pkgs).overrideAttrs (old: {
            patches = (old.patches or [ ]) ++ [
              ../../patches/lan-mouse-macos-key-remap.patch
              # Recompute the screen edges from the current displays (the
              # display-change callback doesn't fire on lid close/open and
              # the old code never shrank the bounds), so the right edge
              # still leads to dn-cscc with the lid closed.
              ../../patches/lan-mouse-macos-display-bounds.patch
            ];
          });
          keyRemap = "56:125,100:126,125:56,126:100,54:fn"; # Alt <-> Win, RightShift -> fn

          infoPlist = pkgs.writeText "Info.plist" ''
            <?xml version="1.0" encoding="UTF-8"?>
            <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
            <plist version="1.0">
            <dict>
              <key>CFBundleIdentifier</key><string>de.feschber.LanMouse</string>
              <key>CFBundleName</key><string>Lan Mouse</string>
              <key>CFBundleExecutable</key><string>lan-mouse</string>
              <key>CFBundlePackageType</key><string>APPL</string>
              <key>CFBundleShortVersionString</key><string>${lanMouse.version}</string>
              <key>LSUIElement</key><true/>
            </dict>
            </plist>
          '';
          app = pkgs.runCommand "lan-mouse-app-${lanMouse.version}" { } ''
            app="$out/Applications/Lan Mouse.app"
            mkdir -p "$app/Contents/MacOS"
            cp ${lanMouse}/bin/.lan-mouse-wrapped "$app/Contents/MacOS/lan-mouse"
            cp ${infoPlist} "$app/Contents/Info.plist"
            /usr/bin/codesign --force --sign - "$app"
          '';
          appDir = "${config.home.homeDirectory}/${config.targets.darwin.copyApps.directory}";
          log = "${config.home.homeDirectory}/Library/Logs/lan-mouse.log";
        in
        {
          home.packages = [ app ];
          launchd.agents.lan-mouse = {
            enable = true;
            config = {
              ProgramArguments = [
                "${appDir}/Lan Mouse.app/Contents/MacOS/lan-mouse"
                "daemon"
              ];
              EnvironmentVariables = {
                LAN_MOUSE_KEY_REMAP = keyRemap;
                # reverse ("natural") scrolling for the forwarded wheel
                LAN_MOUSE_INVERT_SCROLL = "1";
                # A lone LeftShift (evdev 42) tap switches the input method,
                # like fcitx5 on Linux (pc/i18n.nix AltTriggerKeys): post
                # "Select the previous input source" = Option+Space (symbolic
                # hotkey 60; mac keycode 49, CGEventFlags 0x80000).
                LAN_MOUSE_TAP = "42:49:524288";
              };
              KeepAlive = true;
              RunAtLoad = true;
              StandardOutPath = log;
              StandardErrorPath = log;
            };
          };
        }
      ))
    ];
in
{
  # dn-cscc's half is gated by a FIDO key: its lan-mouse private key exists on
  # disk only age-encrypted to the PicoKey admin keys (.sops.yaml
  # admin_picokey / admin_fido_backup). `kvm on` decrypts it (PIN + touch)
  # into $XDG_RUNTIME_DIR (tmpfs) and starts the daemon, which loads the
  # cert before opening its IPC socket; once the socket exists the plaintext
  # is deleted. Without a decrypted cert the unit doesn't start, so it can't
  # silently generate a fresh unencrypted one. Locking the screen or logging
  # out runs `kvm off`.
  configurations.nixos.dn-cscc.module =
    { config, pkgs, ... }:
    {
      home-manager.users.${config.my.user.name}.imports = [
        (hmModule (settingsFor "dn-cscc" "left" "dn-notebook"))
        (
          { config, pkgs, ... }:
          let
            recipients = [
              "age1uc7rnxprh7372xrsmvg9qjgztd4tgrznymnw85ndkkvqtfmm24cqrme4er" # admin_picokey
              "age1re6fndpj0hntw3hp04wv48s0947lgxw5w2y9jmxazx763ux8qggs045u2n" # admin_fido_backup
            ];
            identity = "${config.xdg.configHome}/sops/age/keys.txt";
            encrypted = "${config.xdg.dataHome}/lan-mouse/lan-mouse.pem.age";
            plaintextLegacy = "${config.xdg.configHome}/lan-mouse/lan-mouse.pem";
            terminal = config.wm.app.terminal.run;

            kvm = pkgs.writeShellApplication {
              name = "kvm";
              runtimeInputs = with pkgs; [
                age
                age-plugin-fido2-hmac
                coreutils
                libnotify
                systemd
              ];
              text = ''
                dir="$XDG_RUNTIME_DIR/lan-mouse"
                pem="$dir/lan-mouse.pem"
                enc="${encrypted}"

                notify() {
                  echo "kvm: $*" >&2
                  notify-send -a lan-mouse "KVM" "$*" 2>/dev/null || true
                }
                active() { systemctl --user is-active --quiet lan-mouse; }

                on() {
                  if active; then notify "already on"; return; fi
                  [ -f "$enc" ] || { notify "no encrypted key at $enc; run: kvm setup"; exit 1; }
                  install -d -m 700 "$dir"
                  trap 'rm -f "$pem"' EXIT
                  echo "Unlock the lan-mouse key with your PicoKey (PIN + touch)…"
                  (umask 077; age -d -i "${identity}" -o "$pem" "$enc")
                  systemctl --user start lan-mouse
                  notify "on: mouse can cross to dn-notebook"
                }

                off() {
                  rm -f "$pem"
                  if active; then
                    systemctl --user stop lan-mouse
                    notify "off"
                  fi
                }

                # Keybinds / bar buttons have no tty for the PIN prompt; keep
                # the window open on failure so the error stays readable.
                on_in_terminal() {
                  exec ${terminal} sh -c 'kvm on || { echo; read -r -p "Press Enter to close" _; }'
                }

                # One-time: encrypt the plaintext key lan-mouse generated, then
                # remove it so only the encrypted copy is left.
                setup() {
                  src="''${1:-${plaintextLegacy}}"
                  [ -f "$src" ] || { echo "no key at $src" >&2; exit 1; }
                  if [ ! -e "$enc" ]; then
                    install -d -m 700 "$(dirname "$enc")"
                    (umask 077; age ${lib.concatMapStringsSep " " (r: "-r ${r}") recipients} -o "$enc" "$src")
                    echo "encrypted to $enc"
                  else
                    echo "$enc exists; verifying it before removing the plaintext"
                  fi
                  chmod 600 "$enc"
                  # Only drop the plaintext once the encrypted copy is known to
                  # decrypt back to it.
                  echo "Verify with your PicoKey (PIN + touch)…"
                  if ! age -d -i "${identity}" "$enc" | cmp -s - "$src"; then
                    echo "encrypted key does not decrypt to $src; plaintext kept" >&2
                    exit 1
                  fi
                  chmod u+w "$src"
                  shred -u "$src"
                  echo "verified; plaintext removed"
                }

                case "''${1:-status}" in
                  on) if [ -t 0 ]; then on; else on_in_terminal; fi ;;
                  off) off ;;
                  toggle)
                    if active; then off
                    elif [ -t 0 ]; then on
                    else on_in_terminal
                    fi
                    ;;
                  setup) shift; setup "$@" ;;
                  status) if active; then echo on; else echo off; fi ;;
                  *)
                    echo "usage: kvm {on|off|toggle|status|setup [plaintext.pem]}" >&2
                    exit 2
                    ;;
                esac
              '';
            };

            waitThenDrop = pkgs.writeShellScript "lan-mouse-drop-cert" ''
              # The daemon loads the cert before it opens its IPC socket.
              for _ in $(seq 100); do
                [ -S "$XDG_RUNTIME_DIR/lan-mouse-socket.sock" ] && break
                sleep 0.1
              done
              rm -f "$XDG_RUNTIME_DIR/lan-mouse/lan-mouse.pem"
            '';
          in
          {
            home.packages = [ kvm ];

            systemd.user.services.lan-mouse = {
              Unit = {
                Description = "Lan Mouse (software KVM; started by `kvm on`)";
                After = [ "graphical-session.target" ];
                PartOf = [ "graphical-session.target" ];
                ConditionPathExists = "%t/lan-mouse/lan-mouse.pem";
              };
              Service = {
                ExecStartPre = "${pkgs.coreutils}/bin/rm -f %t/lan-mouse-socket.sock";
                ExecStart = "${lanMouseFor pkgs}/bin/lan-mouse --cert-path %t/lan-mouse/lan-mouse.pem daemon";
                ExecStartPost = "${waitThenDrop}";
                ExecStopPost = "${pkgs.coreutils}/bin/rm -f %t/lan-mouse/lan-mouse.pem";
              };
              # no [Install]: only `kvm on` starts it
            };

            programs.noctalia.settings = {
              hooks = {
                session_locked = [ "kvm off" ];
                logging_out = [ "kvm off" ];
              };
              bar.default.end = [ "kvm" ];
              widget.kvm = {
                type = "custom_button";
                glyph = "mouse";
                tooltip = "KVM to dn-notebook (PicoKey unlock / off)";
                actions.left = "exec kvm toggle";
              };
            };
          }
        )
      ];
    };

  configurations.darwin.dn-notebook.module =
    { config, ... }:
    {
      home-manager.users.${config.my.user.name}.imports = [
        (hmModule (settingsFor "dn-notebook" "right" "dn-cscc"))
      ];
    };
}
