#!/usr/bin/env bash
# Test for werkbank: stub rofi and kitty, a fake ~/src. No real kitty window.
# Run: tools/werkbank.test.sh <built werkbank script>
set -euo pipefail
trap 'echo "FAIL at line $LINENO" >&2' ERR
script=$(realpath "${1:?usage: werkbank.test.sh <built werkbank script>}")
t=$(mktemp -d); trap 'rm -rf "$t"' EXIT
export XDG_RUNTIME_DIR=$t/run WERKBANK_SRC=$t/src WERKBANK_KITTY=$t/bin/kitty WERKBANK_ROFI=$t/bin/rofi LOG=$t/log
mkdir -p "$XDG_RUNTIME_DIR" "$t/bin" "$WERKBANK_SRC/a/.git" "$WERKBANK_SRC/b" "$WERKBANK_SRC/c" "$WERKBANK_SRC/my proj/.git"
echo "gitdir: elsewhere" >"$WERKBANK_SRC/b/.git" # a worktree
cat >"$t/bin/kitty" <<'FAKE'
#!/bin/sh
# kitty --class werkbank --session FILE: log the arguments, then the session file
{ echo "$*"; cat "$4"; } >"$LOG.tmp" && mv "$LOG.tmp" "$LOG"
FAKE
cat >"$t/bin/rofi" <<'FAKE'
#!/bin/sh
cat >"$LOG.rofi"
printf '%s' "$PICK"
FAKE
chmod +x "$t"/bin/*
die() { echo "FAIL: $*" >&2; exit 1; }
run() { # the script once, then wait up to 2 s for the detached kitty stub
  local i; rm -f "$LOG"; "$script" "$@"
  for i in {1..40}; do [[ -e $LOG ]] && break; sleep 0.05; done
}

# test_picker_lists_main_checkouts: only dirs whose .git is a directory
PICK=a run
[[ $(<"$LOG.rofi") == $'a\nmy proj' ]] || die "picker: $(cat "$LOG.rofi")"

# test_session: class, cwd, tabs, commands
[[ $(head -1 "$LOG") == "--class werkbank --session $XDG_RUNTIME_DIR/"* ]] || die "kitty args: $(head -1 "$LOG")"
for want in "cd $WERKBANK_SRC/a" "new_tab Code" "new_tab Git" "new_tab Dateien" "new_tab Tests" "layout splits"; do
  grep -qxF "$want" "$LOG" || die "missing line: $want"
done
for want in "nvim ." "/ki" "tmux new-session -A -s sicht" "lazygit" "yazi" "/lage-zeile"; do
  grep -q "^launch .*$want" "$LOG" || die "missing launch: $want"
done
[[ $(grep -c "^cd " "$LOG") == 4 ]] || die "every tab needs the project dir"

# test_cancel: rofi gives nothing, kitty never starts, exit 0
PICK= run
[[ ! -e $LOG ]] || die "kitty started after cancel"

# test_space_in_name: the cd line carries the path literally (kitty takes the rest of the line)
run "$WERKBANK_SRC/my proj"
grep -qxF "cd $WERKBANK_SRC/my proj" "$LOG" || die "space path: $(grep '^cd' "$LOG")"

echo ok
