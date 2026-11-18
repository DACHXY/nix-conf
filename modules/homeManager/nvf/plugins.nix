{
  flake.modules.homeManager.nvf =
    {
      pkgs,
      ...
    }:
    let
      inherit (builtins) concatStringsSep;
    in
    {
      programs.nvf.settings.vim = {
            lazy.plugins = with pkgs.vimPlugins; {
              "molten-nvim" = {
                package = molten-nvim;
                ft = [ "python" ];
                after = /* lua */ ''
                  vim.g.molten_image_provider = "snacks.nvim"
                  vim.g.molten_output_win_max_height = 20
                  vim.g.molten_wrap_output = true
                '';
                keys = [
                  {
                    mode = "n";
                    key = "<leader>mi";
                    action = "<cmd>MoltenInit<CR>";
                    desc = "Molten: init kernel";
                  }
                  {
                    mode = "n";
                    key = "<leader>ml";
                    action = "<cmd>MoltenEvaluateLine<CR>";
                    desc = "Molten: evaluate line";
                  }
                  {
                    mode = "n";
                    key = "<leader>mr";
                    action = "<cmd>MoltenReevaluateCell<CR>";
                    desc = "Molten: re-evaluate cell";
                  }
                  {
                    mode = "v";
                    key = "<leader>mv";
                    action = "<cmd>MoltenEvaluateVisual<CR>";
                    desc = "Molten: evaluate selection";
                  }
                  {
                    mode = "n";
                    key = "<leader>md";
                    action = "<cmd>MoltenDelete<CR>";
                    desc = "Molten: delete output";
                  }
                  {
                    mode = "n";
                    key = "<leader>mo";
                    action = "<cmd>MoltenShowOutput<CR>";
                    desc = "Molten: show output";
                  }
                  {
                    mode = "n";
                    key = "<leader>mh";
                    action = "<cmd>MoltenHideOutput<CR>";
                    desc = "Molten: hide output";
                  }
                  {
                    mode = "n";
                    key = "<leader>ms";
                    action = "<cmd>MoltenEnterOutput<CR>";
                    desc = "Molten: enter output";
                  }
                  {
                    mode = "n";
                    key = "<leader>me";
                    action = "<cmd>MoltenExportOutput!<CR>";
                    desc = "Molten: export output to notebook";
                  }
                  {
                    mode = "n";
                    key = "<leader>mE";
                    action = "<cmd>MoltenImportOutput<CR>";
                    desc = "Molten: import output from notebook";
                  }
                ];
              };

              "lazyjj.nvim" = {
                package = lazyjj-nvim;
                setupModule = "lazyjj";
                setupOpts = {
                  mapping = "<leader>jj";
                };
              };
              "transparent.nvim" = {
                package = transparent-nvim;
                setupModule = "transparent";
                setupOpts = {
                  extra_groups = [
                    "NormalFloat"
                    "NvimTreeNormal"
                    "TreesitterContext"
                    "FloatBorder"
                    "FoldColumn"
                    "Folded"
                    "BlinkCmpMenu"
                    "BlinkCmpBorder"
                    "BlinkCmpKind"
                    "WarningMsg"
                    "ColorColumn"
                    "ErrorMsg"
                    "BlinkCmpMenuBorder"
                    "FzfLuaBackdrop"
                    "VertSplit"
                    "Pmenu"
                    "PmenuSbar"
                    "DiffText"
                    "DiffViewNormal"
                    "CursorColumn"
                    "QuickFixLine"
                    "Error"
                    "NoiceScrollbar"
                  ];
                };
                after =
                  let
                    clearFg = map (x: ''vim.api.nvim_set_hl(0, "${x}", { fg = "NONE", bg = "NONE"})'') [
                      "TabLineFill"
                    ];
                  in
                  /* lua */ ''
                    require("transparent").clear_prefix("NeoTree")
                    require("transparent").clear_prefix("GitGutter")
                    require("transparent").clear_prefix("BufferLine")

                    ${concatStringsSep "\n" clearFg}
                  '';
              };
              "marks.nvim" = {
                package = marks-nvim;
                setupModule = "marks";
              };
            };

      };
    };
}
