{
  config,
  pkgs,
  ...
}: let
  rofi = "${config.programs.rofi.package}/bin/rofi";
  wlCopy = "${pkgs.wl-clipboard}/bin/wl-copy";
  notifySend = "${pkgs.libnotify}/bin/notify-send";
  timeout = "${pkgs.coreutils}/bin/timeout";
  colors = config.lib.stylix.colors.withHashtag;
  inherit (config.look) focus text;
  # The keys to know first; shown at the top of the menu, before every other group.
  importantRows = [
    ["Wichtig" "Super+H / F1" "Alle Tasten (dieses Menü)"]
    ["Wichtig" "Super+Return" "Terminal"]
    ["Wichtig" "Super+C" "HEAD: du redest, HEAD verteilt"]
    ["Wichtig" "Super+Strg+C" "Sitzung wählen"]
    ["Wichtig" "cockpit ORDNER" "Cockpit im Ordner (im Terminal tippen)"]
    ["Wichtig" "Super+W" "Werkbank für ein Projekt"]
    ["Wichtig" "Alt+M" "tmux: Menü mit allen tmux-Tasten"]
    ["Wichtig" "Alt+H / J / K / L" "tmux: Teil wechseln (wie vim)"]
    ["Wichtig" "Alt+← / Alt+→" "tmux: Fenster/Projekt wechseln"]
    ["Wichtig" "Alt+T" "tmux: neues Fenster"]
    ["Wichtig" "i (in lage)" "Idee an Claude schicken"]
  ];
  # Static rows for tmux, the browser and IntelliJ (their defaults or tools.nix), as [group keys desc].
  staticRows = [
    ["tmux" "Alt+M" "Menü mit allen tmux-Tasten"]
    ["tmux" "Alt+S" "Sitzung wählen"]
    ["tmux" "Alt+0" "HEAD"]
    ["tmux" "Alt+N" "Nächste Sitzung, die wartet"]
    ["tmux" "Alt+Z" "Zurück zur letzten Sitzung"]
    ["tmux" "Alt+T" "Neues Fenster"]
    ["tmux" "Alt+W" "Fenster schließen"]
    ["tmux" "Alt+← / Alt+→" "Fenster wechseln"]
    ["tmux" "Alt+Enter" "Teilen rechts"]
    ["tmux" "Alt+D" "Teilen unten"]
    ["tmux" "Alt+O" "Nächster Teil"]
    ["tmux" "Alt+H / J / K / L" "Teil links/unten/oben/rechts (wie vim)"]
    ["tmux" "Alt+↑ / Alt+↓" "Teil oben/unten"]
    ["tmux" "Shift+Bild↑" "Zurückscrollen"]
    ["tmux" "Strg+B dann [" "Scrollen (alt)"]
    ["tmux" "Mausrad" "Scrollen"]
    ["Browser" "Strg+T" "Neuer Tab"]
    ["Browser" "Strg+W" "Tab zu"]
    ["Browser" "Strg+Bild↑ / Bild↓" "Tab wechseln"]
    ["Browser" "Strg+Shift+T" "Tab zurückholen"]
    ["Browser" "Strg+L" "Adresszeile"]
    ["Browser" "Strg+F" "Suchen"]
    ["Browser" "Alt+←" "Zurück"]
    ["Browser" "Strg+R" "Neu laden"]
    ["Browser" "Strg+Plus / Minus / 0" "Zoom"]
    ["IntelliJ" "Strg+Shift+A" "Aktion suchen"]
    ["IntelliJ" "Shift Shift" "Überall suchen"]
    ["IntelliJ" "Strg+E" "Zuletzt geöffnet"]
    ["IntelliJ" "Alt+← / Alt+→" "Tab wechseln"]
    ["IntelliJ" "Strg+F4" "Tab zu"]
    ["IntelliJ" "Strg+S" "Speichern"]
    ["IntelliJ" "Strg+/" "Kommentar an/aus"]
    ["IntelliJ" "Alt+Enter" "Schnellhilfe"]
    ["IntelliJ" "Strg+Alt+L" "Formatieren"]
    ["IntelliJ" "Shift+F10" "Starten"]
    ["IntelliJ" "F2" "Nächster Fehler"]
    # RE live decompile debugger (~/src/sec/tools/re-live, http://127.0.0.1:8766/#dbg)
    ["RE live" "n" "nächster Aufruf markieren"]
    ["RE live" "s" "in den Aufruf hinein"]
    ["RE live" "b" "zurück"]
    ["RE live" "k" "KI-Fenster auf/zu"]
    ["RE live" "l" "Lern-Schritt: KI erklärt einen kleinen Schritt (lernpfad.md)"]
    ["RE live" "Rechtsklick" "Debugger-Menü: zeigen, hinein, KI fragen, Befund, kopieren"]
    ["RE live" "Enter" "im KI-Feld: Frage senden"]
    ["RE live" "Esc" "KI-Feld verlassen (dann gehen n/s/b/k wieder)"]
    ["RE live" "Titel ziehen" "Fenster tauschen (KI-Fenster: verschieben)"]
    ["RE live" "Rand ziehen" "Spalte breiter/schmaler"]
    ["RE live" "Doppelklick Titel" "Anordnung zurücksetzen"]
  ];
in {
  home.file.".local/share/keybinds-menu/static.tsv".text =
    pkgs.lib.concatMapStrings (r: pkgs.lib.concatStringsSep "\t" r + "\n") staticRows;
  home.file.".local/share/keybinds-menu/important.tsv".text =
    pkgs.lib.concatMapStrings (r: pkgs.lib.concatStringsSep "\t" r + "\n") importantRows;

  # Searchable keybinding browser: Hyprland binds (generated from bindings.nix)
  # kitty keymap (live) and Neovim keymaps (headless nvim dump, cached) into one
  # rofi menu. Selecting an entry copies the key combo. Bound to SUPER+H, F1 and F2
  # in hyprland/bindings.nix. Own rofi theme in the Stylix palette.
  home.file.".local/share/keybinds-menu/nvim-dump.lua".text = ''
    local modes = {
      n = "Normal",
      v = "Visual",
      x = "Visual",
      s = "Select",
      i = "Insert",
      c = "Command",
      t = "Terminal",
      o = "Operator",
    }
    local lines = {}
    for mode, category in pairs(modes) do
      for _, map in ipairs(vim.api.nvim_get_keymap(mode)) do
        if map.desc and map.desc ~= "" and not map.lhs:match("^<Plug>") then
          lines[#lines + 1] = table.concat({ "Neovim nvim", category .. " " .. map.lhs, map.desc }, "\t")
        end
      end
    end
    -- Built-in keys/commands are not in nvim_get_keymap, so list the common ones here.
    local builtins = {
      { "Normal gt", "Tab: next tab" },
      { "Normal gT", "Tab: previous tab" },
      { "Normal {n}gt", "Tab: go to tab number n" },
      { "Normal <C-W>T", "Tab: move window to new tab" },
      { ":tabnew {file}", "Tab: open new tab" },
      { ":tabclose", "Tab: close tab" },
      { ":tabonly", "Tab: close all other tabs" },
      { ":tabmove {n}", "Tab: move tab to position n" },
      { ":tabs", "Tab: list tabs" },
      { "Normal <C-W>w", "Window: next split" },
      { ":bnext / :bprev", "Buffer: next / previous buffer" },
    }
    for _, b in ipairs(builtins) do
      lines[#lines + 1] = table.concat({ "Neovim nvim", b[1], b[2] }, "\t")
    end
    table.sort(lines)
    vim.fn.writefile(lines, vim.env.OUT)
  '';

  xdg.configFile."rofi/themes/keybinds.rasi".text = ''
    * {
        background-color: transparent;
        text-color:       ${colors.base05};
        font:             "JetBrainsMono Nerd Font Mono ${toString config.stylix.fonts.sizes.popups}";
    }
    window {
        background-color: ${colors.base00};
        border:           3px;
        border-color:     ${colors.base0B};
        border-radius:    4px;
        width:            62%;
    }
    mainbox { children: [ inputbar, message, listview ]; spacing: 0; }
    inputbar {
        padding:      12px 16px;
        spacing:      10px;
        border:       0 0 2px 0;
        border-color: ${colors.base0D};
        children:     [ prompt, entry ];
    }
    prompt { text-color: ${text.base0A}; font: "JetBrainsMono Nerd Font Mono Bold ${toString config.stylix.fonts.sizes.popups}"; }
    entry  { placeholder: "Taste oder Wort tippen …"; placeholder-color: ${colors.base04}; cursor: text; }
    message { padding: 6px 16px; border: 0 0 1px 0; border-color: ${colors.base02}; }
    textbox { text-color: ${colors.base04}; }
    listview { padding: 6px; lines: 14; scrollbar: false; fixed-height: true; }
    element { padding: 6px 12px; border: 0 0 0 4px; border-color: transparent; }
    element.alternate.normal { background-color: ${colors.base01}; }
    element.selected.normal {
        background-color: ${colors.base02};
        border-color:     ${focus};
        text-color:       ${colors.base05};
    }
    element-text { text-color: inherit; highlight: bold ${text.base0A}; }
  '';

  # kitty lists its live keymap (defaults + kitty.conf) through its own Python.
  home.file.".local/share/keybinds-menu/kitty-dump.py".text = ''
    from kitty.config import load_config
    from kitty.types import human_repr_of_single_key
    o = load_config()
    for k, v in o.keyboard_modes[""].keymap.items():
        for x in v:
            print("Kitty", human_repr_of_single_key(k.resolve_kitty_mod(o.kitty_mod), 0), x.definition, sep="\t")
  '';

  home.file.".local/bin/keybinds-menu" = {
    executable = true;
    text = ''
      #!/usr/bin/env bash
      set -euo pipefail

      cache_dir="$HOME/.cache/keybinds-menu"
      mkdir -p "$cache_dir"

      # Hyprland rows are generated from hyprland/bindings.nix at build time.
      hyprland_tsv() { cat "$HOME/.local/share/keybinds-menu/hyprland.tsv"; }

      # ── Neovim: headless keymap dump, cached per config ─────────
      # The cache is invalidated when the nvim binary or the generated
      # ~/.config/nvim/init.lua changes (i.e. after every rebuild that
      # touches the editor config).
      nvim_tsv() {
        local stamp_file="$cache_dir/nvim.stamp"
        local data_file="$cache_dir/nvim.tsv"
        local nvim_bin
        nvim_bin=$(command -v nvim) || return 0
        local stamp
        stamp="$(readlink -f "$HOME/.local/share/keybinds-menu/nvim-dump.lua") $(readlink -f "$nvim_bin") $(readlink -f "$HOME/.config/nvim/init.lua" 2>/dev/null || echo none)"
        if [[ ! -f "$data_file" || ! -f "$stamp_file" || "$(cat "$stamp_file")" != "$stamp" ]]; then
          local tmp="$cache_dir/nvim.tsv.tmp"
          if OUT="$tmp" ${timeout} 20 "$nvim_bin" --headless \
            -c "luafile $HOME/.local/share/keybinds-menu/nvim-dump.lua" \
            -c "qa!" </dev/null &>/dev/null \
            && [[ -s "$tmp" ]]; then
            mv "$tmp" "$data_file"
            printf '%s' "$stamp" > "$stamp_file"
          fi
        fi
        [[ -f "$data_file" ]] && cat "$data_file" || true
      }

      # ── Kitty: live keymap, fast enough to skip a cache ──────
      kitty_tsv() {
        command -v kitty >/dev/null || return 0
        ${timeout} 5 kitty +runpy "exec(open('$HOME/.local/share/keybinds-menu/kitty-dump.py').read())" 2>/dev/null \
          | sed 's/kitty_mod+//' || true
      }

      # tmux, browser, IntelliJ: static rows from keybinds-menu.nix.
      static_tsv() { cat "$HOME/.local/share/keybinds-menu/static.tsv"; }
      important_tsv() { cat "$HOME/.local/share/keybinds-menu/important.tsv"; }

      # ── Merge (Wichtig first, then Hyprland in group order, Kitty, Neovim, static), show in rofi ──
      mapfile -t rows < <({ important_tsv; hyprland_tsv; kitty_tsv; nvim_tsv; static_tsv; })
      if ((''${#rows[@]} == 0)); then
        ${notifySend} -a keybinds-menu "No keybindings found"
        exit 1
      fi

      display=()
      keys=()
      for row in "''${rows[@]}"; do
        IFS=$'\t' read -r group combo action <<< "$row"
        # Pad by characters, not bytes (Arbeitsflächen has an umlaut).
        display+=("$(printf '%s%*s %s%*s %s' "$group" $((15 - ''${#group})) "" "$combo" $((28 - ''${#combo})) "" "$action")")
        keys+=("$combo")
      done

      idx=$(printf '%s\n' "''${display[@]}" | ${rofi} -dmenu -i -p "Tasten" -mesg "tippen = suchen   Enter = kopieren   Esc = zu" -format i -theme keybinds -no-show-icons) || exit 0
      [[ -n "$idx" ]] || exit 0

      printf '%s' "''${keys[$idx]}" | ${wlCopy}
      ${notifySend} -a keybinds-menu "Keybinding copied" "''${keys[$idx]}"
    '';
  };
}
