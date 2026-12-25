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
trap 'tmux -L arbeit-test kill-server 2>/dev/null || true; rm -rf "$t"' EXIT
mkdir -p "$t/mit/.local/bin" "$t/ohne"
printf '#!/bin/sh\nexit 0\n' >"$t/mit/.local/bin/arbeit"
chmod +x "$t/mit/.local/bin/arbeit"
keys() { HOME=$1 tmux -L arbeit-test -f "$conf" start-server \; list-keys -T root; tmux -L arbeit-test kill-server 2>/dev/null || true; }

with=$(keys "$t/mit")
for k in M-m M-s M-0 M-z M-n; do
  grep -qE "bind-key +-T root +$k " <<<"$with" || { echo "FAIL: $k missing"; exit 1; }
done
grep -qE 'M-s +display-popup .*arbeit wahl' <<<"$with"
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
echo "tmux-conf: all tests passed"
