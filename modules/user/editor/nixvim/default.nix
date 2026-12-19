{
  pkgs,
  inputs,
  lib,
  bandit,
  ...
}: {
  imports = [
    ./keymaps.nix
    ./lsp.nix
    ./plugins.nix
  ];

  programs.nixvim = {
    enable = true;
    defaultEditor = true;
    viAlias = true;
    vimAlias = true;
    # claudecode uses the installed `claude` (native installer), not a second copy from nixpkgs.
    dependencies.claude-code.enable = false;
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
      relativenumber = false;
      mouse = "a";
      completeopt = "menuone,noselect,popup";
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
      scrolloff = 5;
      splitright = true;
      splitbelow = true;
      autoread = true;
      winborder = "rounded";
      fillchars = "eob: ";
      smoothscroll = true;
      laststatus = 3;
      showmode = false; # the statusline shows the mode
      statusline = "%!v:lua.Statusline()";
    };

    # ─── Clipboard Manager ──────────────────────────────────────────
    clipboard = {
      register = "unnamedplus";
      providers.wl-copy.enable = true;
    };

    extraConfigLua = ''
      -- Built-in LSP completion (Neovim 0.11+), no completion plugin.
      vim.api.nvim_create_autocmd("LspAttach", {
        callback = function(args)
          vim.lsp.completion.enable(true, args.data.client_id, args.buf, { autotrigger = true })
        end,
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

      -- Hex view through xxd (<leader>h); saving writes the real bytes back.
      function HexToggle()
        if vim.b.hex then
          vim.cmd("silent %!xxd -r")
          vim.b.hex = false
        else
          vim.bo.binary = true
          vim.cmd("silent %!xxd")
          vim.b.hex = true
        end
      end
      vim.api.nvim_create_autocmd("BufWritePre", {
        callback = function() if vim.b.hex then vim.cmd("silent %!xxd -r") end end,
      })
      vim.api.nvim_create_autocmd("BufWritePost", {
        callback = function()
          if vim.b.hex then
            vim.cmd("silent %!xxd")
            vim.bo.modified = false
          end
        end,
      })

      -- Binary files (NUL byte in the first 8 KB) open as hex. PDFs stay with pdfreader.
      vim.api.nvim_create_autocmd("BufReadPost", {
        callback = function(args)
          vim.b.hex = false -- a (re)read always loads raw bytes
          if args.file:lower():match("%.pdf$") then return end
          local f = io.open(args.file, "rb")
          if not f then return end
          local head = f:read(8192) or ""
          f:close()
          if head:find("\0", 1, true) and head:sub(1, 4) ~= "%PDF" then
            HexToggle()
            vim.bo.modified = false
          end
        end,
      })

      -- Big files (decompiled code) stay fast: no treesitter (see plugins.nix), no folds, no swap.
      -- shortcut: only file size counts, not very long lines; add a line-length check if those still lag.
      vim.api.nvim_create_autocmd("BufReadPre", {
        callback = function(args)
          if vim.fn.getfsize(args.file) > 1024 * 1024 then
            vim.b[args.buf].bigfile = true
            vim.opt_local.swapfile = false
          end
        end,
      })
      vim.api.nvim_create_autocmd("BufReadPost", {
        callback = function(args)
          if vim.b[args.buf].bigfile then vim.opt_local.foldmethod = "manual" end
        end,
      })

      -- Statusline: mode, file, [+], line. Theme colours only (PmenuSel as accent).
      local modes = { n = "NORMAL", i = "EINFÜGEN", v = "MARKIEREN", V = "MARKIEREN", ["\22"] = "MARKIEREN", c = "BEFEHL" }
      function Statusline()
        local m = vim.api.nvim_get_mode().mode:sub(1, 1)
        return "%#PmenuSel# " .. (modes[m] or m:upper()) .. " %#StatusLine# %f %m%=Zeile %l/%L "
      end

      vim.diagnostic.config({
        virtual_text = { prefix = "●" },
        float = { border = "rounded" },
        severity_sort = true,
      })
    '';

    extraPackages = [
      # Formatters for conform-nvim
      pkgs.ruff
      pkgs.shfmt
      pkgs.stylua
      pkgs.prettierd
      # <leader>h hex view
      pkgs.xxd
    ];
  };
}
