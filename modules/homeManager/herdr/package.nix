{
  # Local patches, re-check both on herdr upgrades:
  # - herdr-popup-scoped-focus: upstream broadcasts focus requests to every
  #   client, so a popup moved every workspace. The patch scopes the request to
  #   the popup's opener, else the foreground client.
  # - herdr-pi-bolt-session-restore: Pi-Bolt reports source `pi-bolt`/label
  #   `pi-bolt`, which herdr does not whitelist, and herdr parks the first
  #   session report, so restored panes came back as plain shells. The patch
  #   aliases source and label and anchors the first report.
  nixpkgs.overlays = [
    (final: prev: {
      herdr = prev.herdr.overrideAttrs (old: {
        patches = (old.patches or [ ]) ++ [
          ../../../patches/herdr-popup-scoped-focus.patch
          ../../../patches/herdr-pi-bolt-session-restore.patch
        ];
      });
    })
  ];

  # The headless server must live in the GUI login session: one spawned by
  # an SSH attach (remote-client-bridge) inherits the ssh audit session, and
  # pam_tid.so then refuses Touch ID for sudo in every pane. A launchd agent
  # owns the server so remote bridges can only attach, never spawn it.
  flake.modules.darwin.gui =
    { pkgs, ... }:
    let
      herdrGuiServer = pkgs.writeShellApplication {
        name = "herdr-gui-server";
        runtimeInputs = [ pkgs.herdr ];
        text = ''
          # Take over a server spawned elsewhere (e.g. by a remote attach),
          # then run in this agent's GUI-session context. `stop` fails when
          # no server runs, hence `|| true`.
          herdr server stop || true
          sleep 1
          exec herdr server
        '';
      };
    in
    {
      launchd.user.agents.herdr = {
        command = "${herdrGuiServer}/bin/herdr-gui-server";
        serviceConfig = {
          RunAtLoad = true;
          KeepAlive = true;
        };
      };
    };
}
