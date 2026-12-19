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
      terminal = "tmux-256color";
      baseIndex = 1;
      escapeTime = 10;
      historyLimit = 10000;
      extraConfig =
        builtins.readFile ../../shared/tmux.conf
        + ''
          # left: session name + branch of the pane's folder; right: what the arbeit sessions do (red when one asks),
          # then a fixed key hint instead of hover tips (a terminal has none). #{q:} quotes the path for the shell.
          set -g status-interval 5
          set -g status-left-length 40
          set -g status-left "#S #(git -C #{q:pane_current_path} branch --show-current 2>/dev/null) "
          set -g status-right-length 120
          set -g status-right "#(~/.local/bin/arbeit zeile --tmux 2>/dev/null)Alt+s Sitzungen · Alt+0 HEAD · Super+h alle Tasten · %H:%M "
          # divider line over the full width, no arrows marking the active pane
          set -g pane-border-indicators off
          # plain line on top of each pane; Claude's HUD sits in Claude's own status row (owner 2026-12-17)
          set -g pane-border-status top
          set -g pane-border-format ""
          # line above the window list, same colour as the pane border on top (owner 2026-12-17); run copies the default first line down, ## escapes run's own format pass
          set -g status 2
          set -gu status-format
          run 'tmux set -g "status-format[1]" "$(tmux show -gv "status-format[0]")" \; set -g "status-format[0]" "#[fg=##${config.lib.stylix.colors.base04}]##{R:─,##{client_width}}"'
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
