{
  # Same tmux as the laptop (modules/shared/tmux.conf); also imported by hosts/bandit-pi.
  programs.tmux = {
    enable = true;
    terminal = "tmux-256color";
    baseIndex = 1;
    escapeTime = 10;
    historyLimit = 10000;
    extraConfig =
      builtins.readFile ../shared/tmux.conf
      + ''
        # host name in red on the left: a server tmux nested in the laptop's is obvious
        set -g status-left-length 30
        set -g status-left "#[bg=red,fg=black,bold] #h #[default] "
        set -g status-right "Strg+B hier · %H:%M "
        # as at the end of the shared file, now also after the lines above
        source-file -q ~/.config/tmux/eigen.conf
      '';
  };
}
