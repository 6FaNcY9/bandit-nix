#!/usr/bin/env bash
# Test for the bottom line of tmux (modules/user/terminal/tools.nix): however narrow, it shows the session name, the
# counters and a key hint. Own tmux servers, fake HOME, invented counters. Run: tools/tmux-leiste.test.sh TMUX_CONF
# ZEIGEN=1 prints the lines instead of checking them, with colours.
set -euo pipefail
conf=$(realpath "${1:?usage: tmux-leiste.test.sh TMUX_CONF}")
t=$(mktemp -d)
trap 'rm -rf "$t"' EXIT
unset TMUX TMUX_PANE
normal='1 arbeitet · 5 warten · #[fg=red]1 fragt#[default] · '
voll='12 arbeiten · 15 warten · #[fg=red]2 fragen#[default] · 3 fertig · '
fall() { # fall NR COUNTERS NAME WIDTH HINT
  local d=$t/$1 name=$3 zeile soll i
  mkdir -p "$d/.local/bin"
  export HOME=$d TMUX_TMPDIR=$d XDG_CONFIG_HOME=$d/.config
  printf '%s' "${!2}" >"$d/zaehler"
  printf '#!/bin/sh\ncat %s/zaehler\n' "$d" >"$d/.local/bin/arbeit"
  chmod +x "$d/.local/bin/arbeit"
  tmux -L innen -f "$conf" new-session -d -s "$name" -n claude -c "$d" 'sleep 60'
  tmux -L innen set -g status-interval 1
  tmux -L aussen -f /dev/null new-session -d -x "$4" -y 6 "tmux -L innen attach -t '=$name'"
  tmux -L aussen set -g status off
  soll=$(sed 's/#\[[^]]*\]//g' "$d/zaehler")
  for ((i = 0; i < 80; i++)); do # the counters come from a job, a second or so after the first draw
    zeile=$(tmux -L aussen capture-pane -p | tail -n 1)
    [[ $zeile != *"$soll"* ]] || break
    sleep 0.1
  done
  if [[ -n ${ZEIGEN:-} ]]; then
    printf '%s\t%s\t%s\t%s\n' "$2" "$name" "$4" "$(tmux -L aussen capture-pane -p -e | tail -n 1)" >"$d/aus"
  elif [[ $zeile == " ${name:0:10}"* && $zeile == *"$soll$5"* ]]; then
    : >"$d/ok"
  else
    echo "FAIL: $2, $name, $4 columns: $zeile" >"$d/aus"
  fi
  tmux -L aussen kill-server
  tmux -L innen kill-server
}
lang=bandit-nix/head-als-chef-und-automa alle='Alt+m Menü · Alt+s Sitzungen · Alt+a Claude · Alt+0 HEAD' n=0
start() { n=$((n + 1)); (fall "$(printf %02d $n)" "$@") & }
for name in HEAD "$lang"; do
  start normal "$name" 60 'Alt+m'
  for z in normal voll; do
    start "$z" "$name" 84 'Alt+m Menü'
    start "$z" "$name" 180 "$alle"
  done
done
start voll HEAD 124 "$alle"
start voll "$lang" 120 'Alt+m Menü'
wait
cat "$t"/*/aus 2>/dev/null || true
[[ -n ${ZEIGEN:-} ]] || { [[ $(find "$t" -name ok | wc -l) == "$n" ]] && echo "tmux-leiste: all $n cases passed"; }
