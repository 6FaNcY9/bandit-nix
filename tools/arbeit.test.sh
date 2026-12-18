#!/usr/bin/env bash
# Test for tools/arbeit: fake ~/src, fake ~/.claude/sessions, stubs for tmux, claude, kitty, wt, fzf, bm, hyprctl.
# A live session is a `sleep` started here. Run: tools/arbeit.test.sh [script]
set -Eeuo pipefail
trap 'echo "FAIL at line $LINENO" >&2' ERR
here=$(cd "$(dirname "$0")" && pwd)
tool=$(realpath "${1:-$here/arbeit}")
t=$(realpath "$(mktemp -d)")
pids=()
trap 'kill "${pids[@]}" 2>/dev/null || true; rm -rf "$t"' EXIT
unset TMUX TMUX_PANE CLAUDECODE WAYLAND_DISPLAY DISPLAY ARBEIT_NAME ARBEIT_VON ARBEIT_CLAUDE_ARGS XDG_STATE_HOME
export HOME=$t/home LOG=$t/log TS=$t/tmux-sessions
export ARBEIT_SRC=$HOME/src ARBEIT_CS=$HOME/claude-standard ARBEIT_SESSIONS=$HOME/.claude/sessions ARBEIT_STATE=$t/state
export SHELL=$t/bin/true GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
mkdir -p "$t/bin"
cat >"$t/bin/tmux" <<'FAKE'
#!/usr/bin/env bash
# fake tmux: logs argv one per line between "--call", keeps session names in $TS
{ echo "--call"; printf '%s\n' "$@"; } >>"$LOG"
[[ $1 == new-session && -e /proc/$$/fd/9 ]] && echo "LOCK-FD-LEAK" >>"$LOG"
touch "$TS"
case $1 in
has-session) [[ $2 == -t ]] && grep -qxF -- "${3#=}" "$TS" ;;
new-session)
  while (($#)); do [[ $1 == -s ]] && { echo "$2" >>"$TS"; break; }; shift; done
  echo "%$(wc -l <"$TS")"
  ;;
kill-session) n=${3#=}; grep -vxF -- "$n" "$TS" >"$TS.n" || true; mv "$TS.n" "$TS" ;;
display) [[ -n ${PANECMD:-} ]] && echo "$PANECMD"; [[ -n ${CURSESSION:-} ]] && echo "$CURSESSION"; true ;;
capture-pane) echo "pane text" ;;
*) true ;;
esac
FAKE
cat >"$t/bin/claude" <<'FAKE'
#!/usr/bin/env bash
printf '%s\n' "$#" >"$LOG.claude-argc"
printf '%s\0' "$@" >"$LOG.claude-args"
env >"$LOG.claude-env"
FAKE
cat >"$t/bin/wt" <<'FAKE'
#!/usr/bin/env bash
echo "wt $* in $PWD" >>"$LOG.wt"
mkdir -p "$PWD/.worktrees/$2"
echo "gitdir: x" >"$PWD/.worktrees/$2/.git"
echo "$PWD/.worktrees/$2"
FAKE
# shellcheck disable=SC2016 # expands in the stub
printf '#!/bin/sh\necho "kitty $*" >>"$LOG"\n' >"$t/bin/kitty"
printf '#!/bin/sh\necho "[]"\n' >"$t/bin/hyprctl"
printf '#!/bin/sh\nexit 0\n' >"$t/bin/true"
chmod +x "$t"/bin/*
export PATH=$t/bin:$PATH
die() { echo "FAIL: $*" >&2; exit 1; }
a() { bash "$tool" "$@"; }
S=$ARBEIT_SRC
reset() {
  rm -rf "$HOME" "$t/state" "$LOG" "$LOG".* "$TS"
  mkdir -p "$S/alpha/sub" "$S/beta-repo" "$S/plain" "$S/sec/ctf/boxy" "$S/my.proj" "$ARBEIT_SESSIONS"
  git -C "$S/alpha" init -q
  git -C "$S/beta-repo" init -q
  git -C "$S/my.proj" init -q
  : >"$LOG"
}
# live NAME CWD [KIND] [PROCSTART]: a running interactive session in CWD
live() {
  sleep 300 &
  local p=$!
  pids+=("$p")
  local ps
  ps=$(awk '{sub(/^.*\) /, ""); print $20}' "/proc/$p/stat")
  jq -n --argjson pid "$p" --arg ps "${4:-$ps}" --arg cwd "$2" --arg k "${3:-interactive}" --arg sid "sid-$1-0000" \
    '{pid: $pid, procStart: $ps, sessionId: $sid, cwd: $cwd, kind: $k}' >"$ARBEIT_SESSIONS/$p.json"
}
sess() { [[ -f $TS ]] && cat "$TS"; true; }
claim() { jq -r ".$2" "$t/state/sitzungen/${1//\//__}.json"; }

# --hilfe
out=$(a --hilfe)
[[ $out == "arbeit "* && $out == *"Beispiel:"* && $(wc -l <<<"$out") -le 15 ]]

# resolve: exact, unique prefix, unique substring, ambiguous, unknown, sec subfolder
reset
mkdir -p "$S/alpha-two"
a alpha >/dev/null
[[ $(sess) == alpha ]] || die "exact: $(sess)"
reset
a bet >/dev/null
[[ $(sess) == beta-repo ]] || die "prefix: $(sess)"
reset
a repo >/dev/null
[[ $(sess) == beta-repo ]] || die "substring"
reset
mkdir -p "$S/alpine"
rc=0; out=$(a al 2>&1) || rc=$?
[[ $rc == 2 && $out == *"$S/alpha"* && $out == *"$S/alpine"* && -z $(sess) ]] || die "ambiguous: $rc $out"
rc=0; out=$(a nichtda 2>&1) || rc=$?
[[ $rc == 2 && $out == *"arbeit neu nichtda"* ]]
a boxy >/dev/null
[[ $(sess) == boxy && $(claim boxy ordner) == "$S/sec/ctf/boxy" ]]

# lock: free → main checkout, session named after the project, cwd = checkout
reset
a alpha >/dev/null
[[ $(claim alpha ordner) == "$S/alpha" ]] && grep -qx -- "$S/alpha" "$LOG"
# dead pid is free
reset
live x "$S/alpha"
kill "${pids[-1]}"; wait "${pids[-1]}" 2>/dev/null || true
a alpha >/dev/null
[[ $(sess) == alpha ]] || die "dead pid"
# pid reuse (procStart differs) is free
reset
live x "$S/alpha" interactive 1
a alpha >/dev/null
[[ $(sess) == alpha ]] || die "pid reuse"
# a bg job is ignored
reset
live x "$S/alpha" bg
a alpha >/dev/null
[[ $(sess) == alpha ]] || die "bg"
# a session in repo/sub blocks repo; with an auftrag → worktree
reset
live x "$S/alpha/sub"
out=$(a alpha "Fix den Bug")
[[ $(sess) == alpha/fix-den-bug && $(claim alpha/fix-den-bug ordner) == "$S/alpha/.worktrees/fix-den-bug" ]] || die "subfolder: $(sess)"
[[ $(wc -l <"$LOG.wt") == 1 ]] && grep -q "^wt new fix-den-bug in $S/alpha$" "$LOG.wt"
[[ $out == *"alpha/fix-den-bug"* ]]
# a worktree is its own key: a session there does not block the main checkout
reset
mkdir -p "$S/alpha/.worktrees/w1"
git -C "$S/alpha" -c user.email=t@t -c user.name=t commit -q --allow-empty -m x
git -C "$S/alpha" worktree add -q "$S/alpha/.worktrees/w1" -b w1 2>/dev/null
live x "$S/alpha/.worktrees/w1"
a alpha "noch was" >/dev/null
[[ $(sess) == alpha && ! -e $LOG.wt ]] || die "worktree key: $(sess)"
# a fresh claim counts (tmux session exists, Claude has not written its file yet)
reset
a alpha >/dev/null
a alpha "zweiter Auftrag" >/dev/null
[[ $(sess) == $'alpha\nalpha/zweiter-auftrag' ]] || die "fresh claim: $(sess)"

# busy, no auftrag: jump, no worktree, no new session
reset
a alpha >/dev/null
: >"$LOG"
out=$(a alpha)
[[ $out == "Läuft schon: alpha" && $(sess) == alpha && ! -e $LOG.wt ]]
grep -qx new-session "$LOG" && die "jump made a session"
# busy, auftrag, no git: refused
reset
a plain >/dev/null
rc=0; out=$(a plain "mach was") || rc=$?
[[ $rc == 1 && $out == *"ohne git"* && $(sess) == plain ]]

# slug rules: umlauts, spaces, length 24, clash → -2
reset
a alpha >/dev/null
a alpha "Größe ändern für Übersicht und noch mehr Wörter" >/dev/null
a alpha "Größe ändern für Übersicht und noch mehr Wörter" >/dev/null
[[ $(sess) == $'alpha\nalpha/groesse-aendern-fuer-ueb\nalpha/groesse-aendern-fuer-ueb-2' ]] || die "slug: $(sess)"

# start: the auftrag never reaches a shell, Claude gets it as one argument
reset
bad=$'\'; touch PWNED; $(id) "\nzweite Zeile'
(cd "$t" && a alpha "$bad" >/dev/null)
[[ ! -e $t/PWNED && ! -e PWNED ]]
! grep -q PWNED "$LOG" || die "auftrag in tmux argv"
grep -qx _lauf "$LOG" && grep -qx -- "$tool" "$LOG"
ARBEIT_VON=vino CLAUDECODE=1 ANTHROPIC_BASE_URL=x ANTHROPIC_API_KEY=k CLAUDE_CONFIG_DIR=c a _lauf alpha
[[ $(<"$LOG.claude-argc") == 7 ]] || die "argc $(<"$LOG.claude-argc")"
mapfile -d '' args <"$LOG.claude-args"
[[ ${args[-1]} == "$bad"$'\n\nWenn du fertig bist: `arbeit fertig "<ein Satz Ergebnis>"`.' ]] || die "last arg: ${args[-1]}"
# no skip-permissions, auto mode, name; env scrubbed; ARBEIT_NAME set
[[ " ${args[*]:0:6} " == *" --name alpha --permission-mode auto --model opus "* ]]
ARBEIT_CLAUDE_ARGS="--dangerously-skip-permissions --effort high" a _lauf alpha 2>/dev/null
grep -q -- --dangerously-skip-permissions "$LOG.claude-args" && die "skip-permissions passed"
grep -q -- --effort "$LOG.claude-args"
grep -qE '^(CLAUDECODE|ANTHROPIC_BASE_URL|ANTHROPIC_API_KEY|CLAUDE_CONFIG_DIR)=' "$LOG.claude-env" && die "env not scrubbed"
grep -qx ARBEIT_NAME=alpha "$LOG.claude-env"
[[ $(claim alpha zustand) == zu ]] # Claude closed, shell stays
# every -t starts with = or is a pane id
reset
live x "$S/alpha"
a alpha "zwei" >/dev/null
a beta-repo >/dev/null
awk '/^--call$/{getline; c=$0} prev=="-t" && $0 !~ /^[=%]/ {bad=1} {prev=$0} END{exit bad}' "$LOG" || die "inexact tmux target"
grep -q LOCK-FD-LEAK "$LOG" && die "tmux inherits the lock fd"
# dots and colons become _
reset
a my.proj >/dev/null
[[ $(sess) == my_proj ]]
# claim file fields
for k in name projekt ordner branch auftrag von start zustand zustand_seit ergebnis sid pane; do
  jq -e "has(\"$k\")" "$t/state/sitzungen/my.proj.json" >/dev/null || die "claim lacks $k"
done
[[ $(claim my.proj pane) == %1 && $(claim my.proj von) == vino ]]

# two starts at the same time: one in the main checkout, one in a worktree
reset
a alpha "gleich" >/dev/null &
p1=$!
a alpha "gleich" >/dev/null &
wait "$p1" $!
[[ $(sess | sort) == $'alpha\nalpha/gleich' ]] || die "race: $(sess)"


# ── liste (spec 6) ──
# setz NAME KEY VALUE...: change claim fields (strings; numbers with --argjson semantics via jq)
setz() {
  local f=$t/state/sitzungen/${1//\//__}.json
  shift
  while (($#)); do
    jq --arg k "$1" --arg v "$2" '.[$k] = ($v | tonumber? // $v)' "$f" >"$f.n" && mv "$f.n" "$f"
    shift 2
  done
}
reset
a alpha "erster Auftrag mit einem sehr langen Text, der nach sechzig Zeichen abgeschnitten wird, ja" >/dev/null
a beta-repo "b" >/dev/null
a plain "p" >/dev/null
a my.proj "m" >/dev/null
a boxy "x" >/dev/null
n=$(date +%s)
setz alpha zustand arbeitet zustand_seit $((n - 600))
setz beta-repo zustand wartet zustand_seit $((n - 7200))
setz plain zustand fragt zustand_seit "$n"
setz my.proj zustand fertig ergebnis "alles gut"
setz boxy zustand zu
out=$(a liste)
# sorted_by_need: fragt, wartet, fertig, arbeitet, zu
[[ $(awk '{print $1}' <<<"$out" | head -5 | paste -sd' ') == "plain beta-repo my.proj alpha boxy" ]] || die "order: $out"
# shows_seit_and_auftrag_60
grep -E '^alpha +arbeitet +10 min +erster Auftrag' <<<"$out" >/dev/null || die "seit: $out"
[[ $(grep '^alpha' <<<"$out" | sed 's/.*min  *//') == "erster Auftrag mit einem sehr langen Text, der nach sechzig…" ]] || die "auftrag 60: $out"
grep -E '^beta-repo +wartet +2 h ' <<<"$out" >/dev/null
# --kurz: one line per session
[[ $(a liste --kurz | wc -l) == 5 && $(a liste --kurz | head -1) == "plain · fragt · jetzt" ]] || die "kurz: $(a liste --kurz)"
# zeile: the status word
[[ $(a zeile) == "1 arbeitet · 1 wartet · 1 fragt · 1 fertig" ]] || die "zeile: $(a zeile)"
[[ $(a zeile --tmux) == *"#[fg=red]1 fragt#[default]"* ]]
# pid_gone_shows_zu: a known sid with no live session file, after the first minute
setz alpha sid sid-alpha start $((n - 120))
[[ $(a liste | grep '^alpha' | awk '{print $2}') == zu ]] || die "pid gone"
live alpha "$S/alpha"
setz alpha sid sid-alpha-0000
[[ $(a liste | grep '^alpha' | awk '{print $2}') == arbeitet ]] || die "pid alive"
# stale_claim_moves_to_alt: no tmux session → moved, never deleted
grep -vx plain "$TS" >"$TS.n"; mv "$TS.n" "$TS"
a liste >/dev/null
[[ ! -e $t/state/sitzungen/plain.json && -f $t/state/sitzungen/alt/plain.json && -f $t/state/sitzungen/alt/plain.auftrag ]]
# wild_sessions_listed: a live interactive session without a claim, with its folder
live wild1 "$S/beta-repo/sub"
a liste | grep -E "^wild +- +- +$S/beta-repo/sub$" >/dev/null || die "wild: $(a liste)"
# empty: zeile prints nothing; liste says so
reset
[[ -z $(a zeile) && $(a liste) == "Keine Sitzungen." ]]
# selfcheck: a sessions file without kind → warning, exit 0
echo '{"pid": 1, "cwd": "/"}' >"$ARBEIT_SESSIONS/1.json"
out=$(a liste)
[[ $out == *"Warnung"*"kind"* ]] || die "selfcheck: $out"

echo "arbeit: all tests passed"
