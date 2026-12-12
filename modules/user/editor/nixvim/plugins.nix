_: {
  # ─── Plugins ──────────────────────────────────────────
  programs.nixvim.plugins = {
    # Treesitter — syntax highlighting and structure
    treesitter = {
      enable = true;
      settings = {
        ensure_installed = "all";
        incrementalSelection.enable = true;
        highlight.enable = true;
        indent.enable = true;
      };
      # Big files (set in default.nix) skip treesitter so they open fast.
      highlight.disable.__raw = "function(_, buf) return vim.b[buf].bigfile end";
    };

    # Bufferline — open files as clickable tabs at the top
    bufferline = {
      enable = true;
      settings.options = {
        diagnostics = "nvim_lsp";
        separator_style = "thin";
        show_buffer_close_icons = false;
        show_close_icon = false;
        show_buffer_icons = false;
      };
    };

    # Which-key — shows keybindings as you type
    which-key = {
      enable = true;
      settings = {
        preset = "modern";
        delay = 300;
      };
    };

    # Telescope — fuzzy finder
    telescope = {
      enable = true;
      settings.defaults = {
        layout_strategy = "horizontal";
        layout_config.prompt_position = "top";
        sorting_strategy = "ascending";
        borderchars = ["─" "│" "─" "│" "╭" "╮" "╯" "╰"];
      };
    };

    # Oil — edit filesystem as a buffer
    oil = {
      enable = true;
      settings = {
        default_file_explorer = false;
        delete_to_trash = true;
        skip_confirm_for_simple_edits = true;
        view_options.show_hidden = true;
      };
    };

    # Formatting — conform-nvim dispatches to per-filetype formatters
    conform-nvim = {
      enable = true;
      settings = {
        formatters_by_ft = {
          nix = ["alejandra"];
          python = ["ruff_format"];
          bash = ["shfmt"];
          sh = ["shfmt"];
          lua = ["stylua"];
          javascript = ["prettierd"];
          typescript = ["prettierd"];
          json = ["prettierd"];
          yaml = ["prettierd"];
          markdown = ["prettierd"];
        };
        format_on_save = {
          timeout_ms = 500;
          lsp_format = "fallback";
        };
      };
    };

    # Git signs in gutter
    gitsigns.enable = true;

    # Icons
    web-devicons.enable = true;
  };
}
