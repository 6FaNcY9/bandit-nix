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

    # Tree and terminal
    {
      mode = "n";
      key = "<C-b>";
      action = "<cmd>Neotree toggle<CR>";
      options.desc = "Datei-Baum";
    }
    {
      mode = ["n" "t"];
      key = "<C-t>";
      action = "<cmd>ToggleTerm<CR>";
      options.desc = "Terminal an/aus";
    }

    # Git (<leader>g)
    {
      mode = "n";
      key = "<leader>gp";
      action = "<cmd>Gitsigns preview_hunk<CR>";
      options.desc = "Änderung ansehen";
    }
    {
      mode = "n";
      key = "<leader>gd";
      action = "<cmd>Gitsigns diffthis<CR>";
      options.desc = "Diff der Datei";
    }
    {
      mode = "n";
      key = "<leader>gr";
      action = "<cmd>Gitsigns reset_hunk<CR>";
      options.desc = "Änderung zurücksetzen";
    }
    {
      mode = "n";
      key = "<leader>gn";
      action = "<cmd>Gitsigns next_hunk<CR>";
      options.desc = "Nächste Änderung";
    }

    # Claude Code (<leader>c)
    {
      mode = "n";
      key = "<leader>cc";
      action = "<cmd>ClaudeCode<CR>";
      options.desc = "Claude an/aus";
    }
    {
      mode = "x";
      key = "<leader>cs";
      action = "<cmd>ClaudeCodeSend<CR>";
      options.desc = "Auswahl an Claude";
    }
    {
      mode = "n";
      key = "<leader>cf";
      action = "<cmd>ClaudeCodeAdd %<CR>";
      options.desc = "Datei an Claude";
    }
    {
      mode = "n";
      key = "<leader>cy";
      action = "<cmd>ClaudeCodeDiffAccept<CR>";
      options.desc = "Claude-Änderung annehmen";
    }
    {
      mode = "n";
      key = "<leader>cn";
      action = "<cmd>ClaudeCodeDiffDeny<CR>";
      options.desc = "Claude-Änderung ablehnen";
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
