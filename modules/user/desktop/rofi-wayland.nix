{
  config,
  lib,
  pkgs,
  ...
}: let
  colors = config.lib.stylix.colors.withHashtag;
  bg = colors.base00;
  bg1 = colors.base01;
  bg2 = colors.base02;
  fg = colors.base05;
  focus = config.look.focus;
  inherit (config.look) text;
  red = text.base08;
  green = text.base0B;
  # Same font as the keybinds menu, one size for every menu: Stylix popups (also notifications, tooltips).
  menuFont = "JetBrainsMono Nerd Font Mono";
  font = "${menuFont} ${toString config.stylix.fonts.sizes.popups}";
  boldFont = "${menuFont} Bold ${toString config.stylix.fonts.sizes.popups}";
  # ── Shared menu look (same as the keybinds menu: modules/user/desktop/keybinds-menu.nix) ──
  # Every menu (launcher, network, power, Minecraft keys) uses these rules; only
  # width, lines and the accent colour change.
  menuTheme = {
    accent,
    width,
    lines,
    placeholder,
  }: ''
    * {
        background-color: transparent;
        text-color:       ${fg};
        font:             "${font}";
    }
    window {
        background-color: ${bg};
        border:           1px;
        border-color:     ${accent};
        border-radius:    0;
        width:            ${width};
    }
    mainbox { children: [ inputbar, message, listview ]; spacing: 0; }
    inputbar {
        padding:      12px 16px;
        spacing:      10px;
        border:       0 0 1px 0;
        border-color: ${bg2};
        children:     [ prompt, entry ];
    }
    prompt { text-color: ${config.look.focusText}; font: "${boldFont}"; }
    entry  { placeholder: "${placeholder}"; placeholder-color: ${colors.base04}; cursor: text; }
    message { padding: 6px 16px; border: 0 0 1px 0; border-color: ${bg2}; }
    textbox { text-color: ${colors.base04}; }
    listview { padding: 6px; lines: ${toString lines}; scrollbar: false; fixed-height: true; }
    element { padding: 6px 12px; spacing: 10px; border: 0 0 0 4px; border-color: transparent; }
    element.alternate.normal { background-color: ${bg1}; }
    element.normal.urgent, element.alternate.urgent { text-color: ${red}; }
    element.normal.active, element.alternate.active { text-color: ${green}; }
    element.selected.normal, element.selected.urgent, element.selected.active {
        background-color: ${bg2};
        border-color:     ${focus};
    }
    element.selected.urgent { text-color: ${red}; }
    element.selected.active { text-color: ${green}; }
    element-icon { size: 1.4em; }
    /* inherit: otherwise the `*` text-color wins and selected rows lose contrast. */
    element-text { text-color: inherit; highlight: bold ${text.base0A}; vertical-align: 0.5; }
  '';
in {
  xdg.configFile."rofi/themes/retro-eighties.rasi".text = menuTheme {
    accent = colors.base0B;
    width = "62%";
    lines = 14;
    placeholder = "Wort tippen …";
  };

  # Super+D launcher (launcher.nix): terminal feel in the Stylix mono font, `>` prompt,
  # uppercase tabs (Tab switches APPS / WERKZEUGE), rounded frame, compact rows, app icons (GTK icon theme).
  xdg.configFile."rofi/themes/retro-launcher.rasi".text =
    menuTheme {
      accent = focus;
      width = "36em";
      lines = 12;
      placeholder = "_";
    }
    + ''
      * { font: "${config.stylix.fonts.monospace.name} ${toString config.stylix.fonts.sizes.popups}"; }
      window { border: 2px; border-radius: 10px; location: center; anchor: center; }
      mainbox { children: [ mode-switcher, inputbar, listview ]; }
      mode-switcher { padding: 6px 10px 0; spacing: 2px; background-color: ${bg1}; border: 0 0 1px 0; border-color: ${bg2}; }
      button { padding: 3px 10px; text-color: ${colors.base04}; text-transform: uppercase; border: 0 0 2px 0; border-color: transparent; }
      button selected { text-color: ${config.look.focusText}; border-color: ${focus}; }
      inputbar { padding: 8px 14px; children: [ textbox-prompt-colon, entry ]; }
      textbox-prompt-colon { expand: false; str: ">"; text-color: ${config.look.focusText}; }
      listview { padding: 4px; }
      element { padding: 3px 10px; }
      element-text { highlight: bold underline ${text.base0A}; }
    '';

  # Power menu: narrow, red frame as a warning, no search field.
  xdg.configFile."rofi/themes/retro-power.rasi".text =
    menuTheme {
      accent = red;
      width = "16em";
      lines = 5;
      placeholder = "";
    }
    + ''
      window { location: center; anchor: center; }
      inputbar { children: [ prompt ]; border-color: ${red}; }
      prompt { text-color: ${red}; }
    '';

  programs.rofi = {
    enable = true;
    # rofi-wayland has been merged into the main rofi package in this nixpkgs.
    package = pkgs.rofi;
    theme = "retro-eighties";

    settings = {
      inherit font;
      modi = "drun,run,window";
      show-icons = true;
      # rofi wants the theme's folder name ("Gruvbox-Plus-Dark"), not the GTK display name.
      icon-theme = lib.replaceStrings [" "] ["-"] config.gtk.gtk3.extraConfig.gtk-icon-theme-name;
      drun-display-format = "{name}";
      display-drun = "❯";
      display-run = " run";
      display-window = " windows";
      terminal = "${pkgs.kitty}/bin/kitty";
      sort = true;
      matching = "fuzzy";
      tokenize = true;
    };
  };
}
