#!/usr/bin/env bash
# Test for cockpit: a real tmux server in a private socket dir, stubs for hyprctl, kitty, rofi, ki and lage.
# Run: tools/cockpit.test.sh <built cockpit script>
set -euo pipefail
trap 'echo "FAIL at line $LINENO" >&2' ERR
script=$(realpath "${1:?usage: cockpit.test.sh <built cockpit script>}")
t=$(mktemp -d)
export TMUX_TMPDIR=$t/tmx HOME=$t/home LOG=$t/log COCKPIT_SRC=$t/home/src COCKPIT_KITTY=$t/bin/kitty COCKPIT_ROFI=$t/bin/rofi COCKPIT_LAGE=$t/bin/lage
unset TMUX TMUX_PANE CLIENTS
trap 'tmux kill-server 2>/dev/null || true; rm -rf "$t"' EXIT
mkdir -p "$TMUX_TMPDIR" "$t/bin" "$HOME/.local/bin" "$COCKPIT_SRC/repo/.git" "$COCKPIT_SRC/wt" "$COCKPIT_SRC/sec/re/box1" "$COCKPIT_SRC/sec/live/b.c" "$t/my.proj"
echo "gitdir: elsewhere" >"$COCKPIT_SRC/wt/.git" # a worktree, not offered
printf '#!/bin/sh\nexec sleep 600\n' >"$HOME/.local/bin/ki"
printf '#!/bin/sh\nexec sleep 600\n' >"$t/bin/lage"
cat >"$t/bin/hyprctl" <<'FAKE'
#!/bin/sh
case $1 in
  clients) printf '%s\n' "${CLIENTS:-[]}" ;;
  dispatch) echo "dispatch $2" >>"$LOG" ;;
esac
FAKE
printf '#!/bin/sh\necho "kitty $*" >>"$LOG"\n' >"$t/bin/kitty"
printf '#!/bin/sh\ncat >"$LOG.rofi"\nprintf "%%s" "$PICK"\n' >"$t/bin/rofi"
chmod +x "$t"/bin/* "$HOME/.local/bin/ki"
export PATH=$t/bin:$PATH
: >"$LOG"
die() { echo "FAIL: $*" >&2; exit 1; }
paths() { tmux list-panes -t "sicht:$1" -F '#{pane_current_path}' | sort -u; } # paths <window>: the folders of its panes
count() { tmux display -p -t "sicht:$1" '#{window_panes}'; }
current() { tmux display -p -t sicht '#W'; }
kitty_lines() { local i; for i in {1..40}; do [[ $(grep -c '^kitty' "$LOG" || true) -ge $1 ]] && break; sleep 0.05; done; grep -c '^kitty' "$LOG" || true; }

# test_plain: no cockpit window yet; window zeig in $HOME with Claude, lage and the shell; one kitty attaches
"$script"
[[ $(count zeig) == 3 && $(paths zeig) == "$HOME" ]] || die "zeig: $(count zeig) $(paths zeig)"
[[ $(kitty_lines 1) == 1 ]] && grep -q '^kitty --class cockpit .*attach -t sicht' "$LOG"

# test_dir: with the cockpit window open, a folder gets its own window (dots made safe), focus only, no second kitty
export CLIENTS='[{"class":"cockpit","address":"0xabc"}]'
"$script" "$t/my.proj"
[[ $(count my_proj) == 3 && $(paths my_proj) == "$(realpath "$t/my.proj")" && $(current) == my_proj ]] || die "dir: $(count my_proj) $(paths my_proj)"
grep -q 'dispatch .*address:0xabc' "$LOG" && [[ $(kitty_lines 1) == 1 ]]
"$script" "$t/my.proj"; [[ $(count my_proj) == 3 ]] # again: no extra panes

# test_pick: main checkouts and lab folders, worktrees left out; the pick opens its window
PICK=sec/re/box1 "$script" --pick
[[ $(<"$LOG.rofi") == $'repo\nsec/re/box1\nsec/live/b.c' ]] || die "pick list: $(cat "$LOG.rofi")"
[[ $(count box1) == 3 && $(paths box1) == "$COCKPIT_SRC/sec/re/box1" && $(current) == box1 ]]

# test_pick_cancel: nothing picked, nothing changes
before=$(tmux list-windows -t sicht -F '#W' | tr '\n' ' ')
PICK= "$script" --pick
[[ $(tmux list-windows -t sicht -F '#W' | tr '\n' ' ') == "$before" && $(current) == box1 ]]

# test_plain_with_window: no argument and the cockpit open: focus it, keep the current tmux window
"$script"; [[ $(current) == box1 ]]

# test_socket_dir: without TMUX_TMPDIR (Hyprland's env) the server lives in XDG_RUNTIME_DIR, as for the shells
tmux kill-server; : >"$LOG"; unset CLIENTS
mkdir -p "$t/run"; (unset TMUX_TMPDIR; XDG_RUNTIME_DIR=$t/run "$script")
[[ -S $t/run/tmux-$(id -u)/default ]] || die "no server in XDG_RUNTIME_DIR"
TMUX_TMPDIR=$t/run tmux kill-server

echo ok
