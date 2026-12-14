{
  config,
  lib,
  pkgs,
  bandit,
  ...
}: let
  desktop = !(bandit.isPhone or false);
  # Shared memory bridge (Basic Memory on bandit-lab): plain HTTPS MCP, so agents without an MCP client can read and write the notes.
  bm = pkgs.writers.writePython3Bin "bm" {flakeIgnore = ["E501"];} (builtins.readFile ../../../tools/bm.py);
  serenaMcp = pkgs.writeShellApplication {
    name = "serena-mcp";
    text = ''
      # Nix Python applications can populate PYTHONPATH for their own runtime.
      # Do not let those packages override Serena's uv-managed environment.
      unset PYTHONPATH _PYTHON_HOST_PLATFORM _PYTHON_SYSCONFIGDATA_NAME
      export PYTHONNOUSERSITE=1
      export UV_PYTHON_DOWNLOADS=never
      export DOTNET_SYSTEM_GLOBALIZATION_INVARIANT=1

      exec "${config.home.homeDirectory}/.local/bin/serena" "$@"
    '';
  };
in {
  programs = {
    nix-index = {
      enable = true;
    };

    eza.enable = true;
    bat.enable = true;
    # claude-everywhere step 1: sessions that survive SSH drops (laptop only; the phone has Termux's).
    tmux = {
      enable = desktop;
      mouse = true;
      escapeTime = 10;
      historyLimit = 10000;
      # Same letters as kitty (Strg+Shift+…), here with Alt and no prefix. Prefix stays Strg+B.
      extraConfig = ''
        bind -n M-t new-window -c "#{pane_current_path}"
        bind -n M-w confirm-before -p "Fenster schließen? (y/n)" kill-window
        bind -n M-Left previous-window
        bind -n M-Right next-window
        bind -n M-Enter split-window -h -c "#{pane_current_path}"
        bind -n M-d split-window -v -c "#{pane_current_path}"
        bind -n M-o select-pane -t :.+
        bind -n M-Up select-pane -U
        bind -n M-Down select-pane -D
        bind -n S-PageUp copy-mode -u
        # vim letters for panes; Alt, because Ctrl+J/K/L are taken in Claude and the shell (newline, kill line, clear)
        bind -n M-h select-pane -L
        bind -n M-j select-pane -D
        bind -n M-k select-pane -U
        bind -n M-l select-pane -R
        set -g focus-events on
        # a fixed key hint instead of hover tips (a terminal has none)
        set -g status-right-length 90
        set -g status-right "Alt+hjkl Bereich · Alt+←/→ Fenster · Super+h alle Tasten · %H:%M "
      '';
    };

    btop = {
      enable = true;
      settings = {
        vim_keys = true;
        update_ms = 1000;
        proc_tree = false;
        proc_per_core = true;
        show_battery = true;
      };
    };

    zoxide = {
      enable = true;
    };

    fzf = {
      enable = true;
      # Colors managed by Stylix.
    };
  };

  home = {
    file =
      lib.optionalAttrs desktop {
        # Wire docker-compose as a Docker CLI plugin so `docker compose`
        # works with the rootless Docker daemon. User-level path keeps NixOS pure.
        ".config/docker/cli-plugins/docker-compose".source = "${pkgs.docker-compose}/bin/docker-compose";

        # Shared memory bridge (tools/bm.py). force: the hand-placed copy from before the rebuild is replaced.
        ".local/bin/bm" = {
          source = "${bm}/bin/bm";
          force = true;
        };
      }
      // {
        # Serena's Rust backend only searches conventional user-local paths on
        # Linux, not NixOS profile paths. Point it at the real package instead of
        # the rustup proxy, which requires an imperatively selected toolchain.
        ".local/bin/rust-analyzer".source = "${pkgs.rust-analyzer}/bin/rust-analyzer";
      };

    packages =
      [serenaMcp]
      ++ lib.optional desktop pkgs.playwright-driver
      ++ lib.optional desktop pkgs.yazi # file pane of the werkbank (Mod+W)
      ++ [
        pkgs.python313
        pkgs.uv
        pkgs.rustup
        pkgs.go
        pkgs.gopls
      ];
  };
}
