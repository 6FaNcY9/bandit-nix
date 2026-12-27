{
  config,
  lib,
  pkgs,
  bandit,
  ...
}: let
  desktop = !(bandit.isPhone or false);
  inherit (import ../../../tools {inherit pkgs;}) bm;
  farbe = config.lib.stylix.colors.withHashtag;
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
          set -g @akzent "${config.look.focus}"
          set -g @flaeche "${farbe.base01}"
          # base09, 0B, 0C: as `flaechen` in modules/user/desktop/leiste/konfig.nix
          set -g @sitzung "${config.look.text.base09}"
          set -g @fenster "${config.look.text.base0B}"
          set -g @teilen "${config.look.text.base0C}"
          set -g @achtung "${config.look.text.base0A}"
          set -g @gut "${config.look.text.base0B}"
          set -g @blau "${config.look.text.base0D}"
          set -g @fehler "${config.look.text.base08}"
          set -g @leise "${config.look.text.base04}"
          set -g @text "${farbe.base05}"
          set -g @block "${farbe.base02}"
          # Left: session name, then the branch of the pane's folder. Right: what the arbeit sessions do, key hints
          # (a terminal has no hover tips), time. tmux cuts off the START of the right side when a line is full, which
          # is where the counters are (owner 2026-12-25, 84 columns). So a narrow terminal gets less: long names are
          # shortened, branch and time go, and of the hints only the menu stays, which leads to all the others.
          # A question is red and bold, it needs the owner. #{q:} quotes for the shell.
          set -g status-interval 5
          set -g status-left-length 70
          set -g status-left "#[fg=${farbe.base05},bg=${farbe.base02},bold] #{?#{e|<:#{client_width},70},#{=/12/…:session_name},#{?#{e|<:#{client_width},100},#{=/20/…:session_name},#{session_name}}} #[default] #{?#{e|<:#{client_width},160},,#[fg=${farbe.base04}]#(git -C #{q:pane_current_path} branch --show-current 2>/dev/null)#[default] }"
          set -g status-right-length 120
          set -g status-right "#(~/.local/bin/arbeit zeile --tmux 2>/dev/null | sed 's/fg=red/fg=#${farbe.base08},bold/')#[fg=${farbe.base04}]#{?#{e|<:#{client_width},70},Alt+m ,#{?#{e|<:#{e|-:#{client_width},#{n:session_name}},120},Alt+m Menü ,Alt+m Menü · Alt+s Sitzungen · Alt+a Claude · Alt+0 HEAD }}#{?#{e|<:#{client_width},90},,· %H:%M }"
          # one window needs no list when it is tight
          set -g window-status-format "#{?#{&&:#{e|<:#{client_width},100},#{==:#{session_windows},1}},,#I:#W#{?window_flags,#{window_flags}, }}"
          set -g window-status-current-format "#{?#{&&:#{e|<:#{client_width},100},#{==:#{session_windows},1}},,#[bold]#I:#W#{?window_flags,#{window_flags}, }}"
          # divider line over the full width, no arrows marking the active pane
          set -g pane-border-indicators off
          # plain line on top of each pane; Claude's HUD sits in Claude's own status row (owner 2026-12-17)
          set -g pane-border-status top
          set -g pane-border-format ""
          # line above the window list, same colour as the pane border on top (owner 2026-12-17); run copies the default first line down, ## escapes run's own format pass
          set -g status 2
          set -gu status-format
          run 'tmux set -g "status-format[1]" "$(tmux show -gv "status-format[0]")" \; set -g "status-format[0]" "#[fg=##${config.lib.stylix.colors.base04}]##{R:─,##{client_width}}"'
          # as at the end of the shared file, now also after the lines above
          source-file -q ~/.config/tmux/eigen.conf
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

    # The exported FZF_DEFAULT_OPTS is inherited from the login; new shells take the colours of the active palette.
    zsh.initContent = lib.mkIf (config.home.sessionVariables ? FZF_DEFAULT_OPTS) "export FZF_DEFAULT_OPTS=${lib.escapeShellArg config.home.sessionVariables.FZF_DEFAULT_OPTS}";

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
