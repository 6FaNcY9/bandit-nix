# fzf-tab look shared by the laptop (modules/user/terminal/zsh.nix) and the servers (modules/server/zsh.nix).
zstyle ':fzf-tab:*' use-fzf-default-opts yes # FZF_DEFAULT_OPTS carries the Stylix colors
zstyle ':fzf-tab:*' switch-group ',' '.'
zstyle ':fzf-tab:*' continuous-trigger '/' # / accepts a folder and completes inside it
if [[ -n $TMUX ]]; then
  zstyle ':fzf-tab:*' fzf-command ftb-tmux-popup
  zstyle ':fzf-tab:*' popup-min-size 100 20
  zstyle ':fzf-tab:*' fzf-flags --border=sharp --ansi --preview-window=right:55%:wrap
else
  zstyle ':fzf-tab:*' fzf-flags --height=50% --border=sharp --ansi --preview-window=right:55%:wrap
fi
