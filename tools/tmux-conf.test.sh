#!/usr/bin/env bash
# Test for modules/shared/tmux.conf: the arbeit keys exist when arbeit is on PATH, the file still loads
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
mkdir -p "$t/bin"
printf '#!/bin/sh\nexit 0\n' >"$t/bin/arbeit"
chmod +x "$t/bin/arbeit"
keys() { PATH=$1 tmux -L arbeit-test -f "$conf" start-server \; list-keys -T root; tmux -L arbeit-test kill-server 2>/dev/null || true; }

with=$(keys "$t/bin:$PATH")
for k in M-s M-0 M-z M-n; do
  grep -qE "bind-key +-T root +$k " <<<"$with" || { echo "FAIL: $k missing"; exit 1; }
done
grep -qE 'M-s +display-popup .*arbeit wahl' <<<"$with"
grep -qE 'M-z +switch-client -l' <<<"$with"
# the older keys stay
for k in M-t M-w M-Left M-Right M-Enter M-d M-o M-h M-j M-k M-l; do
  grep -qE "bind-key +-T root +$k " <<<"$with" || { echo "FAIL: old key $k gone"; exit 1; }
done
# without arbeit (server tmux): loads, no arbeit keys
without=$(keys "$(dirname "$(command -v tmux)"):/nonexistent")
grep -qE 'bind-key +-T root +M-t ' <<<"$without"
grep -qE 'bind-key +-T root +M-s ' <<<"$without" && { echo "FAIL: M-s without arbeit"; exit 1; }
echo "tmux-conf: all tests passed"
