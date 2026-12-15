{
  config,
  lib,
  pkgs,
  inputs,
  bandit,
  ...
}: let
  # Accents here are text: the look's readable siblings (look.nix).
  colors = config.look.text;
  sharedAliases = import ./aliases.nix {inherit bandit;};
in {
  # lesspipe hands each file to ~/.lessfilter first: fzf-tab-source's filter (dir → eza, image → chafa
  # symbols, which work in tmux and over SSH, pdf → pdftotext, json → jq, …) for the fzf-tab previews.
  home.file.".lessfilter" = {
    executable = true;
    text = ''
      #!/usr/bin/env bash
      PATH=${pkgs.file}/bin:$PATH exec ${inputs.fzf-tab-source}/bin/lessfilter "$@" # it needs `file`
    '';
  };
  home.packages = [pkgs.chafa];

  programs = {
    # ─── Zsh ──────────────────────────────────────────────────────
    zsh = {
      enable = true;
      dotDir = "${config.xdg.configHome}/zsh";
      autosuggestion.enable = true;

      syntaxHighlighting = {
        enable = true;
        styles = {
          comment = "fg=${colors.base03}";
        };
      };

      enableCompletion = true;

      historySubstringSearch = {
        enable = true;
        searchUpKey = ["^P" "^[[A"]; # ctrl-p + up-arrow
        searchDownKey = ["^N" "^[[B"]; # ctrl-n + down-arrow
      };

      history = {
        size = 100000;
        save = 100000;
        path = "${config.xdg.stateHome}/zsh/history";
        ignoreDups = true;
        share = true;
        extended = true;
        ignoreSpace = true;
      };

      plugins = [
        # Auto-close (), [], {}, "", ''
        {
          name = "autopair";
          src = pkgs.zsh-autopair;
          file = "share/zsh/zsh-autopair/autopair.zsh";
        }
        # Remind when a defined alias exists for a typed command
        {
          name = "you-should-use";
          src = pkgs.zsh-you-should-use;
          file = "share/zsh/plugins/you-should-use/you-should-use.plugin.zsh";
        }
        # Keep zsh config inside nix-shell / nix develop
        {
          name = "nix-shell";
          src = pkgs.zsh-nix-shell;
          file = "share/zsh/plugins/zsh-nix-shell/nix-shell.plugin.zsh";
        }
      ];

      # fzf-tab must be loaded after compinit — hook into completionInit
      completionInit = ''
        # grok completions (installed outside nix under ~/.grok)
        fpath=(${config.home.homeDirectory}/.grok/completions/zsh $fpath)
        mkdir -p ${config.xdg.cacheHome}/zsh
        autoload -U compinit && compinit -i -d ${config.xdg.cacheHome}/zsh/zcompdump
        source ${pkgs.zsh-fzf-tab}/share/fzf-tab/fzf-tab.plugin.zsh
        # fzf-tab-source: extra completions (git, systemd, cargo, pip, etc.)
        source ${inputs.fzf-tab-source}/fzf-tab-source.plugin.zsh
      '';

      shellAliases =
        sharedAliases
        // {
          # zsh-only helpers
          nrs = "sudo nixos-rebuild switch --flake .#bandit";
          nrt = "sudo nixos-rebuild test --flake .#bandit";
          nfc = "nix flake check --no-update-lock-file";
          gst = "git status";
          gcm = "git commit -m";
          gco = "git checkout";
          gpsh = "git push";
          jfu = "journalctl -fu";
          jb = "journalctl -b";
          sc = "systemctl";
          scu = "systemctl --user";
          rm = "rm -i";
          cp = "cp -i";
          mv = "mv -i";
          # zsh-specific helpers
          reload = "exec zsh";
          paths = "echo $PATH | tr ':' '\n'";
        };

      initContent = lib.mkAfter ''
        # you-should-use: typing git in full is fine, no reminder of the `g` alias
        YSU_IGNORED_ALIASES=("g")

        # ── Extra completions (~150 tools) ───────────────────
        fpath+=(${pkgs.zsh-completions}/share/zsh/site-functions)

        # ── Emacs mode ────────────────────────────────────────
        bindkey -e
        bindkey '^[[1;5D' backward-word   # Ctrl+Left
        bindkey '^[[1;5C' forward-word    # Ctrl+Right
        bindkey '^[[3;5~' kill-word       # Ctrl+Delete
        bindkey '^H' backward-kill-word   # Ctrl+Backspace (kitty sends ^H; plain Backspace is ^?)
        # fzf history widget (ctrl-r) — source only key-bindings, not completion
        # (completion is handled by fzf-tab loaded in completionInit above)
        [[ -f ${pkgs.fzf}/share/fzf/key-bindings.zsh ]] && source ${pkgs.fzf}/share/fzf/key-bindings.zsh

        # ── Zsh options ───────────────────────────────────────
        setopt AUTO_CD
        setopt GLOB_DOTS
        setopt NO_BEEP
        setopt INTERACTIVE_COMMENTS

        # ── fzf-tab tweaks ────────────────────────────────────
        # Disable built-in menu so fzf-tab owns completion display entirely
        zstyle ':completion:*' menu no
        # Named groups — required for fzf-tab-source $group-based preview branches
        # (git-checkout, journalctl, ps, ip, etc. all switch on $group)
        zstyle ':completion:*' group-name ""
        # Coloured entries in completion lists
        zstyle ':completion:*' list-colors ''${(s.:.)LS_COLORS}

        # cd / zoxide: eza directory preview (fzf-tab-source has no cd source)
        zstyle ':fzf-tab:complete:cd:*' fzf-preview \
          'eza -1 --icons --color=always $realpath 2>/dev/null'
        zstyle ':fzf-tab:complete:__zoxide_z:*' fzf-preview \
          'eza -1 --icons --color=always $realpath 2>/dev/null || ls -la $realpath 2>/dev/null'
        # NOTE: no ':fzf-tab:complete:*:*' here — fzf-tab-source's --complete.zsh
        # registers ':fzf-tab:complete:*' as the catch-all using the smarter
        # `less ''${realpath#-*=}`. A *:* override would silently win over it.

        # lesspipe: lets `less` open archives, images, etc. in fzf previews
        export LESSOPEN="|${pkgs.lesspipe}/bin/lesspipe.sh %s"

        ${builtins.readFile ../../shared/fzf-tab.zsh}

        # ── Colored man pages via bat ─────────────────────────
        export MANPAGER="sh -c 'col -bx | bat -l man -p'"
        export MANROFFOPT="-c"

        # ── Greeting — top-level shell only, not nested/exec zsh ─
        if [[ $- == *i* && $SHLVL -eq 1 ]]; then
          nixver=$(nixos-version 2>/dev/null | cut -d' ' -f1)
          kern=$(uname -r)
          print ""
          print -P "%F{${colors.base0A}}  λ  bandit · NixOS $nixver%f"
          print -P "%F{${colors.base03}}  kernel $kern  ·  zsh $ZSH_VERSION%f"
          print ""
        fi

        # ── cachix: inject token from sops secret ─────────────
        cachix() {
          if [[ -r /run/secrets/cachix-secret ]]; then
            CACHIX_AUTH_TOKEN=$(< /run/secrets/cachix-secret) command cachix "$@"
          else
            command cachix "$@"
          fi
        }

        # ── shodan: init from sops secret on first use; the CLI only ──────
        # ── reads ~/.config/shodan/api_key (no env-var support). ──────────
        # ── PYTHONWARNINGS hides the pkg_resources deprecation warning ────
        # ── from the setuptools_80 pin ────────────────────────────────────
        shodan() {
          if [[ ! -s ~/.shodan/api_key && ! -s ~/.config/shodan/api_key && -r /run/secrets/shodan-api-key ]]; then
            command shodan init "$(< /run/secrets/shodan-api-key)"
          fi
          PYTHONWARNINGS="ignore::UserWarning" command shodan "$@"
        }

        # ── Context7 API key from sops (read by MCP clients via bearerTokenEnvVar) ──
        if [[ -r /run/secrets/context7_api_key ]]; then
          export CONTEXT7_API_KEY="$(< /run/secrets/context7_api_key)"
        fi

        # ── Cloudflare API token from sops (REST API via curl) ──
        if [[ -r /run/secrets/cloudflare-api-key ]]; then
          export CLOUDFLARE_API_TOKEN="$(< /run/secrets/cloudflare-api-key)"
        fi

        # ── Venice API key from sops (venice CLI) ──
        if [[ -r /run/secrets/venice_api_key ]]; then
          export VENICE_API_KEY="$(< /run/secrets/venice_api_key)"
        fi

        # ── Kimi Code — TokenRouter secondary model ───────────────
        export KIMI_CODE_EXPERIMENTAL_SECONDARY_MODEL=1

        # ── ccraw: Claude Code straight to Anthropic, without the ccr/LiteLLM router env ──
        # -u CLAUDECODE: a tmux server started from a Claude session (zeig) passes it on, and Claude then refuses to start.
        # In a one-pane tmux window it first opens a shell below Claude's status line (zeig types into that {bottom} pane).
        ccraw() {
          if [[ -n $TMUX && $(tmux display -p -t "$TMUX_PANE" '#{window_panes}') == 1 ]]; then
            tmux split-window -d -v -l 8 -t "$TMUX_PANE" -c "$PWD"
          fi
          env -u CLAUDECODE -u ANTHROPIC_BASE_URL -u ANTHROPIC_AUTH_TOKEN -u ANTHROPIC_MODEL -u ANTHROPIC_DEFAULT_HAIKU_MODEL -u ANTHROPIC_DEFAULT_SONNET_MODEL -u ANTHROPIC_DEFAULT_OPUS_MODEL -u ANTHROPIC_SMALL_FAST_MODEL -u CLAUDE_CODE_SUBAGENT_MODEL -u CLAUDE_CONFIG_DIR -u ANTHROPIC_API_KEY claude --model opus --dangerously-skip-permissions "$@"
        }

        # ── nsp: open a nix shell with nixpkgs packages ──────
        nsp() {
          if [[ $# -eq 0 ]]; then
            print "Usage: nsp <package> [package ...]" >&2
            return 1
          fi

          local packages=()
          local package

          for package in "$@"; do
            packages+=("nixpkgs#$package")
          done

          NIXPKGS_ALLOW_UNFREE=1 nix shell --impure "''${packages[@]}"
        }

        # ── cb: copy file/stdin to clipboard ──────────────────
        cb() {
          if [[ $# -eq 0 ]]; then
            ${pkgs.wl-clipboard}/bin/wl-copy
          elif [[ -f "$1" ]]; then
            ${pkgs.wl-clipboard}/bin/wl-copy < "$1"
          else
            print "cb: '$1' is not a file" >&2
            return 1
          fi
        }

        # Load after nix-index so Kimi can wrap its command-not-found handler.
        source ${inputs.zsh-kimi-cli}/kimi-cli.plugin.zsh
      '';
    };

    # ── Enable zsh integrations for shell tools ──────────────────
    zoxide.enableZshIntegration = true;
    nix-index.enableZshIntegration = true;

    # fzf: key-bindings sourced manually in initContent to avoid loading
    # fzf's completion.zsh (conflicts with fzf-tab)
    fzf.enableZshIntegration = false;
  };
}
