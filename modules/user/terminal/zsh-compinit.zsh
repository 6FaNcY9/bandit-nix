# compinit reads ~1000 completion files; its dump makes that fast, but it only compares their number.
# The folders are store paths, so their resolved names say exactly when the dump is out of date (~/.grok: its mtime).
() {
  local dump=${XDG_CACHE_HOME:-$HOME/.cache}/zsh/zcompdump key old
  local -a grok
  zmodload -F zsh/stat b:zstat
  zstat -A grok +mtime ~/.grok/completions/zsh 2>/dev/null
  key="$ZSH_VERSION $grok ${(j.:.)${(@)fpath:A}}"
  autoload -U compinit
  [[ -r $dump.key ]] && old=$(<$dump.key)
  if [[ -s $dump && $key == "$old" ]]; then
    compinit -C -d $dump
  else
    mkdir -p ${dump:h}
    command rm -f $dump $dump.zwc $dump.key
    compinit -i -d $dump
    zcompile $dump
    print -r -- $key >$dump.key
  fi
}
