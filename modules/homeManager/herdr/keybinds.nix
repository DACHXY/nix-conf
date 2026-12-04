{
  flake.modules.homeManager.base =
    { pkgs, ... }:
    let

      # nvim-style jumplist for workspaces: `back`/`forward` walk the visit order.
      # herdr's own previous_workspace only cycles sidebar order, so the history
      # lives here: `daemon` subscribes to workspace.focused over the API socket
      # and keeps entries/index in a state file, and jumps pre-write `pending` so
      # the focus event they cause is not recorded as a new visit.
      herdrWorkspaceHistoryPy = pkgs.writeText "herdr-workspace-history.py"
        (builtins.readFile ./_workspace-history.py);

      herdrWorkspaceHistory = pkgs.writeShellApplication {
        name = "herdr-workspace-history";
        runtimeInputs = [ pkgs.python3 ];
        text = "exec python3 ${herdrWorkspaceHistoryPy} \"$@\"";
      };
    in
    {
      programs.herdr.settings.keys = {
        prefix = "ctrl+space"; # tmux: C-Space

        # The Cmd+Shift chord is the macOS one (alt+shift is awkward there).
        # Bound everywhere so a darwin client on --remote-keybindings server
        # still gets it; no linux keyboard has a cmd key.
        previous_tab = [
          "alt+shift+h"
          "shift+cmd+h"
        ];
        next_tab = [
          "alt+shift+l"
          "shift+cmd+l"
        ];

        # Move the focused tab toward the front/back of the sidebar.
        # swap_pane_* is the pane-level equivalent, useless here because every
        # tab holds one full-width pane.
        move_tab_previous = "ctrl+shift+h";
        move_tab_next = "ctrl+shift+l";

        # Navigate mode (prefix+g): keys are mode-local, defaults are j/k = pane
        # down/up and arrows = workspace. This swaps them to vim-style; h/l stay
        # as permanent pane aliases.
        navigate_workspace_up = "k";
        navigate_workspace_down = "j";
        navigate_pane_up = "up";
        navigate_pane_down = "down";

        # A list replaces herdr's default, so prefix+h/j/k/l is repeated.
        focus_pane_left = [ "ctrl+alt+h" "prefix+h" ];
        focus_pane_down = [ "ctrl+alt+j" "prefix+j" ];
        focus_pane_up = [ "ctrl+alt+k" "prefix+k" ];
        focus_pane_right = [ "ctrl+alt+l" "prefix+l" ];

        # herdr 0.9.3 defines swap_pane_* but ships no default bindings.
        swap_pane_left = "ctrl+alt+shift+h";
        swap_pane_down = "ctrl+alt+shift+j";
        swap_pane_up = "ctrl+alt+shift+k";
        swap_pane_right = "ctrl+alt+shift+l";

        toggle_sidebar = [
          "prefix+b"
          "ctrl+shift+e"
          "ctrl+cmd+e"
        ];

        zoom = "prefix+m"; # tmux: prefix+m

        command = [
          {
            key = "prefix+f";
            type = "popup";
            command = "herdr-sessionizer";
            width = "80%";
            height = "80%";
          }
          {
            key = "prefix+a";
            type = "popup";
            command = "herdr-agentizer";
            width = "80%";
            height = "80%";
          }
          # Workspace jumplist (see herdrWorkspaceHistory). prefix+o/i are the
          # reliable chords (prefix+o overrides keys.open_notification_target);
          # ctrl+shift+o/i need the kitty keyboard protocol.
          {
            key = "prefix+o";
            type = "shell";
            command = "${herdrWorkspaceHistory}/bin/herdr-workspace-history back";
            description = "Go to the previously visited workspace";
          }
          {
            key = "prefix+i";
            type = "shell";
            command = "${herdrWorkspaceHistory}/bin/herdr-workspace-history forward";
            description = "Go forward in the workspace visit history";
          }
          {
            key = "ctrl+shift+o";
            type = "shell";
            command = "${herdrWorkspaceHistory}/bin/herdr-workspace-history back";
            description = "Go to the previously visited workspace";
          }
          {
            key = "ctrl+shift+i";
            type = "shell";
            command = "${herdrWorkspaceHistory}/bin/herdr-workspace-history forward";
            description = "Go forward in the workspace visit history";
          }
          {
            key = "prefix+p";
            type = "popup";
            command = "herdr-paneizer";
            width = "80%";
            height = "80%";
          }
          # Rename `~/projects/<name>` and the workspace label together.
          {
            key = "prefix+shift+m";
            type = "popup";
            command = "herdr-workspace-rename";
            width = "60%";
            height = "30%";
          }
          # Close the focused workspace and trash ~/projects/<name>.
          {
            key = "prefix+shift+x";
            type = "popup";
            command = "herdr-workspace-delete";
            width = "60%";
            height = "30%";
          }
        ];
      };
    };
}
