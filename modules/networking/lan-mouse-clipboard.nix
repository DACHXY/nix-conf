{
  # Clipboard sharing between dn-cscc and dn-notebook (lan-mouse has none
  # yet). Runs only on dn-cscc, for the whole graphical session and
  # independent of `kvm on/off` (networking/lan-mouse.nix): the clipboard keeps
  # syncing while the KVM is off. If the Mac is unreachable it retries every
  # 10 s. Everything goes over ssh to the `notebook` alias (NetBird); nothing to
  # install or grant on the Mac.
  #   dn-cscc -> Mac: `wl-paste --watch` pushes text (pbcopy) or PNG (JXA).
  #   Mac -> dn-cscc: a long-running JXA loop on the Mac prints a line when
  #     NSPasteboard.changeCount changes; the content is fetched only then.
  # Text wins over images when both are offered; items over 20 MB are skipped.
  # Echoes are dropped by remembering the hash of the last synced item.
  configurations.nixos.dn-cscc.module =
    { config, ... }:
    {
      home-manager.users.${config.my.user.name} =
        { pkgs, ... }:
        let
          limit = 20 * 1024 * 1024;

          # Mac side, fed to `osascript -l JavaScript -` over ssh.
          watchJs = pkgs.writeText "lan-mouse-clip-watch.js" ''
            ObjC.import('AppKit');
            function run() {
              const pb = $.NSPasteboard.generalPasteboard;
              const out = $.NSFileHandle.fileHandleWithStandardOutput;
              const line = s => out.writeData($(s + "\n").dataUsingEncoding($.NSUTF8StringEncoding));
              let last = pb.changeCount;
              for (let i = 1; ; i++) {
                // run the run loop (not delay()) so changeCount gets refreshed
                $.NSRunLoop.currentRunLoop.runUntilDate($.NSDate.dateWithTimeIntervalSinceNow(0.5));
                const c = pb.changeCount;
                if (c !== last) {
                  last = c;
                  line(c);
                }
                // without a tty nothing tells this process the ssh session is
                // gone; writing to the closed pipe does, so ping every 10 s
                if (i % 20 === 0) line("ping");
              }
            }
          '';
          # Prints "<kind>\n<data>" with kind text|png|toolarge|none.
          fetchJs = pkgs.writeText "lan-mouse-clip-fetch.js" ''
            ObjC.import('AppKit');
            function run() {
              const pb = $.NSPasteboard.generalPasteboard;
              const out = $.NSFileHandle.fileHandleWithStandardOutput;
              const utf8 = s => $(s).dataUsingEncoding($.NSUTF8StringEncoding);
              const emit = (kind, data) => {
                if (data.length > ${toString limit}) { out.writeData(utf8("toolarge\n")); return; }
                out.writeData(utf8(kind + "\n"));
                out.writeData(data);
              };
              const str = pb.stringForType($.NSPasteboardTypeString);
              if (!str.isNil()) { emit("text", str.dataUsingEncoding($.NSUTF8StringEncoding)); return; }
              let png = pb.dataForType($.NSPasteboardTypePNG);
              if (png.isNil()) {
                const tiff = pb.dataForType($.NSPasteboardTypeTIFF);
                if (!tiff.isNil()) {
                  png = $.NSBitmapImageRep.imageRepWithData(tiff)
                    .representationUsingTypeProperties($.NSBitmapImageFileTypePNG, $.NSDictionary.dictionary);
                }
              }
              if (!png.isNil()) { emit("png", png); return; }
              out.writeData(utf8("none\n"));
            }
          '';
          setPngJs = pkgs.writeText "lan-mouse-clip-setpng.js" ''
            ObjC.import('AppKit');
            function run() {
              const path = "/tmp/lan-mouse-clip.png";
              const data = $.NSData.dataWithContentsOfFile(path);
              if (data.isNil()) return;
              const pb = $.NSPasteboard.generalPasteboard;
              pb.clearContents;
              pb.setDataForType(data, $.NSPasteboardTypePNG);
              $.NSFileManager.defaultManager.removeItemAtPathError(path, $());
            }
          '';

          # One multiplexed connection: a fresh ssh handshake to the Mac takes
          # seconds. Remote commands must work in fish (the Mac's shell).
          clipSsh = pkgs.writeShellScript "lan-mouse-clip-ssh" ''
            exec ${pkgs.openssh}/bin/ssh -o BatchMode=yes \
              -o ControlMaster=auto -o ControlPath="$XDG_RUNTIME_DIR/lan-mouse-clip/ssh" \
              -o ControlPersist=yes -o ServerAliveInterval=10 -o ServerAliveCountMax=3 \
              notebook "$@"
          '';

          common = ''
            state="$XDG_RUNTIME_DIR/lan-mouse-clip"
            digest() { { printf '%s\n' "$1"; cat "$2"; } | sha256sum | cut -d' ' -f1; }
            seen() { [ "$1" = "$(cat "$state/last" 2>/dev/null)" ]; }
            notify() { notify-send -a lan-mouse "Clipboard" "$*" 2>/dev/null || true; }
          '';

          # wl-paste --watch handler: dn-cscc -> Mac.
          push = pkgs.writeShellApplication {
            name = "lan-mouse-clip-push";
            runtimeInputs = with pkgs; [
              coreutils
              gnugrep
              libnotify
              wl-clipboard
            ];
            text = ''
              ${common}
              cat >/dev/null || true # wl-paste pipes the content; re-read by type below
              types="$(wl-paste --list-types 2>/dev/null)" || exit 0
              out="$state/out"
              if grep -qxE 'text/plain(;charset=utf-8)?|UTF8_STRING|STRING|TEXT' <<<"$types"; then
                kind=text
                wl-paste --no-newline --type text >"$out" || exit 0
              elif grep -qx 'image/png' <<<"$types"; then
                kind=png
                wl-paste --type image/png >"$out" || exit 0
              else
                exit 0
              fi
              if [ "$(stat -c %s "$out")" -gt ${toString limit} ]; then
                notify "Clipboard item over 20 MB; not sent to the Mac"
                exit 0
              fi
              h="$(digest "$kind" "$out")"
              seen "$h" && exit 0
              echo "$h" >"$state/last"
              case "$kind" in
                text) ${clipSsh} 'env LC_CTYPE=UTF-8 pbcopy' <"$out" ;;
                png)
                  ${clipSsh} 'cat > /tmp/lan-mouse-clip.png' <"$out"
                  ${clipSsh} 'osascript -l JavaScript -' <${setPngJs}
                  ;;
              esac
            '';
          };

          clipboard = pkgs.writeShellApplication {
            name = "lan-mouse-clipboard";
            runtimeInputs = with pkgs; [
              coreutils
              libnotify
              systemd
              wl-clipboard
            ];
            text = ''
              ${common}
              install -d -m 700 "$state"
              rm -f "$state/ssh"
              ${clipSsh} true # bring up the shared connection

              # Mac -> dn-cscc
              pull() {
                local in="$state/in" kind h
                ${clipSsh} 'osascript -l JavaScript -' <${fetchJs} >"$in" || return 0
                kind="$(head -n1 "$in")"
                case "$kind" in
                  text | png) ;;
                  toolarge) notify "Mac clipboard item over 20 MB; not synced"; return 0 ;;
                  *) return 0 ;;
                esac
                tail -n +2 "$in" >"$in.data"
                h="$(digest "$kind" "$in.data")"
                seen "$h" && return 0
                echo "$h" >"$state/last"
                # Own scope: wl-copy keeps serving the selection after this
                # unit restarts or stops.
                if [ "$kind" = png ]; then
                  systemd-run --user --scope --quiet --collect wl-copy --type image/png <"$in.data"
                else
                  systemd-run --user --scope --quiet --collect wl-copy <"$in.data"
                fi
              }

              wl-paste --watch ${push}/bin/lan-mouse-clip-push &

              ${clipSsh} 'osascript -l JavaScript -' <${watchJs} | while read -r change; do
                [ "$change" = ping ] && continue
                pull </dev/null || true
              done
              echo "connection to the Mac lost" >&2
              exit 1
            '';
          };
        in
        {
          systemd.user.services.lan-mouse-clipboard = {
            Unit = {
              Description = "Clipboard sync with dn-notebook";
              After = [ "graphical-session.target" ];
              PartOf = [ "graphical-session.target" ];
            };
            Service = {
              ExecStart = "${clipboard}/bin/lan-mouse-clipboard";
              Restart = "always";
              RestartSec = 10;
            };
            Install.WantedBy = [ "graphical-session.target" ];
          };
        };
    };
}
