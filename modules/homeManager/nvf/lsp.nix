{
  flake.modules.homeManager.nvf =
    {
      osConfig,
      pkgs,
      lib,
      ...
    }:
    let
      inherit (lib.generators) mkLuaInline;
      inherit (pkgs.stdenv.hostPlatform) isDarwin;
    in
    {
      programs.nvf.settings.vim = {
            lsp = {
              enable = true;
              formatOnSave = true;
              otter-nvim = {
                enable = true;
                setupOpts.handle_leading_whitespace = true;
              };
              nvim-docs-view.enable = true;
              lspkind.enable = true;
              null-ls.enable = false;
              trouble = {
                enable = true;
                mappings = {
                  documentDiagnostics = "<Leader>xx";
                };
              };

              servers.nix.init_options = {
                nixos.expr =
                  # nix
                  ''(builtins.getFlake "/etc/nixos").nixosConfigurations.${osConfig.networking.hostName}.options'';
                home_manager.expr =
                  # nix
                  ''(builtins.getFlake "/etc/nixos").nixosConfigurations.${osConfig.networking.hostName}.options.home-manager.users.type.getSubOptions []'';
              };

              servers.rust-analyzer.init_options = {
                cargo = {
                  allFeature = true;
                };
                checkOnSave = true;
                procMacro.enable = true;
              };
            };

            debugger = {
              nvim-dap = {
                enable = true;
                ui.enable = true;
              };
            };

            formatter = {
              conform-nvim = {
                enable = true;
                presets = {
                  ruff-organize-imports.enable = true;
                  ruff-fix.enable = true;
                };
                setupOpts.formatters.ruff = {
                  args = mkLuaInline ''
                    function(self, ctx)
                      local style = vim.bo[ctx.buf].expandtab and "'space'" or "'tab'"

                      return {
                        "format", "--config", "format.indent-style = " .. style,
                        "--force-exclude",
                        "--stdin-filename", "$FILENAME",
                        "-",
                      }
                    end
                  '';
                  range_args = mkLuaInline ''
                    function(self, ctx)
                      local style = vim.bo[ctx.buf].expandtab and "'space'" or "'tab'"

                      return {
                        "format",
                        "--config", "format.indent-style = " .. style,
                        "--force-exclude",
                        "--range", string.format(
                          "%d:%d-%d:%d",
                          ctx.range.start[1],
                          ctx.range.start[2] + 1,
                          ctx.range["end"][1],
                          ctx.range["end"][2] + 1
                        ),
                        "--stdin-filename", "$FILENAME",
                        "-",
                      }
                    end
                  '';
                };
              };
            };

            diagnostics = {
              enable = true;
              config = {
                float.border = "rounded";
                virtual_text.format =
                  mkLuaInline
                    # lua
                    ''
                      function(diagnostic)
                        return string.format("%s (%s)", diagnostic.message, diagnostic.source)
                      end
                    '';
              };
              nvim-lint.linters_by_ft = {
                dockerfile = [ "hadolint" ];
              };
              nvim-lint.linters.markdownlint-cli2.args = [
                "--config"
                (toString (
                  pkgs.writeText "markdownlint-cli2.jsonc" ''
                    {
                      "config": {
                        "MD013": false,
                        "MD012": false
                      }
                    }
                  ''
                ))
                "-"
              ];
              presets.cpplint.enable = lib.mkForce false;
            };

            languages = {
              enableFormat = true;
              enableTreesitter = true;
              enableExtraDiagnostics = true;

              odin = {
                enable = !isDarwin;
              };

              nix = {
                enable = true;
                extraDiagnostics.enable = false;
                format = {
                  type = [ "nixfmt" ];
                  enable = true;
                };
                lsp.servers = [ "nixd" ];
              };
              rust = {
                enable = true;
                lsp.enable = true;
              };

              assembly.enable = true;
              clang.enable = true;
              cmake.enable = true;
              make.enable = true;

              json.enable = true;
              toml.enable = true;
              jq.enable = true;
              yaml.enable = true;
              xml.enable = true;

              lua.enable = true;
              python = {
                enable = true;
                format.type = [ "ruff" ];
              };
              go.enable = true;

              markdown = {
                enable = true;
                # marksman (the default) is F# and drags in a from-source
                # .NET SDK build on aarch64-darwin, which cache.nixos.org
                # doesn't carry; markdown-oxide is Rust and cached.
                lsp.servers = lib.mkIf isDarwin [ "markdown-oxide" ];
                extensions = {
                  render-markdown-nvim.enable = false;
                  markview-nvim = {
                    enable = true;
                    setupOpts.latex.enable = false;
                  };
                };
              };
              bash.enable = true;
              glsl.enable = true;
              sql.enable = true;

              typescript = {
                enable = true;
                format.type = [ "prettier" ];
                extensions.ts-error-translator = {
                  enable = true;
                  setupOpts = {
                    auto_attach = true;
                  };
                };
              };
              # === Wait for pnpm CVE ===
              # vue.enable = true;
              html.enable = true;
              css = {
                enable = true;
                format.type = [ "prettier" ];
              };
            };

      };
    };
}
