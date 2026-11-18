{
  flake.modules.homeManager.nvf =
    {
      lib,
      ...
    }:
    let
      inherit (lib.generators) mkLuaInline;
    in
    {
      programs.nvf.settings.vim = {
            visuals = {
              nvim-web-devicons.enable = true;
              nvim-cursorline.enable = true;
              fidget-nvim = {
                enable = true;
                setupOpts.notification = {
                  window = {
                    border = "none";
                    winblend = 100;
                  };
                };
              };
              highlight-undo.enable = true;
              indent-blankline.enable = true;
            };

            autopairs.nvim-autopairs.enable = true;

            autocomplete = {
              blink-cmp = {
                enable = true;
                friendly-snippets.enable = true;
                setupOpts = {
                  completion = {
                    menu.border = "rounded";
                    documentation.window.border = "rounded";
                  };
                };
              };
            };

            snippets.luasnip = {
              enable = true;
              providers = [
                "friendly-snippets"
                "blink-cmp"
                "base16"
                "lsp-signature-nvim"
                "snacks-nvim"
              ];
              setupOpts.enable_autosnippets = true;
            };

            git = {
              enable = true;
            };

            tabline = {
              nvimBufferline = {
                enable = true;
                setupOpts = {
                  options = {
                    show_close_icon = false;
                    separator_style = "thin";
                    numbers = "none";
                    indicator = {
                      style = "none";
                    };
                    diagnostic = "nvim_lsp";
                  };
                };
                mappings = {
                  closeCurrent = "<Leader>bd";
                  cycleNext = "L";
                  cyclePrevious = "H";
                };
              };
            };

            binds = {
              whichKey.enable = true;
            };

            dashboard = {
              alpha.enable = true;
            };

            notify = {
              nvim-notify = {
                enable = true;
                setupOpts.background_colour = "#020202";
              };
            };

            projects = {
              project-nvim.enable = true;
            };

            utility = {
              diffview-nvim.enable = true;
              icon-picker.enable = true;
              surround.enable = true;
              multicursors.enable = true;
              undotree.enable = true;

              yazi-nvim = {
                enable = true;
                setupOpts.open_for_directories = true;
                mappings.openYaziDir = "<leader>-";
                mappings.openYazi = "<leader>e";
              };

              images = {
                # snacks.image (below) already renders inline images in markdown
                # buffers and standalone image files. With image-nvim enabled as
                # well, both draw every "![](…)" -> two stacked pictures.
                image-nvim.enable = false;
              };

              snacks-nvim = {
                enable = true;
                setupOpts = {
                  image = {
                    enabled = true;
                    doc = {
                      enabled = true;
                    };
                    math = {
                      enabled = true;
                      latex = {
                        font_size = "Large";
                        packages = [
                          "amsmath"
                          "amssymb"
                          "amsfonts"
                          "amscd"
                          "mathtools"
                        ];
                      };
                    };
                  };
                  bigfile = {
                    enabled = true;
                  };
                  dashboard = {
                    enabled = false;
                  };
                  explorer = {
                    enabled = false;
                  };
                  indent = {
                    enabled = true;
                  };
                  input = {
                    enabled = true;
                  };
                  picker = {
                    enabled = true;
                    sources = {
                      explorer.layout.layout.position = "right";
                    };
                    formatters = {
                      file.filename_first = true;
                    };
                  };
                  notifier = {
                    enabled = true;
                  };
                  quickfile = {
                    enabled = true;
                  };
                  scope = {
                    enabled = true;
                  };
                  scroll = {
                    enabled = true;
                  };
                  statuscolumn = {
                    enabled = false;
                  };
                  words = {
                    enabled = true;
                  };
                };

              };
            };

            notes = {
              todo-comments.enable = true;
            };

            terminal = {
              toggleterm = {
                enable = true;
                lazygit.enable = true;
                mappings = {
                  open = "<C-/>";
                };
                setupOpts.direction = "float";
                setupOpts.winbar.name_formatter =
                  mkLuaInline
                    # lua
                    ''
                      function(term)
                        return "  " .. term.id
                      end
                    '';
              };
            };

            ui = {
              noice = {
                enable = true;
                setupOpts = {
                  routes = [
                    # Hide neo-tree notification
                    {
                      filter = {
                        event = "notify";
                        kind = "info";
                        any = [
                          { find = "hidden"; }
                        ];
                      };
                    }
                    # Hide Save
                    {
                      filter = {
                        event = "msg_show";
                        kind = "bufwrite";
                      };
                      opts = {
                        skip = true;
                      };
                    }
                    {
                      filter = {
                        event = "msg_show";
                        any = [
                          { find = "written"; }
                        ];
                      };
                    }
                  ];
                };
              };
              colorizer.enable = true;
              fastaction.enable = true;
              nvim-ufo = {
                enable = true;
                setupOpts = {
                  fold_virt_text_handler =
                    mkLuaInline
                      # lua
                      ''
                        function(virtText, lnum, endLnum, width, truncate)
                            local newVirtText = {}
                            local suffix = (' 󰁂 %d '):format(endLnum - lnum)
                            local sufWidth = vim.fn.strdisplaywidth(suffix)
                            local targetWidth = width - sufWidth
                            local curWidth = 0
                            for _, chunk in ipairs(virtText) do
                                local chunkText = chunk[1]
                                local chunkWidth = vim.fn.strdisplaywidth(chunkText)
                                if targetWidth > curWidth + chunkWidth then
                                    table.insert(newVirtText, chunk)
                                else
                                    chunkText = truncate(chunkText, targetWidth - curWidth)
                                    local hlGroup = chunk[2]
                                    table.insert(newVirtText, {chunkText, hlGroup})
                                    chunkWidth = vim.fn.strdisplaywidth(chunkText)
                                    -- str width returned from truncate() may less than 2nd argument, need padding
                                    if curWidth + chunkWidth < targetWidth then
                                        suffix = suffix .. (' '):rep(targetWidth - curWidth - chunkWidth)
                                    end
                                    break
                                end
                                curWidth = curWidth + chunkWidth
                            end
                            table.insert(newVirtText, {suffix, 'MoreMsg'})
                            return newVirtText
                        end
                      '';

                  provider_selector =
                    mkLuaInline
                      # lua
                      ''
                        function(bufnr, filetype, buftype)
                            return {'treesitter', 'indent'}
                        end
                      '';
                };
              };
              borders = {
                enable = true;
                plugins = {
                  lspsaga.enable = true;
                  fastaction.enable = true;
                  lsp-signature.enable = true;
                  which-key.enable = true;
                };
              };
            };

            mini.surround = {
              enable = true;
              setupOpts = {
                mappings = {
                  add = "gsa";
                  delete = "gsd";
                  find = "gsf";
                  find_left = "gsF";
                  highlight = "gsh";
                  replace = "gsr";
                  suffix_last = "";
                  suffix_next = "";
                };
                silent = true;
              };
            };

            statusline = {
              lualine = {
                enable = true;
                setupOpts = {
                  sections = {
                    lualine_a = lib.mkForce [
                      {
                        "@1" = "mode";
                        icons_enabled = true;
                        separator = {
                          left = "";
                          right = "";
                        };
                      }
                      {
                        "@1" = "";
                        draw_empty = true;
                        separator = {
                          left = "";
                          right = "";
                        };
                      }
                    ];
                    lualine_b = lib.mkForce [
                      {
                        "@1" = "filetype";
                        colored = true;
                        icon_only = true;
                        icon.align = "left";
                      }
                      {
                        "@1" = "filename";
                        symbols = {
                          modified = " ";
                          readonly = " ";
                        };
                        separator = {
                          left = "";
                          right = "";
                        };
                      }
                      {
                        "@1" = "";
                        draw_empty = true;
                        separator = {
                          left = "";
                          right = "";
                        };
                      }
                    ];
                    lualine_c = lib.mkForce [
                      {
                        "@1" = "diff";
                        colored = false;
                        diff_color = {
                          added = "DiffAdd";
                          modified = "DiffChange";
                          removed = "DiffDelete";
                        };
                        symbols = {
                          added = "+";
                          modified = "~";
                          removed = "-";
                        };
                        separator.right = "";
                      }
                    ];
                    lualine_x = lib.mkForce [
                      {
                        _type = "lua-inline";
                        expr = /* lua */ ''
                          function()
                            local buf_ft = vim.bo.filetype
                            local excluded_buf_ft = {
                              toggleterm = true,
                              NvimTree = true,
                              ["neo-tree"] = true,
                              TelescopePrompt = true
                            }

                            if excluded_buf_ft[buf_ft] then
                              return ""
                            end

                            local bufnr = vim.api.nvim_get_current_buf()
                            local clients = vim.lsp.get_clients({ bufnr = bufnr })

                            if vim.tbl_isempty(clients) then
                              return "No Active LSP"
                            end

                            local active_clients = {}
                            for _, client in ipairs(clients) do
                              table.insert(active_clients, client.name)
                            end

                            return table.concat(active_clients, ", ")
                          end
                        '';
                        icon = " ";
                        separator.left = "";
                      }
                      {
                        _type = "lua-inline";
                        expr = /* lua */ ''
                          function()
                            local reg = vim.fn.reg_recording()
                            if reg == "" then return "" end
                            return "@" .. reg
                          end
                        '';
                      }
                      # lua
                      {
                        _type = "lua-inline";
                        expr = /* lua */ ''
                          function()
                            local status, conform = pcall(require, 'conform')
                            if not status then
                              return 'Conform not installed'
                            end

                            local lsp_format = require('conform.lsp_format')
                            local formatters = conform.list_formatters_for_buffer()

                            if #formatters == 0 then
                              return '󰷈 Disabled'
                            end

                            if formatters and #formatters > 0 then
                              local formatterNames = {}

                              for _, formatter in ipairs(formatters) do
                                table.insert(formatterNames, formatter)
                              end

                              return '󰷈 ' .. table.concat(formatterNames, ' ')
                            end

                            local bufnr = vim.api.nvim_get_current_buf()
                            local lsp_clients = lsp_format.get_format_clients({ bufnr = bufnr })

                            if not vim.tbl_isempty(lsp_clients) then
                              return '󰷈 LSP Formatter'
                            end

                            return ""
                          end
                        '';
                      }
                      {
                        "@1" = "diagnostics";
                        sources = [
                          "nvim_lsp"
                          "nvim_diagnostic"
                          "nvim_diagnostic"
                          "vim_lsp"
                          "coc"
                        ];
                        symbols = {
                          error = "󰅙  ";
                          warn = "  ";
                          info = "  ";
                          hint = "󰌵 ";
                        };
                        colored = true;
                        update_in_insert = false;
                        always_visible = false;
                        diagnostics_color = {
                          color_error.fg = "red";
                          color_warn.fg = "yellow";
                          color_info.fg = "cyan";
                        };
                      }
                    ];
                    lualine_y = lib.mkForce [
                      {
                        "@1" = "";
                        draw_empty = true;
                        separator = {
                          left = "";
                          right = "";
                        };
                      }

                      {
                        "@1" = "searchcount";
                        maxcount = 999;
                        timeout = 120;
                        separator.left = "";
                      }

                      {
                        "@1" = "branch";
                        icon = " •";
                        separator.left = "";
                      }
                    ];
                    lualine_z = lib.mkForce [
                      {
                        "@1" = "";
                        draw_empty = true;
                        separator = {
                          left = "";
                          right = "";
                        };
                      }

                      {
                        "@1" = "progress";
                        separator.left = "";
                      }

                      {
                        "@1" = "location";
                      }

                      {
                        "@1" = "fileformat";
                        color.fg = "black";
                        symbols = {
                          unix = "";
                          dos = "";
                          mac = "";
                        };
                      }
                    ];
                  };

                  options = {
                    component_separator = {
                      left = "";
                      right = "";
                    };
                    section_separator = {
                      left = "";
                      right = "";
                    };
                  };
                };
              };
            };
      };
    };
}
