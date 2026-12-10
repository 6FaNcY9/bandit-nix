{
  pkgs,
  inputs,
  lib,
  bandit,
  ...
}: {
  imports = [
    ./completion.nix
    ./dap.nix
    ./keymaps.nix
    ./lsp.nix
    ./lualine.nix
    ./plugins.nix
  ];

  programs.nixvim = {
    enable = true;
    defaultEditor = true;
    viAlias = true;
    vimAlias = true;
    nixpkgs = {
      source = inputs.nixpkgs;
      # Same predicate as modules/system/core.nix; nixvim evaluates its own nixpkgs.
      config.allowUnfreePredicate = pkg: let
        name = lib.getName pkg;
      in
        builtins.elem name bandit.unfreePackageNames || lib.hasPrefix "cuda_" name;
    };

    # ─── Core options ─────────────────────────────────────
    globals.mapleader = " ";
    globals.maplocalleader = " ";

    opts = {
      number = true;
      relativenumber = true;
      signcolumn = "yes";
      cursorline = true;
      termguicolors = true;
      expandtab = true;
      shiftwidth = 2;
      tabstop = 2;
      smartindent = true;
      wrap = false;
      ignorecase = true;
      smartcase = true;
      updatetime = 250;
      timeoutlen = 300;
      undofile = true;
      scrolloff = 8;
      splitright = true;
      splitbelow = true;
      autoread = true;
    };

    # ─── Clipboard Manager ──────────────────────────────────────────
    clipboard = {
      register = "unnamedplus";
      providers.wl-copy.enable = true;
    };

    # ─── Custom Plugin Cheatsheet ──────────────────────────────────────────
    extraPlugins = [
      pkgs.vimPlugins.nvim-gdb
      pkgs.vimPlugins.cheatsheet-nvim
    ];
    extraConfigLua = ''
      require('cheatsheet').setup({
        bundled_cheatsheets = true,
        bundled_plugin_cheatsheets = true,
      })

      vim.api.nvim_create_autocmd({ "BufRead", "BufNewFile" }, {
        pattern = { "*/secrets/*", "*.age", "*.env", "*.env.*" },
        callback = function()
          vim.opt_local.undofile = false
          vim.opt_local.swapfile = false
          vim.opt_local.backup = false
          vim.opt_local.writebackup = false
        end,
      })

      -- Cockpit: reload files Claude changes. checktime never drops unsaved changes; it warns on conflict.
      local function checktime()
        if vim.fn.mode() ~= "c" and vim.fn.getcmdwintype() == "" then
          pcall(vim.cmd.checktime)
        end
      end
      vim.api.nvim_create_autocmd({ "FocusGained", "BufEnter", "CursorHold" }, { callback = checktime })
      vim.uv.new_timer():start(1000, 1000, vim.schedule_wrap(checktime))
    '';

    extraPackages = [
      pkgs.bashdb
      # Formatters for conform-nvim
      pkgs.ruff
      pkgs.shfmt
      pkgs.stylua
      pkgs.prettier
      pkgs.prettierd
    ];
  };
}
