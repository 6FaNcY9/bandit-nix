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

        ${builtins.readFile ./zsh-optionen.zsh}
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

        ${builtins.readFile ./zsh-funktionen.zsh}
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
