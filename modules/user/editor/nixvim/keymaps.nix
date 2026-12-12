_: {
  # ─── Keymaps ──────────────────────────────────────────
  # Short German descriptions: which-key shows them as a menu.
  programs.nixvim.keymaps = [
    # Simple keys, like in other programs
    {
      mode = ["n" "i"];
      key = "<C-s>";
      action = "<cmd>w<CR>";
      options.desc = "Speichern";
    }
    {
      mode = "n";
      key = "<C-p>";
      action = "<cmd>Telescope find_files<CR>";
      options.desc = "Datei suchen";
    }
    {
      mode = "n";
      key = "<C-f>";
      action = "<cmd>Telescope live_grep<CR>";
      options.desc = "Text in Dateien suchen";
    }
    {
      mode = "n";
      key = "<C-e>";
      action = "<cmd>Oil<CR>";
      options.desc = "Ordner zeigen";
    }
    {
      mode = "n";
      key = "<C-q>";
      action = "<cmd>q<CR>";
      options.desc = "Fenster schließen";
    }
    {
      mode = "n";
      key = "<S-h>";
      action = "<cmd>BufferLineCyclePrev<CR>";
      options.desc = "Tab links";
    }
    {
      mode = "n";
      key = "<S-l>";
      action = "<cmd>BufferLineCycleNext<CR>";
      options.desc = "Tab rechts";
    }
    # Like kitty and the browser
    {
      mode = "n";
      key = "<C-PageUp>";
      action = "<cmd>BufferLineCyclePrev<CR>";
      options.desc = "Tab links";
    }
    {
      mode = "n";
      key = "<C-PageDown>";
      action = "<cmd>BufferLineCycleNext<CR>";
      options.desc = "Tab rechts";
    }
    # Overrides the vim window prefix (Strg+W …) on purpose: browser habit wins.
    {
      mode = "n";
      key = "<C-w>";
      action = "<cmd>bdelete<CR>";
      options.desc = "Tab schließen";
    }
    {
      mode = "n";
      key = "<leader>x";
      action = "<cmd>bdelete<CR>";
      options.desc = "Tab schließen";
    }

    # Leader menu (Space)
    {
      mode = "n";
      key = "<leader><leader>";
      action = "<cmd>Telescope find_files<CR>";
      options.desc = "Datei suchen";
    }
    {
      mode = "n";
      key = "<leader>/";
      action = "<cmd>Telescope live_grep<CR>";
      options.desc = "Text suchen";
    }
    {
      mode = "n";
      key = "<leader>b";
      action = "<cmd>Telescope buffers<CR>";
      options.desc = "Offene Dateien";
    }
    {
      mode = "n";
      key = "<leader>?";
      action = "<cmd>Telescope keymaps<CR>";
      options.desc = "Alle Tasten";
    }
    {
      mode = "n";
      key = "-";
      action = "<cmd>Oil<CR>";
      options.desc = "Ordner zeigen";
    }
    {
      mode = "n";
      key = "<Esc>";
      action = "<cmd>nohlsearch<CR>";
      options.desc = "Suche ausblenden";
    }

    # Code (LSP)
    {
      mode = "n";
      key = "gd";
      action.__raw = "vim.lsp.buf.definition";
      options.desc = "Zur Definition";
    }
    {
      mode = "n";
      key = "<leader>r";
      action.__raw = "vim.lsp.buf.rename";
      options.desc = "Umbenennen";
    }
    {
      mode = "n";
      key = "<leader>a";
      action.__raw = "vim.lsp.buf.code_action";
      options.desc = "Code-Aktion";
    }

    # Reverse engineering: hex view through xxd, toggled back on the second press
    {
      mode = "n";
      key = "<leader>h";
      action.__raw = "function() HexToggle() end";
      options.desc = "Hex-Ansicht an/aus";
    }

    # Simple keys for everyone
    {
      mode = ["n" "i"];
      key = "<C-z>";
      action = "<cmd>undo<CR>";
      options.desc = "Rückgängig";
    }
    {
      mode = "n";
      key = "<C-a>";
      action = "ggVG";
      options.desc = "Alles markieren";
    }
    {
      mode = "x";
      key = "<C-c>";
      action = "y";
      options.desc = "Kopieren";
    }
  ];
}
