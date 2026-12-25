#!/usr/bin/env bash
# Test for modules/shared/tmux.conf: the arbeit keys exist when ~/.local/bin/arbeit does, the file still loads
# without it (bandit-lab, bandit-pi), and the older keys stay. A real tmux on a private socket.
# Run: tools/tmux-conf.test.sh [modules/shared/tmux.conf]
set -euo pipefail
trap 'echo "FAIL at line $LINENO" >&2' ERR
here=$(cd "$(dirname "$0")" && pwd)
conf=$(realpath "${1:-$here/../modules/shared/tmux.conf}")
t=$(mktemp -d)
export TMUX_TMPDIR=$t
unset TMUX
trap 'tmux -L aussen kill-server 2>/dev/null || true; tmux -L arbeit-test kill-server 2>/dev/null || true; rm -rf "$t"' EXIT
mkdir -p "$t/mit/.local/bin" "$t/ohne"
printf '#!/bin/sh\nexit 0\n' >"$t/mit/.local/bin/arbeit"
chmod +x "$t/mit/.local/bin/arbeit"
keys() { HOME=$1 tmux -L arbeit-test -f "$conf" start-server \; list-keys -T root; tmux -L arbeit-test kill-server 2>/dev/null || true; }

with=$(keys "$t/mit")
for k in M-m M-s M-0 M-z M-n; do
  grep -qE "bind-key +-T root +$k " <<<"$with" || { echo "FAIL: $k missing"; exit 1; }
done
grep -qE 'M-s +if-shell .*arbeit _menue .*display-popup .*arbeit wahl' <<<"$with"
grep -qE 'M-z +switch-client -l' <<<"$with"
# the older keys stay
for k in M-t M-w M-Left M-Right M-Enter M-d M-o M-h M-j M-k M-l; do
  grep -qE "bind-key +-T root +$k " <<<"$with" || { echo "FAIL: old key $k gone"; exit 1; }
done
# the window title is the session name: the desktop bar finds a session by it
titel=$(tmux -L arbeit-test -f "$conf" start-server \; show-options -g; tmux -L arbeit-test kill-server 2>/dev/null || true)
grep -qx 'set-titles on' <<<"$titel"
grep -qxE 'set-titles-string "?#S"?' <<<"$titel"
# without arbeit (server tmux): loads, no arbeit keys
without=$(keys "$t/ohne")
grep -qE 'bind-key +-T root +M-t ' <<<"$without"
grep -qE 'bind-key +-T root +M-s ' <<<"$without" && { echo "FAIL: M-s without arbeit"; exit 1; }
# the menu: every letter in it is also bound with Alt (it teaches the keys), except r and b; Enter must stay free to pick a row
grep -qE 'M-m +display-menu ' <<<"$without"
grep -E 'M-m +display-menu ' <<<"$without" | grep -qE '" Enter ' && { echo "FAIL: Enter is a menu key"; exit 1; }
for k in s 0 n z t w Left Right d o; do
  grep -qE "bind-key +-T root +M-$k " <<<"$with" || { echo "FAIL: menu letter $k has no Alt key"; exit 1; }
done
# session rows only where arbeit is installed
zeilen() { HOME=$1 tmux -L arbeit-test -f "$conf" new-session -d \; run-shell 'sleep 0.3' \; display -p '#{?@arbeit,da,weg}'; tmux -L arbeit-test kill-server 2>/dev/null || true; }
[[ $(zeilen "$t/mit") == da ]]
[[ $(zeilen "$t/ohne") == weg ]]

# Alt+s, and s in the menu of Alt+m, pressed in a real client: a terminal on the desktop asks the bar, one over SSH or without
# the bar gets the picker. The real arbeit decides (_menue), hyprctl is a stub; the tmux server itself has no desktop.
mkdir -p "$t/stub"
printf '#!/bin/sh\nif [ "$1" = dispatch ]; then echo menue >>"%s/log"; else cat "%s/leiste"; fi\n' "$t" "$t" >"$t/stub/hyprctl"
printf '#!/bin/sh\n[ "$1" = _menue ] || { echo "$1" >>"%s/log"; exit 0; }\nexec bash "%s" "$@"\n' "$t" "$here/arbeit" >"$t/mit/.local/bin/arbeit"
chmod +x "$t/stub/hyprctl"
taste() { # taste BAR KEYS ENV...: a client with ENV presses KEYS; prints what came of it
  local tasten k i
  echo "$1" >"$t/leiste"
  read -ra tasten <<<"$2"
  shift 2
  : >"$t/log"
  env -u WAYLAND_DISPLAY -u HYPRLAND_INSTANCE_SIGNATURE HOME="$t/mit" PATH="$t/stub:$PATH" ARBEIT_STATE="$t/state" \
    tmux -L arbeit-test -f "$conf" new-session -d -s innen 'sleep 60'
  env -u WAYLAND_DISPLAY -u HYPRLAND_INSTANCE_SIGNATURE -u SSH_CONNECTION -u SSH_CLIENT -u SSH_TTY tmux -L aussen -f /dev/null new-session -d -x 100 -y 40 \
    env -u TMUX "$@" tmux -L arbeit-test attach -t innen
  for ((i = 0; i < 50; i++)); do [[ -z $(tmux -L arbeit-test list-clients) ]] || break; sleep 0.1; done
  for k in "${tasten[@]}"; do sleep 0.3; tmux -L aussen send-keys "$k"; done
  for ((i = 0; i < 50; i++)); do [[ ! -s $t/log ]] || break; sleep 0.1; done
  sleep 0.3 # not both
  tmux -L aussen kill-server
  tmux -L arbeit-test kill-server
  paste -sd' ' "$t/log"
}
da="quickshell:sitzungen -> Menü" hier=(WAYLAND_DISPLAY=wayland-1 HYPRLAND_INSTANCE_SIGNATURE=x)
for k in M-s "M-m s"; do
  for fall in "menue|$da|" "wahl|none|" "wahl|$da|SSH_CONNECTION=192.0.2.7 1 192.0.2.8 22"; do
    IFS='|' read -r soll leiste ssh <<<"$fall"
    ist=$(taste "$leiste" "$k" "${hier[@]}" ${ssh:+"$ssh"})
    [[ $ist == "$soll" ]] || { echo "FAIL: $k with '$leiste' '$ssh': '$ist', expected '$soll'"; exit 1; }
  done
done
[[ $(taste "$da" M-s TERM=xterm) == wahl ]] || { echo "FAIL: a client without a desktop got the menu"; exit 1; }
echo "tmux-conf: all tests passed"
