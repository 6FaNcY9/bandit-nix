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
        color_block = c.base02;
        color_aqua = c.base0C;
        color_green = c.base0B;
        color_orange = c.base09;
        color_red = c.base08;
        color_yellow = c.base0A;
      };

      # One line for narrow tmux panes. The directory is a block like the session name in the tmux
      # status line (modules/shared/tmux.conf); everything after it only shows up when it has news.
      #  bandit-nix  main ~⇡1 nix 3s $ _
      add_newline = false;
      format = "$hostname$directory$git_branch$git_status$nix_shell$cmd_duration$character";

      # Only over ssh: on the laptop itself the name is noise.
      hostname = {
        ssh_only = true;
        format = "[$hostname](color_green bold) ";
      };

      # Inside a repo the path starts at the repo, so a worktree shows its own name.
      directory = {
        style = "fg:color_fg0 bg:color_block bold";
        format = "[ $path$read_only ]($style) ";
        truncation_length = 2;
        truncate_to_repo = true;
        read_only = " ro";
      };

      git_branch = {
        style = "color_yellow";
        format = "[$branch]($style) ";
        truncation_length = 20;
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
        # Default is a "$", which reads as a second prompt sign; all worktrees share one stash anyway.
        stashed = "";
        # ( ) hides the segment and its space when the repo is clean.
        format = "([$all_status$ahead_behind]($style) )";
      };

      nix_shell = {
        format = "[nix](color_aqua) ";
      };

      cmd_duration = {
        min_time = 2000;
        format = "[$duration](color_orange) ";
      };

      character = {
        success_symbol = "[\\$](color_green bold)";
        error_symbol = "[\\$](color_red bold)";
        vimcmd_symbol = "[\\$](color_yellow bold)";
      };
    };
  };
}
