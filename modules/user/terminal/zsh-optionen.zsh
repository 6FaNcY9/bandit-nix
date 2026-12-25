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
zstyle ':completion:*' list-colors ${(s.:.)LS_COLORS}

# cd / zoxide: eza directory preview (fzf-tab-source has no cd source)
zstyle ':fzf-tab:complete:cd:*' fzf-preview \
  'eza -1 --icons --color=always $realpath 2>/dev/null'
zstyle ':fzf-tab:complete:__zoxide_z:*' fzf-preview \
  'eza -1 --icons --color=always $realpath 2>/dev/null || ls -la $realpath 2>/dev/null'
# NOTE: no ':fzf-tab:complete:*:*' here — fzf-tab-source's --complete.zsh
# registers ':fzf-tab:complete:*' as the catch-all using the smarter
# `less ${realpath#-*=}`. A *:* override would silently win over it.
