{
  lib,
  config,
  ...
}: let
  # Accents here are text: the look's readable siblings (look.nix).
  c = config.look.text;
in {
  programs.starship = {
    enable = true;
    enableZshIntegration = true;
    settings = {
      scan_timeout = 100;
      palette = lib.mkForce "stylix";

      palettes.stylix = {
        color_fg0 = c.base05;
        color_bg1 = c.base01;
        # Frame lines: base02 vanishes on a dark look's base00, its dim text colour stays visible.
        color_bg3 =
          if config.look.textOnDark != {}
          then c.base03
          else c.base02;
        color_blue = c.base0D;
        color_aqua = c.base0C;
        color_green = c.base0B;
        color_orange = c.base09;
        color_purple = c.base0E;
        color_red = c.base08;
        color_yellow = c.base0A;
      };

      # ╭─[ bandit ]─[ ~/src/bandit-nix ]─[  main ]─[ ~2⇡1 ]────[ 3s ]
      # ╰─$ _
      format = "[╭─](color_bg3)$hostname$directory$git_branch$git_status$nix_shell$rust$python$nodejs$golang$fill$cmd_duration$line_break[╰─](color_bg3)$character";

      fill = {
        symbol = "─";
        style = "color_bg3";
      };

      hostname = {
        ssh_only = false;
        format = "[\\[ $hostname \\]](color_green bold)[─](color_bg3)";
      };

      username = {
        style_user = "color_green bold";
        style_root = "color_red bold";
        format = "[\\[ $user \\]]($style)[─](color_bg3)";
        show_always = false;
      };

      directory = {
        style = "color_blue bold";
        format = "[\\[ $path$read_only \\]]($style)[─](color_bg3)";
        truncation_length = 4;
        truncate_to_repo = false;
        read_only = " ro";
      };

      git_branch = {
        style = "color_yellow bold";
        format = "[\\[ $symbol$branch \\]]($style)[─](color_bg3)";
        symbol = " ";
      };

      git_status = {
        style = "color_red bold";
        conflicted = "⚡";
        ahead = "⇡\${count}";
        behind = "⇣\${count}";
        diverged = "⇕⇡\${ahead_count}⇣\${behind_count}";
        modified = "~";
        untracked = "?";
        staged = "+";
        deleted = "✘";
        # ( ) hides the box when the repo is clean; it showed as an empty red [  ].
        format = "([\\[ $all_status$ahead_behind \\]]($style)[─](color_bg3))";
      };

      nix_shell = {
        format = "[\\[ nix:$state \\]](color_aqua bold)[─](color_bg3)";
        impure_msg = "impure";
        pure_msg = "pure";
      };

      cmd_duration = {
        min_time = 2000;
        format = "[\\[ $duration \\]](color_orange bold)";
        style = "color_orange bold";
      };

      character = {
        success_symbol = "[\\$](color_green bold)";
        error_symbol = "[\\$](color_red bold)";
        vimcmd_symbol = "[\\$](color_yellow bold)";
      };

      rust = {
        style = "color_orange bold";
        format = "[\\[ $symbol$version \\]]($style)[─](color_bg3)";
      };
      python = {
        style = "color_blue bold";
        format = "[\\[ $symbol$pyenv_prefix$version($virtualenv) \\]]($style)[─](color_bg3)";
      };
      nodejs = {
        style = "color_green bold";
        format = "[\\[ $symbol$version \\]]($style)[─](color_bg3)";
      };
      golang = {
        style = "color_aqua bold";
        format = "[\\[ $symbol$version \\]]($style)[─](color_bg3)";
      };
    };
  };
}
