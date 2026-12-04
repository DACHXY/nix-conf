{
  flake.modules.homeManager.base =
    { pkgs, lib, osConfig, ... }:
    let
      # herdr-core (`hc`) is the runtime the Herdr mobile app talks to over SSH;
      # the TUI's server is separate. Desktops only.
      herdrCoreHosts = [
        "dn-cscc"
        "dn-workstation"
      ];
      # herdr has no declarative plugin registry (plugins come from the
      # imperative `herdr plugin link`), so nix builds the plugin and activation
      # links it.
      herdrPaneNameSrc = pkgs.fetchFromGitHub {
        owner = "go-min";
        repo = "herdr-pane-name";
        rev = "02ab7a62026008879e46fa972af49116ea2b66b9";
        hash = "sha256-54w3WiyXiNGCydrC2NjwEOTahjPjVZZYYfhkG/4PEhs=";
      };

      # The manifest runs ./target/release/herdr-pane-name, so the symlink has
      # to sit at that relative path.
      herdrPaneName = pkgs.rustPlatform.buildRustPackage {
        pname = "herdr-pane-name";
        version = "0.1.1";
        src = herdrPaneNameSrc;
        cargoHash = "sha256-r/NhEg7+etz8UsDnwIgtsyV487p+3dcIjWo4091PgZo=";
        doCheck = false;
      };
      herdrPaneNamePlugin = pkgs.runCommand "herdr-pane-name-plugin" { } ''
        mkdir -p $out/target/release
        cp ${herdrPaneNameSrc}/herdr-plugin.toml $out/herdr-plugin.toml
        cp ${herdrPaneNameSrc}/config.example.toml $out/config.example.toml
        ln -s ${herdrPaneName}/bin/herdr-pane-name $out/target/release/herdr-pane-name
      '';

      # Upstream's fish hook launches its background jobs without `disown`, so an
      # interactive `exit` complains about active jobs. Disown each job, ignoring
      # the error when it already finished.
      herdrPaneNameFishHook = pkgs.runCommandLocal "herdr-pane-name-fish-hook" { } ''
        install -Dm644 ${herdrPaneNameSrc}/hooks/fish.fish $out/fish.fish
        substituteInPlace $out/fish.fish \
          --replace-fail '>/dev/null 2>&1 &' '>/dev/null 2>&1 &; disown 2>/dev/null' \
          --replace-fail '    end &' '    end &; disown 2>/dev/null'
      '';

      herdrSessionizer = pkgs.writeShellApplication {
        name = "herdr-sessionizer";
        runtimeInputs = with pkgs; [
          coreutils
          fzf
          git
          herdr
          jq
        ];
        text = ''
          extra_dir=${if pkgs.stdenv.hostPlatform.isDarwin then "$HOME/nix" else "/etc/nixos"}

          if [[ $# -eq 1 ]]; then
            selected=$1
          else
            # fzf exits 1 on no match, and an unmatched query is exactly how a
            # clone URL gets entered, so it must not trip errexit.
            fzf_out=$( (
              find "$HOME/projects" "$HOME/notes" -mindepth 1 -maxdepth 1 -type d 2> /dev/null
              printf '%s\n' "$extra_dir"
            ) | fzf --print-query --header='select a project, or type a git URL to clone [optional folder name]' ) || true
            # Query first, chosen match second; no match means the query is the
            # clone URL.
            query=$(printf '%s\n' "$fzf_out" | head -n 1)
            # A `,`-prefixed query never matches: the rest is the workspace and
            # folder name for a new project under ~/projects.
            if [[ $query == ,* ]]; then
              selected=$query
            else
              selected=$(printf '%s\n' "$fzf_out" | tail -n +2)
              [[ -z $selected ]] && selected=$query
            fi
          fi
          selected="''${selected#,}"

          # A clone-able address clones into ~/projects and falls through to the
          # switch logic; an optional second word names the folder, otherwise the
          # URL's basename is used (` .git` and dots stripped from that default only).
          read -r clone_url clone_name <<< "$selected" || true
          case "$clone_url" in
            *://* | git@*:* | *.git)
              if [[ -n $clone_name ]]; then
                dest="$HOME/projects/$clone_name"
              else
                dest="$HOME/projects/$(basename "$clone_url" .git | tr . _)"
              fi
              if [[ ! -d $dest ]]; then
                git clone "$clone_url" "$dest" || exit 1
              fi
              selected=$dest
              ;;
          esac

          if [[ -z $selected ]]; then
            exit 0
          fi

          # A name matching no directory is a new project under ~/projects.
          if [[ ! -d $selected ]]; then
            selected="$HOME/projects/$(basename "$selected" | tr . _)"
            mkdir -p "$selected"
          fi

          selected_name=$(basename "$selected" | tr . _)

          # No server to talk to: start herdr here (terminal.new_cwd = "follow").
          if ! herdr workspace list > /dev/null 2>&1; then
            cd "$selected"
            exec herdr
          fi

          # Reuse the workspace with this label, else create it. herdr-pane-name
          # prefixes labels with `N:`, so compare the name without it.
          existing=$(herdr workspace list | jq -r --arg n "$selected_name" \
            '.result.workspaces[] | select((.label | sub("^[0-9]+:"; "")) == $n) | .workspace_id' | head -n 1)

          if [[ -n $existing ]]; then
            herdr workspace focus "$existing"
          else
            herdr workspace create --cwd "$selected" --label "$selected_name" --focus
          fi

          # Nothing outside a herdr pane is attached to receive the focus, so
          # attach a client (tmux's `new-session -A` analogous); inside the popup
          # focusing is enough.
          if [[ -z ''${HERDR_ENV:-} ]]; then
            exec herdr
          fi
        '';
      };

      # Like herdr-sessionizer, but jumps to a running agent: fzf over `herdr
      # agent list`, then focus by pane id.
      herdrAgentizer = pkgs.writeShellApplication {
        name = "herdr-agentizer";
        runtimeInputs = with pkgs; [
          fzf
          herdr
          jq
        ];
        text = ''
          rows=$(herdr agent list \
            | jq -r '.result.agents[]
                | [ .pane_id,
                    ( .agent_status + "  " + .agent + "  "
                      + .foreground_cwd + "  " + .terminal_title_stripped ) ]
                | @tsv')

          [[ -z $rows ]] && exit 0

          # The pane id is field 1, hidden from display only (--with-nth does not
          # alter the selected line).
          selected=$(printf '%s\n' "$rows" \
            | fzf --delimiter='\t' --with-nth=2 --prompt='agent> ' \
                --header='select an agent (status, agent, dir, title)') || true

          [[ -z $selected ]] && exit 0

          herdr agent focus "$(printf '%s' "$selected" | cut -f1)"

          # Nothing outside herdr is attached to receive the focus.
          if [[ -z ''${HERDR_ENV:-} ]]; then
            exec herdr
          fi
        '';
      };

      # Pull a pane from another workspace into this tab as a split; an emptied
      # source tab or workspace closes.
      herdrPaneizer = pkgs.writeShellApplication {
        name = "herdr-paneizer";
        runtimeInputs = with pkgs; [ fzf herdr jq ];
        text = ''
          # A popup gets no HERDR_PANE_ID; HERDR_ACTIVE_PANE_ID is the tiled pane
          # it opened over, so both paths behave the same.
          here=''${HERDR_ACTIVE_PANE_ID:-''${HERDR_PANE_ID:-}}
          if [[ -z $here ]]; then
            echo "herdr-paneizer must run inside a herdr pane" >&2
            exit 1
          fi
          tab=$(herdr pane get "$here" | jq -r '.result.pane.tab_id')

          # Pane id stays field 1 and out of the display; workspace labels
          # ("1:nix-conf") need a second lookup since the pane list only has ids.
          rows=$(jq -rn \
            --slurpfile ws <(herdr workspace list) \
            --slurpfile pn <(herdr pane list) \
            --arg tab "$tab" '
              ($ws[0].result.workspaces
                | map({ key: .workspace_id, value: (.label // .workspace_id) })
                | from_entries) as $label
              | $pn[0].result.panes[]
              | select(.tab_id != $tab)
              | [ .pane_id,
                  ( ($label[.workspace_id] // .workspace_id) + "  " + .cwd
                    + "  " + (.terminal_title_stripped // "") ) ]
              | @tsv')
          [[ -z $rows ]] && exit 0

          selected=$(printf '%s\n' "$rows" \
            | fzf --delimiter='\t' --with-nth=2 --prompt='pane> ' \
                --header='pull a pane into this tab (workspace, dir, title)') || true
          [[ -z $selected ]] && exit 0

          # Hyprland-dwindle spawn: split along the axis perpendicular to the
          # region the pane already sits in, so the layout nests instead of
          # growing another full-height column. A one-pane tab splits right.
          split_dir=$(herdr pane layout --pane "$here" | jq -r --arg p "$here" '
            (.result.layout.panes[] | select(.pane_id == $p) | .rect) as $me
            | [ .result.layout.splits[]
                | select(.rect.x <= $me.x and .rect.y <= $me.y
                    and .rect.x + .rect.width  >= $me.x + $me.width
                    and .rect.y + .rect.height >= $me.y + $me.height) ]
            | sort_by(.rect.width * .rect.height)
            | if length == 0 then "right"
              elif .[0].direction == "right" then "down"
              else "right" end')

          herdr pane move "$(printf '%s' "$selected" | cut -f1)" \
            --tab "$tab" --split "$split_dir" --target-pane "$here" --no-focus
        '';
      };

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

      # `prefix+shift+m`: rename a workspace's project directory and its label in
      # one step, so a project keeps one name everywhere. Only the name part after
      # herdr-pane-name's `<number>:` prefix is replaced. The directory rename is a
      # rename(2): open shells keep working but their $PWD string goes stale.
      herdrWorkspaceRename = pkgs.writeShellApplication {
        name = "herdr-workspace-rename";
        runtimeInputs = with pkgs; [
          coreutils
          fzf
          herdr
          jq
        ];
        text = ''
          project_root="$HOME/projects"

          ws=$(herdr workspace list \
            | jq -r '.result.workspaces[] | select(.focused) | .workspace_id' \
            | head -n 1)
          if [[ -z $ws ]]; then
            echo "herdr-workspace-rename: no focused workspace" >&2
            exit 1
          fi

          label=$(herdr workspace list \
            | jq -r --arg w "$ws" '.result.workspaces[] | select(.workspace_id == $w) | .label')
          prefix=""
          name="$label"
          if [[ $label =~ ^([0-9]+:)(.+)$ ]]; then
            prefix="''${BASH_REMATCH[1]}"
            name="''${BASH_REMATCH[2]}"
          fi

          # Take the project from the focused pane, keeping only its first
          # component below ~/projects, so a shell inside a subdirectory still
          # renames the project itself.
          dir=$(herdr pane list | jq -r --arg w "$ws" '
            [ .result.panes[] | select(.workspace_id == $w) ]
            | (map(select(.focused)) + .)[0]
            | (.foreground_cwd // .cwd // empty)')
          old=""
          case "$dir" in
            "$project_root"/*)
              rest="''${dir#"$project_root"/}"
              candidate="''${rest%%/*}"
              # Only a directory that still exists counts: a previous run may have
              # moved it while the pane's PWD went stale.
              if [[ -d $project_root/$candidate ]]; then
                old="$candidate"
              fi
              ;;
          esac
          # A workspace outside ~/projects (e.g. /etc/nixos) only gets its label
          # renamed, unless a project of that name exists.
          if [[ -z $old && -d $project_root/$name ]]; then
            old="$name"
          fi

          current="''${old:-$name}"
          # fzf prints the typed query first: Enter on the prefill is a no-op and
          # clearing the line cancels.
          fzf_out=$(printf '%s\n' "$current" \
            | fzf --print-query --query "$current" --no-info \
                --header "rename $project_root/$current and the workspace label") || true
          new=$(printf '%s\n' "$fzf_out" | head -n 1)
          new="''${new// /-}"
          new="''${new//./_}"
          if [[ -z $new || $new == "$current" ]]; then
            exit 0
          fi
          case "$new" in
            . | .. | */*)
              echo "herdr-workspace-rename: invalid name: $new" >&2
              exit 1
              ;;
          esac

          if [[ -n $old && $old != "$new" ]]; then
            if [[ -e $project_root/$new ]]; then
              echo "herdr-workspace-rename: $project_root/$new already exists" >&2
              exit 1
            fi
            mv -- "$project_root/$old" "$project_root/$new"
            echo "moved $project_root/$old -> $project_root/$new"
            echo "open panes keep the old path; reopen tabs for a live cwd"
          fi

          herdr workspace rename "$ws" "$prefix$new"
          echo "workspace renamed to $prefix$new"
        '';
      };

      # `prefix+shift+x`: close the focused workspace and trash its directory
      # under ~/projects in one step. trash-put (rm is aliased to trash too),
      # so the delete is recoverable from the trash bin.
      herdrWorkspaceDelete = pkgs.writeShellApplication {
        name = "herdr-workspace-delete";
        runtimeInputs = with pkgs; [
          coreutils
          fzf
          herdr
          jq
          trash-cli
        ];
        text = ''
          project_root="$HOME/projects"

          ws=$(herdr workspace list \
            | jq -r '.result.workspaces[] | select(.focused) | .workspace_id' \
            | head -n 1)
          if [[ -z $ws ]]; then
            echo "herdr-workspace-delete: no focused workspace" >&2
            exit 1
          fi

          label=$(herdr workspace list \
            | jq -r --arg w "$ws" '.result.workspaces[] | select(.workspace_id == $w) | .label')
          name="$label"
          if [[ $label =~ ^([0-9]+:)(.+)$ ]]; then
            name="''${BASH_REMATCH[2]}"
          fi

          # Same directory pick as herdr-workspace-rename: the focused pane's
          # cwd, first component below ~/projects, else the label's own name.
          dir=$(herdr pane list | jq -r --arg w "$ws" '
            [ .result.panes[] | select(.workspace_id == $w) ]
            | (map(select(.focused)) + .)[0]
            | (.foreground_cwd // .cwd // empty)')
          old=""
          case "$dir" in
            "$project_root"/*)
              rest="''${dir#"$project_root"/}"
              candidate="''${rest%%/*}"
              if [[ -d $project_root/$candidate ]]; then
                old="$candidate"
              fi
              ;;
          esac
          if [[ -z $old && -d $project_root/$name ]]; then
            old="$name"
          fi

          # fzf prints the typed query first: Enter on the prefill confirms,
          # clearing the line cancels.
          fzf_out=$(printf '%s\n' "$name" \
            | fzf --print-query --query "$name" --no-info \
                --header "close workspace '$name' and trash $project_root/''${old:-none}") || true
          if [[ -z $(printf '%s\n' "$fzf_out" | head -n 1) ]]; then
            exit 0
          fi

          herdr workspace close "$ws" --group
          echo "workspace closed"
          if [[ -n $old ]]; then
            trash-put -- "$project_root/$old"
            echo "trashed $project_root/$old"
          fi
        '';
      };

      # Same role as tmux.nix's `ta`, but for herdr.
      ha = pkgs.writeShellScriptBin "ha" ''
        exec herdr-sessionizer "$@"
      '';

      # `hr <ssh-target>` attaches to a remote herdr server. The flag follows the
      # target, and only `server` mode has the prefix+f popup: herdr strips
      # command bindings from a client's local profile.
      hr = pkgs.writeShellScriptBin "hr" ''
        exec herdr --remote "$@" --remote-keybindings server
      '';

      # Claude Code's integration is a `SessionStart` hook, not an in-process
      # extension: it reports the session id + transcript path so herdr can run
      # `claude --resume <id>` after a restart. The store copy is mode 444, so nix
      # installs an executable copy; the hook entry itself lives in the unmanaged
      # ~/.claude/settings.json — `herdr integration status` should not report a
      # missing hook.
      herdrClaudeHook = pkgs.runCommandLocal "herdr-claude-hook" { } ''
        install -Dm555 ${pkgs.herdr}/share/herdr/integrations/claude/herdr-agent-state.sh $out
      '';
    in
    {
      # `hc` for the mobile app; desktops only (herdrCoreHosts).
      home.packages =
        lib.optionals (builtins.elem osConfig.networking.hostName herdrCoreHosts) [ pkgs.herdr-core ]
        ++ [
          herdrSessionizer
          herdrAgentizer
          herdrPaneizer
          ha
          hr
          herdrPaneName
          herdrWorkspaceHistory
          herdrWorkspaceRename
          herdrWorkspaceDelete
        ];

      # Updates pane/tab names right after a command starts and finishes; without
      # it they only refresh on lifecycle/focus events.
      xdg.configFile."fish/conf.d/herdr-pane-name.fish".source = herdrPaneNameFishHook + "/fish.fish";

      # Keeps the workspace visit history up to date for ctrl+shift+o / ctrl+shift+i.
      systemd.user.services.herdr-workspace-history = {
        Install.WantedBy = [ "graphical-session.target" ];
        Unit = {
          Description = "Track herdr workspace focus history for the ctrl+shift+o/i jumplist";
          After = [ "graphical-session.target" ];
          PartOf = [ "graphical-session.target" ];
        };
        Service = {
          ExecStart = "${herdrWorkspaceHistory}/bin/herdr-workspace-history daemon";
          Restart = "always";
          RestartSec = 2;
        };
      };

      home.activation.herdrPaneName = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
        ${lib.getExe pkgs.herdr} plugin list \
          | grep -q 'herdr.pane-name.*${herdrPaneNamePlugin}' \
          || ${lib.getExe pkgs.herdr} plugin link ${herdrPaneNamePlugin} > /dev/null
      '';

      # herdr resumes agent conversations after a server restart (restored panes
      # without a native session ref come back as plain shells). This is herdr's
      # own pi integration, shipped in the package; `herdr integration install pi`
      # would write the same file, so nix owns it. Re-check on upgrades (integration
      # version must stay >= 2).
      home.file.".pi/agent/extensions/herdr-agent-state.ts".source =
        "${pkgs.herdr}/share/herdr/integrations/pi/herdr-agent-state.ts";
      home.file.".claude/hooks/herdr-agent-state.sh".source = herdrClaudeHook;

      programs.herdr = {
        enable = true;
        settings = {
          onboarding = false;

          # tmux used the catppuccin (macchiato) plugin.
          theme.name = "catppuccin";

          terminal.new_cwd = "follow";
          ui.mouse_capture = true; # tmux: `set -g mouse on`

          # Replay recent pane output after a restart; off upstream because output
          # can hold secrets, and the session dir is private already. This is what
          # makes a restored agent pane readable before the agent resumes.
          experimental.pane_history = true;

        };
      };
    };
}
