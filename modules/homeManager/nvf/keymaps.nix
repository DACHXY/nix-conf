{
  flake.modules.homeManager.nvf =
    {
      ...
    }:
    {
      programs.nvf.settings.vim = {
            keymaps =
              let
                mkLuaKeyMap =
                  {
                    key,
                    action,
                    desc ? "",
                    mode ? [ "n" ],
                  }:
                  {
                    inherit key desc mode;
                    action = "function() Snacks.${action} end";
                    lua = true;
                    nowait = true;
                    unique = true;
                  };
                snacksKeyList = [
                  {
                    key = "<leader><space>";
                    action = "picker.files()";
                    desc = "Smart Find Files";
                  }
                  {
                    key = "<leader>/";
                    action = "picker.grep()";
                    desc = "Live Grep";
                  }
                  {
                    key = "<leader>ss";
                    action = "picker.lsp_symbols()";
                    desc = "Find symbols";
                  }
                  {
                    key = "<leader>sS";
                    action = "picker.lsp_workspace_symbols()";
                    desc = "Find symbols (Workspace)";
                  }
                  # Grep
                  {
                    key = "<leader>sb";
                    action = "picker.lines()";
                    desc = "Buffer Lines";
                  }
                  {
                    key = "<leader>sB";
                    action = "picker.grep_buffers()";
                    desc = "Grep Open Buffers";
                  }
                  {
                    key = "<leader>sw";
                    action = "picker.grep_word()";
                    desc = "Visual selection or word";
                    mode = [
                      "n"
                      "x"
                    ];
                  }
                  {
                    key = ''<leader>s"'';
                    action = "picker.registers()";
                    desc = "Registers";
                  }
                  {
                    key = "<leader>sd";
                    action = "picker.diagnostics()";
                    desc = "Diagnostics";
                  }
                  {
                    key = "<leader>sD";
                    action = "picker.diagnostics_buffer()";
                    desc = "Buffer Diagnostics";
                  }
                  {
                    key = "gd";
                    action = "picker.lsp_definitions()";
                    desc = "Goto Definition";
                  }
                  {
                    key = "gD";
                    action = "picker.lsp_declarations()";
                    desc = "Goto Declaration";
                  }
                  {
                    key = "gr";
                    action = "picker.lsp_references()";
                    desc = "References";
                  }
                  {
                    key = "gI";
                    action = "picker.lsp_implementations()";
                    desc = "Goto Implementation";
                  }
                  {
                    key = "gy";
                    action = "picker.lsp_type_definitions()";
                    desc = "Goto T[y]pe Definition";
                  }
                  {
                    key = "<leader>st";
                    action = "picker.todo_comments()";
                    desc = "Todo";
                  }
                  {
                    key = "<leader>sT";
                    action = ''picker.todo_comments({ keywords = { "TODO", "FIX", "FIXME" } })'';
                    desc = "Todo/Fix/Fixme";
                  }

                  # === Git === #
                  {
                    key = "<leader>gd";
                    action = "picker.git_diff()";
                    desc = "Git Diff";
                  }
                  {
                    key = "<leader>gl";
                    action = "picker.git_log()";
                    desc = "Git Log";
                  }
                  {
                    key = "<leader>gs";
                    action = "picker.git_stash()";
                    desc = "Git Stash";
                  }
                ];
                snacksKeymap = map (x: mkLuaKeyMap x) snacksKeyList;
              in
              [
                # === Buffer === #
                {
                  key = "<Leader>bo";
                  mode = [ "n" ];
                  action = ":BufferLineCloseOther<CR>";
                  desc = "Close other buffer";
                }

                # === General Control === #
                # Save file
                {
                  key = "<C-s>";
                  mode = [
                    "n"
                    "i"
                    "v"
                  ];
                  action = "<C-\\><C-n>:w<CR>";
                  desc = "Save file";
                }
                {
                  key = "<S-Tab>";
                  mode = [ "i" ];
                  action = "<C-d>";
                  desc = "Shift left";
                }
                {
                  key = "<Leader>n";
                  mode = [ "n" ];
                  action = ":NoiceAll<CR>";
                  nowait = true;
                  desc = "Notifications";
                }
                {
                  key = "<ESC><ESC>";
                  mode = [ "n" ];
                  action = ":noh<CR>";
                  desc = "Clear highlight";
                }

                # === Tab === #
                {
                  key = ">";
                  mode = [ "v" ];
                  action = ">gv";
                  silent = true;
                  desc = "Shift right";
                }
                {
                  key = "<";
                  mode = [ "v" ];
                  action = "<gv";
                  silent = true;
                  desc = "Shift left";
                }

                # === Terminal === #
                {
                  key = "<C-/>";
                  mode = [ "t" ];
                  action = "<C-\\><C-n>:ToggleTerm<CR>";
                }
                {
                  key = "<C-_>";
                  mode = [ "t" ];
                  action = "<C-\\><C-n>:ToggleTerm<CR>";
                }
                {
                  key = "<C-_>";
                  mode = [ "n" ];
                  action = ":ToggleTerm<CR>";
                }
                {
                  key = "<ESC><ESC>";
                  mode = [ "t" ];
                  action = "<C-\\><C-n>";
                }
                {
                  key = "<C-j>";
                  mode = [
                    "n"
                    "t"
                  ];
                  action = "<C-\\><C-n><C-w>j";
                  nowait = true;
                }
                {
                  key = "<C-k>";
                  mode = [
                    "n"
                    "t"
                  ];
                  action = "<C-\\><C-n><C-w>k";
                  nowait = true;
                }
                {
                  key = "<C-l>";
                  mode = [
                    "n"
                    "t"
                  ];
                  action = "<C-\\><C-n><C-w>l";
                  nowait = true;
                }
                {
                  key = "<C-h>";
                  mode = [
                    "n"
                    "t"
                  ];
                  action = "<C-\\><C-n><C-w>h";
                  nowait = true;
                }
                # New Term
                {
                  key = "<Leader>tn";
                  mode = [ "n" ];
                  action = ":TermNew<CR>";
                  nowait = true;
                  desc = "Spawn new terminal";
                }
                # Select Term
                {
                  key = "<Leader>tt";
                  mode = [ "n" ];
                  action = ":TermSelect<CR>";
                  nowait = true;
                  desc = "Select terminal";
                }

                # Send current selection to Term
                {
                  key = "<Leader>ts";
                  mode = [ "v" ];
                  action = ":ToggleTermSendVisualSelection<CR>";
                  nowait = true;
                  desc = "Send current selection to terminal";
                }

                # === Fold (nvim-ufo) === #
                {
                  key = "zR";
                  mode = [ "n" ];
                  action = ''
                    require("ufo").openAllFolds
                  '';
                  lua = true;
                }
                {
                  key = "zM";
                  mode = [ "n" ];
                  action = ''
                    require("ufo").closeAllFolds
                  '';
                  lua = true;
                }
              ]
              ++ snacksKeymap;

      };
    };
}
