{ inputs, ... }:
{
  flake.modules.homeManager.nvf =
    {
      config,
      pkgs,
      lib,
      ...
    }:
    let
      inherit (lib.generators) mkLuaInline;
      inherit (lib) optionalString;
      inherit (pkgs.stdenv.hostPlatform) isDarwin;
      
      yaziOpenDir = config.programs.nvf.settings.vim.utility.yazi-nvim.setupOpts.open_for_directories;
    in
    {
      home.sessionVariables = {
        EDITOR = "nvim";
      };

      home.file."Library/Jupyter/runtime/.keep".text = "";

      home.activation.moltenRemotePlugins = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
        $DRY_RUN_CMD ${config.programs.nvf.finalPackage}/bin/nvim --headless \
          -c 'packadd molten-nvim' -c 'UpdateRemotePlugins' -c 'qa!' >/dev/null 2>&1 || true
      '';

      imports = [
        inputs.nvf.homeManagerModules.default
      ];

      home.packages = with pkgs; [
        ripgrep
        lazyjj
        (rust-bin.stable.latest.default.override {
          extensions = [ "rust-src" ];
        })
      ];

      programs.nvf = {
        enable = true;
        settings = {
          vim = {
            enableLuaLoader = true;
            vimAlias = true;

            withPython3 = true;
            python3Packages = [
              "jupyter-client"
              "ipykernel"
              "nbformat"
              "numpy"
              "matplotlib"
            ];
            luaConfigPre = /* lua */ ''
              -- Yazi
              ${optionalString yaziOpenDir "vim.g.loaded_netrwPlugin = 1"}

              -- Remote Copy when SSH Session
              local function has(cmd)
              return vim.fn.executable(cmd) == 1
              end

              local function is_ssh()
                return vim.env.SSH_TTY ~= nil or vim.env.SSH_CONNECTION ~= nil
              end

              local function copy(lines, regtype)
                local text = table.concat(lines, "\n")

                -- 1. SSH → OSC52
                if is_ssh() then
                  require('vim.ui.clipboard.osc52').copy('+')(lines)
                  return
                end

                -- 2. Wayland → wl-copy
                if has("wl-copy") then
                  vim.fn.system({"wl-copy"}, text)
                  return
                end

                -- 3. macOS → pbcopy
                if has("pbcopy") then
                  vim.fn.system({"pbcopy"}, text)
                  return
                end

                -- 4. fallback
                vim.fn.setreg("+", lines)
              end

              local function paste()
                if is_ssh() then
                  return require('vim.ui.clipboard.osc52').paste('+')()
                end

                if has("wl-paste") then
                  return vim.fn.systemlist({"wl-paste"})
                end

                if has("pbpaste") then
                  return vim.fn.systemlist({"pbpaste"})
                end

                return vim.fn.getreg("+")
              end

              vim.g.clipboard = {
                name = "smart-clipboard",
                copy = {
                  ["+"] = copy,
                  ["*"] = copy,
                },
                paste = {
                  ["+"] = paste,
                  ["*"] = paste,
                },
              }

              vim.env.JUPYTER_RUNTIME_DIR = vim.fn.expand("~/Library/Jupyter/runtime")
            '';

            treesitter.grammars = with pkgs.vimPlugins.nvim-treesitter-parsers; [
              dockerfile
              caddy
              nginx
              vue
              scss
              latex
            ];

            extraPackages = with pkgs; [
              nixfmt
              hadolint
              fd
              imagemagick
              ghostscript
              tectonic
              python3Packages.jupytext
            ];

            clipboard = {
              enable = true;
              providers = {
                wl-copy.enable = if isDarwin then false else true;
              };
              registers = "unnamedplus";
            };

            autocmds = [
              {
                event = [ "TextYankPost" ];
                callback =
                  mkLuaInline
                    # lua
                    ''
                      function()
                        vim.highlight.on_yank({ higroup = "IncSearch", timeout = 150 })
                      end
                    '';
                desc = "Highlight yanked";
              }
              {
                event = [ "BufWritePost" ];
                callback =
                  mkLuaInline
                    # lua
                    ''
                      function(args)
                        local bufname = vim.api.nvim_buf_get_name(args.buf)
                        local info = string.format("Saved %s", vim.fn.fnamemodify(bufname, ":t"))
                        require("fidget").notify(info, vim.log.levels.INFO)
                      end
                    '';
                desc = "Fidget notify file saved";
              }
            ];

            globals = {
              transparent_enabled = true;
            };

            options = {
              foldcolumn = "0";
              foldlevel = 99;
              foldlevelstart = 99;
              foldenable = true;
              spelllang = "en,cjk";
              expandtab = true;
              tabstop = 2;
              softtabstop = 2;
              shiftwidth = 2;
              autoindent = true;
              smartindent = true;
              fillchars = "eob: ";
              wrap = false;
            };
          };
        };
      };
    };
}
