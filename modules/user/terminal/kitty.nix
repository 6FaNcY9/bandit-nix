{
  config,
  lib,
  ...
}: let
  colors = config.lib.stylix.colors.withHashtag;
in {
  # Stylix always renders the base16 template: color8 = base02 (unreadable as text), 9-14 = 1-6 and a selection
  # filled with base03. A base24 scheme brings its own bright colours, and its base03 is a text colour.
  # mkAfter: behind Stylix's include, which sits after `settings` in kitty.conf (the last line wins).
  imports = [
    {
      programs.kitty.extraConfig = lib.mkIf (colors.system == "base24") (lib.mkAfter ''
        color0 ${colors.base01}
        color8 ${colors.base03}
        color9 ${colors.base12}
        color10 ${colors.base14}
        color11 ${colors.base13}
        color12 ${colors.base16}
        color13 ${colors.base17}
        color14 ${colors.base15}
        selection_background ${colors.base05}
        selection_foreground ${colors.base00}
      '');
    }
  ];

  programs.kitty = {
    enable = true;

    # Stylix manages base colors and font; tab chrome follows the same palette.
    # so we only configure behavior here

    shellIntegration = {
      enableZshIntegration = true;
      # lets kitty track cwd, mark prompts, jump between commands
      mode = "enabled";
    };

    settings = {
      # i3-like splits inside one kitty window (keys below: right / below).
      enabled_layouts = "splits";

      # ── Ligatures ────────────────────────────────────────────
      # The font's programming ligatures (=>, !=, >=) stay enabled.
      disable_ligatures = "never";

      # ── Scrollback ─────────────────────────────────────────
      scrollback_lines = 10000;
      scrollback_pager_history_size = 0; # Keep terminal history in memory only.

      # ── Cursor ─────────────────────────────────────────────
      cursor_shape = "block";
      cursor_blink_interval = "0.6";
      cursor_trail = 1;

      # ── URL handling ───────────────────────────────────────
      detect_urls = "yes";
      url_style = "curly";
      open_url_with = "xdg-open";

      # ── Mouse ──────────────────────────────────────────────
      mouse_hide_wait = "3.0";
      copy_on_select = "no"; # Copy explicitly to avoid persisting selected secrets.
      focus_follows_mouse = "yes";

      # ── Performance ────────────────────────────────────────
      repaint_delay = 10; # ms — smooth at 100 fps
      input_delay = 3;
      sync_to_monitor = "yes";

      # ── Bell ───────────────────────────────────────────────
      enable_audio_bell = "no";
      visual_bell_duration = "0.0";

      # ── Window ─────────────────────────────────────────────
      window_padding_width = 6;
      hide_window_decorations = "yes";
      confirm_os_window_close = 0; # no "are you sure?" dialog

      # ── Tab bar ────────────────────────────────────────────
      tab_bar_edge = "top";
      tab_bar_style = "separator";
      tab_separator = " ┃ ";
      tab_title_template = "{index}│{title}";
      tab_bar_min_tabs = "2";
      tab_bar_background = colors.base00;
      active_tab_foreground = colors.base00;
      active_tab_background = colors.base0A;
      active_tab_font_style = "bold";
      inactive_tab_foreground = config.look.text.base03;
      inactive_tab_background = colors.base01;
      inactive_tab_font_style = "normal";
      tab_bar_margin_color = colors.base00;

      # ── Misc ───────────────────────────────────────────────
      strip_trailing_spaces = "smart";
      # enable remote control (kitty @ ...) for scripting
      allow_remote_control = "socket-only";
      listen_on = "unix:\${XDG_RUNTIME_DIR}/kitty-{kitty_pid}";
    };

    keybindings = {
      # Font size
      "ctrl+shift+equal" = "change_font_size all +1.0";
      "ctrl+shift+minus" = "change_font_size all -1.0";
      "ctrl+shift+backspace" = "change_font_size all 0";

      # Scrollback
      "ctrl+shift+h" = "show_scrollback";
      "ctrl+shift+g" = "show_last_command_output";

      # Tabs
      "ctrl+shift+t" = "new_tab_with_cwd";
      "ctrl+shift+w" = "close_tab";
      "ctrl+shift+right" = "next_tab";
      "ctrl+shift+left" = "previous_tab";
      "ctrl+shift+l" = "next_tab";
      "ctrl+shift+j" = "previous_tab";
      # Like a browser
      "ctrl+page_up" = "previous_tab";
      "ctrl+page_down" = "next_tab";

      # Windows
      "ctrl+shift+enter" = "launch --location=vsplit --cwd=current";
      # Austrian layout: \ [ ] need AltGr, so letters (d = down, o = other part, i = back).
      "ctrl+shift+d" = "launch --location=hsplit --cwd=current";
      "ctrl+shift+o" = "next_window";
      "ctrl+shift+i" = "previous_window";

      # Hints — open URLs / copy paths without mouse
      "ctrl+shift+e" = "open_url_with_hints";
      "ctrl+shift+p>f" = "kitten hints --type path --program -"; # copy path
      "ctrl+shift+p>l" = "kitten hints --type line --program -"; # copy line

      # Clipboard
      "ctrl+shift+c" = "copy_to_clipboard";
      "ctrl+shift+v" = "paste_from_clipboard";

      # New window/tab in current directory
      "ctrl+shift+n" = "new_os_window_with_cwd";

      # Unicode character picker
      "ctrl+shift+u" = "kitten unicode_input";

      # Config reload
      "ctrl+shift+f5" = "load_config_file";
    };
  };

  # ANSI colours as text: a look whose accents are fill colours (lookRoles)
  # swaps in readable siblings; .override re-derives the -hex keys the template reads.
  stylix.targets.kitty.colors.override = lib.mkIf (config.look.textOnDark != {}) (config.lib.stylix.colors.override config.look.textOnDark);
}
