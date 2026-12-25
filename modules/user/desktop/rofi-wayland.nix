{
  config,
  lib,
  pkgs,
  ...
}: let
  colors = config.lib.stylix.colors.withHashtag;
  bg = colors.base00;
  bg2 = colors.base02;
  fg = colors.base05;
  focus = config.look.focus;
  inherit (config.look) selected text;
  red = text.base08;
  green = text.base0B;
  # Same font as the keybinds menu, one size for every menu: Stylix popups (also notifications, tooltips).
  menuFont = "JetBrainsMono Nerd Font Mono";
  font = "${menuFont} ${toString config.stylix.fonts.sizes.popups}";
  boldFont = "${menuFont} Bold ${toString config.stylix.fonts.sizes.popups}";
  rund = "${toString config.look.rund}px";
  # ── Shared menu look (owner 2026-12-25: like dwm's line at the bar, the list folds open below it) ──
  # Every menu (launcher, network, power, Minecraft keys) uses these rules; only
  # width, lines and the accent colour change. Flat, dense, the selected row is filled.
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
        border:           2px;
        border-color:     ${accent};
        border-radius:    ${rund};
        location:         northwest;
        anchor:           northwest;
        x-offset:         10px;
        y-offset:         4px;
        width:            ${width};
    }
    mainbox { children: [ inputbar, message, listview ]; spacing: 0; }
    inputbar {
        padding:      6px 12px;
        spacing:      10px;
        border:       0 0 1px 0;
        border-color: ${bg2};
        children:     [ prompt, entry ];
    }
    prompt { text-color: ${config.look.focusText}; font: "${boldFont}"; }
    entry  { placeholder: "${placeholder}"; placeholder-color: ${colors.base04}; cursor: text; }
    message { padding: 4px 12px; border: 0 0 1px 0; border-color: ${bg2}; }
    textbox { text-color: ${colors.base04}; }
    listview { padding: 4px; lines: ${toString lines}; scrollbar: false; fixed-height: false; dynamic: true; }
    element { padding: 2px 8px; spacing: 10px; border-radius: ${rund}; }
    element.normal.urgent, element.alternate.urgent { text-color: ${red}; }
    element.normal.active, element.alternate.active { text-color: ${green}; }
    element.selected.normal, element.selected.urgent, element.selected.active {
        background-color: ${selected.fill};
        text-color:       ${selected.text};
    }
    element-icon { size: 1.4em; }
    /* inherit: otherwise the `*` text-color wins and selected rows lose contrast. */
    element-text { text-color: inherit; highlight: bold underline; vertical-align: 0.5; }
  '';
in {
  xdg.configFile."rofi/themes/retro-eighties.rasi".text = menuTheme {
    accent = colors.base0B;
    width = "62%";
    lines = 10;
    placeholder = "Wort tippen …";
  };

  # Super+D launcher (launcher.nix): terminal feel in the Stylix mono font, `>` prompt,
  # tabs at the right end (Tab switches apps / werkzeuge), compact rows, app icons (GTK icon theme).
  xdg.configFile."rofi/themes/retro-launcher.rasi".text =
    menuTheme {
      accent = focus;
      width = "36em";
      lines = 10;
      placeholder = "_";
    }
    + ''
      * { font: "${config.stylix.fonts.monospace.name} ${toString config.stylix.fonts.sizes.popups}"; }
      inputbar { children: [ textbox-prompt-colon, entry, mode-switcher ]; }
      mode-switcher { expand: false; spacing: 4px; }
      button { padding: 0 8px; text-color: ${colors.base04}; border-radius: ${rund}; }
      button selected { background-color: ${bg2}; text-color: ${fg}; }
      textbox-prompt-colon { expand: false; str: ">"; text-color: ${config.look.focusText}; }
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
      window { location: center; anchor: center; x-offset: 0; y-offset: 0; }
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
