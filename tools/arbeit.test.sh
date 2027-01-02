#!/usr/bin/env bash
# Test for tools/arbeit: fake ~/src, fake ~/.claude/sessions, stubs for tmux, claude, kitty, wt, fzf, bm, hyprctl.
# A live session is a `sleep` started here. Run: tools/arbeit.test.sh [script [part]]
# Parts (at the same time, each with its own folder and tmux): 1 stubs, 2 names, 3 HEAD, reading and wache, 4 vino's authority,
# 5 the picker as the surface and sessions taken in by hand, 6 sessions on another tmux server and below HEAD.
# Every bash in here is the one that runs this file: with the package's own bash the test sees what the package sees.
set -Eeuo pipefail
trap 'echo "FAIL at line $LINENO" >&2' ERR
here=$(cd "$(dirname "$0")" && pwd)
tool=$(realpath "${1:-$here/arbeit}")
if [[ -z ${2:-} ]]; then
  teile=() rc=0
  for i in 1 2 3 4 5 6; do "$BASH" "${BASH_SOURCE[0]}" "$tool" "$i" & teile+=($!); done
  for i in "${teile[@]}"; do wait "$i" || rc=1; done
  ((rc)) || echo "arbeit: all tests passed"
  exit "$rc"
fi
teil=$2
t=$(realpath "$(mktemp -d)")
pids=()
trap 'kill "${pids[@]}" 2>/dev/null || true; rm -rf "$t"' EXIT
unset TMUX TMUX_PANE CLAUDECODE WAYLAND_DISPLAY DISPLAY ARBEIT_NAME ARBEIT_VON ARBEIT_CLAUDE_ARGS XDG_STATE_HOME
export HOME=$t/home LOG=$t/log TS=$t/tmux-sessions
export ARBEIT_SRC=$HOME/src ARBEIT_CS=$HOME/claude-standard ARBEIT_SESSIONS=$HOME/.claude/sessions ARBEIT_STATE=$t/state
export SHELL=$t/bin/true GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
mkdir -p "$t/bin"
ln -s "$BASH" "$t/bin/bash"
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
list-panes) [[ $* != *session_windows* ]] || awk '{printf "P\t$%d\t%s\t1\t0\t%d\t1\tzsh\t%s\n", NR, $0, systime(), ENVIRON["HOME"]}' "$TS" ;;
*) true ;;
esac
FAKE
cat >"$t/bin/claude" <<'FAKE'
#!/usr/bin/env bash
if [[ $1 == agents ]]; then [[ -z ${AGENTEN:-} ]] || cat "$AGENTEN"; exit "${AGENTEN_RC:-0}"; fi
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
printf '#!/bin/sh\necho "kitty $*" >>"$LOG"\necho "$TMUX_TMPDIR|$TMUX" >"$LOG.kitty"\n' >"$t/bin/kitty"
printf '#!/bin/sh\necho "[]"\n' >"$t/bin/hyprctl"
printf '#!/bin/sh\nexit 0\n' >"$t/bin/true"
find "$t/bin" -type f -exec chmod +x {} + # not the link to bash
echtes_fzf=$(command -v fzf)
export PATH=$t/bin:$PATH
die() { echo "FAIL: $*" >&2; exit 1; }
gq() { grep "$@" >/dev/null; } # reads to the end: grep -q stops early, and pipefail then reports the writer's SIGPIPE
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
  jq -n --argjson pid "$p" --arg ps "${4:-$ps}" --arg cwd "$2" --arg k "${3:-interactive}" --arg sid "sid-$1-0000" --arg ep "${5:-cli}" \
    '{pid: $pid, procStart: $ps, sessionId: $sid, cwd: $cwd, kind: $k, entrypoint: $ep}' >"$ARBEIT_SESSIONS/$p.json"
}
sess() { [[ -f $TS ]] && cat "$TS"; true; }
claim() { jq -r ".$2" "$t/state/sitzungen/${1//\//__}.json"; }
# verlauf NAME SID FROM TO SOURCE [COUNT]: this line is that often in verlauf.tsv (once)
verlauf() {
  local n
  n=$(cut -f2- "$t/state/verlauf.tsv" 2>/dev/null | grep -cxF -- "$1"$'\t'"$2"$'\t'"$3"$'\t'"$4"$'\t'"$5") || true
  [[ $n == "${6:-1}" ]] || die "verlauf.tsv (line ${BASH_LINENO[0]}): $n times $*: $(cat "$t/state/verlauf.tsv" 2>&1)"
}

# setz NAME KEY VALUE...: change claim fields (strings; numbers with --argjson semantics via jq)
setz() {
  local f=$t/state/sitzungen/${1//\//__}.json
  shift
  while (($#)); do
    jq --arg k "$1" --arg v "$2" '.[$k] = ($v | tonumber? // $v)' "$f" >"$f.n" && mv "$f.n" "$f"
    shift 2
  done
}
cat >"$t/bin/bm" <<'FAKE'
#!/usr/bin/env bash
{ echo "bm $*"; cat; echo; } >>"$LOG.bm"
FAKE
cat >"$t/bin/egress" <<'FAKE'
#!/usr/bin/env bash
[[ $1 == */sec/live/* || $1 == */sec/live ]]
FAKE
printf '#!/bin/sh\n[ $# = 2 ] && grep -q sec/live "$2"\n' >"$t/bin/egress-datei"
chmod +x "$t/bin/bm" "$t/bin/egress" "$t/bin/egress-datei"
export ARBEIT_EGRESS=$t/bin/egress MEMORY_DEVICE=TestDev
calls() { awk '/^--call$/{if (c) print c; c=""; next} {c = c (c ? " " : "") $0} END{if (c) print c}' "$LOG"; }
cat >"$t/bin/fzf" <<'FAKE'
#!/usr/bin/env bash
printf '%s\n' "$@" >"$LOG.fzf-args"
sed 's/\x1b\[[0-9;]*m//g' >"$LOG.fzf" # as --ansi does
[[ -n ${PICK:-} ]] || exit 130
grep -m1 "^$PICK"$'\t' "$LOG.fzf"
FAKE
chmod +x "$t/bin/fzf"

if [[ $teil == 1 ]]; then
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
[[ $(sess) == alpha/fix-bug && $(claim alpha/fix-bug ordner) == "$S/alpha/.worktrees/fix-bug" ]] || die "subfolder: $(sess)"
[[ $(wc -l <"$LOG.wt") == 1 ]] && grep -q "^wt new fix-bug in $S/alpha$" "$LOG.wt"
[[ $out == *"alpha/fix-bug"* ]]
# a Codex on a terminal blocks the folder like a Claude, `codex exec` (cx) does not
reset
mkdir -p "$t/state/codex"
live c "$S/alpha" exec; mv "$ARBEIT_SESSIONS/${pids[-1]}.json" "$t/state/codex/"
a alpha "Erster" >/dev/null
[[ $(sess) == alpha ]] || die "codex exec blocks: $(sess)"
reset
mkdir -p "$t/state/codex"
live c "$S/alpha"; mv "$ARBEIT_SESSIONS/${pids[-1]}.json" "$t/state/codex/"
a alpha "Fix den Bug" >/dev/null
[[ $(sess) == alpha/fix-bug ]] || die "Codex does not block: $(sess)"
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

# slug rules: umlauts, whole words up to 24, clash → -2
reset
a alpha >/dev/null
a alpha "Größe ändern für Übersicht und noch mehr Wörter" >/dev/null
a alpha "Größe ändern für Übersicht und noch mehr Wörter" >/dev/null
[[ $(sess) == $'alpha\nalpha/groesse-aendern\nalpha/groesse-aendern-2' ]] || die "slug: $(sess)"

# start: the auftrag never reaches a shell, Claude gets it as one argument
reset
bad=$'\'; touch PWNED; $(id) "\nzweite Zeile'
(cd "$t" && a alpha "$bad" >/dev/null)
[[ ! -e $t/PWNED && ! -e PWNED ]]
! grep -q PWNED "$LOG" || die "auftrag in tmux argv"
grep -qx _lauf "$LOG" && grep -qx -- "$tool" "$LOG"
ARBEIT_VON=vino CLAUDECODE=1 ANTHROPIC_BASE_URL=x ANTHROPIC_API_KEY=k CLAUDE_CONFIG_DIR=c a _lauf alpha
[[ $(<"$LOG.claude-argc") == 9 ]] || die "argc $(<"$LOG.claude-argc")"
mapfile -d '' args <"$LOG.claude-args"
[[ ${args[-1]} == "$bad"$'\n\nWenn du fertig bist: `arbeit fertig "<ein Satz Ergebnis>"`.' ]] || die "last arg: ${args[-1]}"
# no skip-permissions, auto mode, name; env scrubbed; ARBEIT_NAME set
[[ " ${args[*]:0:8} " == *" --name alpha --permission-mode auto --model opus --autocompact 250k "* ]]
grep -qx CLAUDE_CODE_IDLE_COMPACT_MIN_TOKENS=120000 "$LOG.claude-env"
ARBEIT_CLAUDE_ARGS="--dangerously-skip-permissions --effort high" a _lauf alpha 2>/dev/null
grep -q -- --dangerously-skip-permissions "$LOG.claude-args" && die "skip-permissions passed"
grep -q -- --effort "$LOG.claude-args"
grep -qE '^(CLAUDECODE|ANTHROPIC_BASE_URL|ANTHROPIC_API_KEY|CLAUDE_CONFIG_DIR)=' "$LOG.claude-env" && die "env not scrubbed"
grep -qx ARBEIT_NAME=alpha "$LOG.claude-env"
[[ $(claim alpha zustand) == zu ]] # Claude closed, shell stays
verlauf alpha "" "" arbeitet start; verlauf alpha "" arbeitet zu lauf # closed twice, changed once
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
# fresh_claim_stays: starten writes the claim just before the tmux session; the bar asks in between
setz plain start "$(date +%s)"
a zeilen --json | jq -e 'all(.[]; .name != "plain")' >/dev/null
[[ -f $t/state/sitzungen/plain.json ]] || die "fresh claim moved away"
setz plain start $((n - 120))
a liste >/dev/null
[[ ! -e $t/state/sitzungen/plain.json && -f $t/state/sitzungen/alt/plain.json && -f $t/state/sitzungen/alt/plain.auftrag ]]
# wild_sessions_listed: a live interactive session without a claim, with its folder
live wild1 "$S/beta-repo/sub"
a liste | grep -E "^wild +- +- +$S/beta-repo/sub$" >/dev/null || die "wild: $(a liste)"
# sdk_run_not_wild: `claude -p` writes kind interactive + entrypoint sdk-cli; it never makes a folder busy
live sdk1 "$S/beta-repo/sdk" interactive "" sdk-cli
! a liste | gq -F "$S/beta-repo/sdk" || die "sdk run listed: $(a liste)"
# empty: zeile prints nothing; liste says so
reset
[[ -z $(a zeile) && $(a liste) == "Keine Sitzungen." ]]
# selfcheck: a sessions file without kind → warning, exit 0
echo '{"pid": 1, "cwd": "/"}' >"$ARBEIT_SESSIONS/1.json"
out=$(a liste)
[[ $out == *"Warnung"*"kind"* ]] || die "selfcheck: $out"


# ── head, sag, fertig, zu, neu (spec 6) ──

# head_starts_once, head_cwd_home_agent_head
reset
a head >/dev/null
a head >/dev/null
[[ $(sess) == HEAD && $(calls | grep -c '^new-session') == 1 ]] || die "head: $(sess)"
calls | gq "^new-session .* -c $HOME .*-e ARBEIT_NAME=HEAD "
a _lauf HEAD
mapfile -d '' args <"$LOG.claude-args"
[[ "${args[*]}" == "--agent head --name HEAD --permission-mode auto --autocompact 200k" ]] || die "head args: ${args[*]}"
grep -qx ARBEIT_NAME=HEAD "$LOG.claude-env"
grep -qx CLAUDE_CODE_IDLE_COMPACT_MIN_TOKENS=120000 "$LOG.claude-env"
# head_continues: Claude closed (zustand zu) + idle shell → restarted once in the same pane, with --continue
[[ $(claim HEAD zustand) == zu ]] || die "head zustand: $(claim HEAD zustand)"
PANECMD=vim a head >/dev/null
calls | gq '^respawn-pane' && die "respawn over a running program"
PANECMD=zsh a head >/dev/null
PANECMD=zsh a head >/dev/null
[[ $(calls | grep -c '^respawn-pane .*_lauf HEAD') == 1 && $(claim HEAD zustand) == wartet ]] || die "head respawn: $(calls)"
verlauf HEAD "" "" wartet start; verlauf HEAD "" wartet zu lauf; verlauf HEAD "" zu wartet start
mkdir -p "$HOME/.claude/projects/${HOME//[^A-Za-z0-9]/-}"
touch "$HOME/.claude/projects/${HOME//[^A-Za-z0-9]/-}/x.jsonl"
a _lauf HEAD
mapfile -d '' -t args <"$LOG.claude-args"
[[ "${args[*]}" == "--agent head --name HEAD --permission-mode auto --autocompact 200k --continue" ]] || die "head continue args: ${args[*]}"

# sag_wartet_types_once: literal keys into the exact pane, then Enter; the chat note too
reset
a alpha >/dev/null
setz alpha zustand wartet sid abcdef12345
: >"$LOG"
PANECMD=claude ARBEIT_NAME=HEAD a sag alpha $'hallo "du"\nzweite; $(id) Zeile' >/dev/null
[[ $(calls | grep -c '^send-keys') == 2 ]] || die "sag: $(calls)"
# shellcheck disable=SC2016 # literal text
calls | gq -xF 'send-keys -t %1 -l [HEAD] hallo "du" zweite; $(id) Zeile'
calls | gq -xF 'send-keys -t %1 Enter'
calls | gq '^display -p -t %1 #{pane_current_command}$'
grep -qE '^bm write chat/testdev-abcdef12/[0-9]{8}-[0-9]{6}-HEAD\.md$' "$LOG.bm"
# sag_arbeitet_types_nothing, sag_fragt_types_nothing: the chat hook delivers it, liste shows ✉
for z in arbeitet fragt; do
  setz alpha zustand "$z" zustand_seit $(($(date +%s) - 5))
  : >"$LOG"
  PANECMD=claude a sag alpha "später" >/dev/null
  calls | gq '^send-keys' && die "typed in state $z"
  a liste | gq "^alpha .*$z ✉" || die "no ✉ in $z"
done
# wartet, but the pane does not run claude: nothing typed
setz alpha zustand wartet
: >"$LOG"
PANECMD=zsh a sag alpha "x" >/dev/null
calls | gq '^send-keys' && die "typed into a shell"
# sag_no_egress_skips_bm
mkdir -p "$S/sec/live/eng"
a eng >/dev/null
setz eng sid 1234567890
: >"$LOG.bm"
PANECMD=claude a sag eng "geheim" >/dev/null
[[ ! -s $LOG.bm ]] || die "bm for no-egress"
# sag_unknown_name_exit2
rc=0; a sag niemand "x" 2>/dev/null || rc=$?
[[ $rc == 2 ]]

# fertig_sets_state_and_tells_von
reset
a head >/dev/null
setz HEAD sid 99887766554433
ARBEIT_NAME=HEAD a alpha "tu was" >/dev/null
[[ $(claim alpha von) == HEAD ]]
: >"$LOG.bm"
ARBEIT_NAME=alpha a fertig "Alles erledigt." >/dev/null
[[ $(claim alpha zustand) == fertig && $(claim alpha ergebnis) == "Alles erledigt." ]]
verlauf alpha "" arbeitet fertig fertig; ! gq erledigt <"$t/state/verlauf.tsv" || die "the result is in the log"
grep -qE '^bm write chat/testdev-99887766/[0-9]{8}-[0-9]{6}-alpha\.md$' "$LOG.bm" && grep -q 'Alles erledigt.' "$LOG.bm"
# fertig_outside_arbeit_session_exit2
rc=0; a fertig "x" 2>/dev/null || rc=$?
[[ $rc == 2 ]]

# zu_refuses_while_arbeitet, zu_kills_only_exact_session, claim goes to alt/
reset
a alpha >/dev/null
a alpha "zweites" >/dev/null
setz alpha zustand arbeitet
rc=0; out=$(echo j | CLAUDECODE=1 a zu alpha 2>&1) || rc=$?
[[ $rc == 2 && $out == *"bestätigt vino selbst"* && $(sess) == *alpha* ]] || die "a Claude answers itself: $out"
echo n | a zu alpha >/dev/null
echo | a zu alpha >/dev/null
[[ $(sess) == *alpha* && -f $t/state/sitzungen/alpha.json ]] || die "closed without a yes"
setz alpha zustand fertig
echo n | a zu alpha >/dev/null
grep -qx alpha "$TS"
: >"$LOG"
gq -P '\tzu alpha' <"$t/state/protokoll" && die "logged without a yes"
echo j | a zu alpha >/dev/null
gq -P '\tvino\tzu alpha' <"$t/state/protokoll" && gq -P '^\d+\talpha\t.*\tweg\tzu-vino$' <"$t/state/verlauf.tsv" || die "his own close is not in the logs"
[[ $(sess) == alpha/zweites ]] && calls | gq -xF 'kill-session -t =alpha'
[[ -f $t/state/sitzungen/alt/alpha.json && ! -e $t/state/sitzungen/alpha.json ]]

# a log that cannot be written stops no work
reset
mkdir -p "$t/state/verlauf.tsv"
a alpha "tu was" >/dev/null 2>&1 || die "not started without the log"
echo j | a zu alpha >/dev/null 2>&1 || die "not closed without the log"
[[ $(sess) != *alpha* && -f $t/state/sitzungen/alt/alpha.json ]] || die "half closed without the log"

# the claim stays while its tmux session is still there
reset
a alpha >/dev/null
printf '#!%s\n[[ $1 != display ]] || { echo "\$7"; exit; }\n[[ $1 != kill-session ]] || exit 1\n[[ "$*" != *"-t \$7"* ]] || exit 0\nexec %q "$@"\n' "$BASH" "$t/bin/tmux" >"$t/tmux-bleibt"
mkdir -p "$t/bleibt"; mv "$t/tmux-bleibt" "$t/bleibt/tmux"; chmod +x "$t/bleibt/tmux"
rc=0; out=$(echo j | PATH="$t/bleibt:$PATH" a zu alpha 2>&1) || rc=$?
[[ $rc != 0 && $out != *Geschlossen* && -f $t/state/sitzungen/alpha.json ]] || die "closed, but it lives: $rc $out"

# a claim belongs to the tmux server it was made on, by its socket path: another one called "default" too puts nothing away
reset
a alpha >/dev/null; setz alpha start 5; : >"$TS"
[[ $(jq -r .server "$t/state/sitzungen/alpha.json") == */tmux-$UID/default ]] || die "no server in the claim"
mkdir -p "$t/anderswo"
TMUX=$t/anderswo/tmux-$UID/default,1,0 a liste >/dev/null; [[ -f $t/state/sitzungen/alpha.json ]] || die "gone: TMUX of another default"
TMUX_TMPDIR=$t/anderswo a liste >/dev/null; [[ -f $t/state/sitzungen/alpha.json ]] || die "gone: another TMUX_TMPDIR"
rc=0; out=$(echo j | TMUX_TMPDIR=$t/anderswo a zu alpha 2>&1) || rc=$?
[[ $rc == 2 && -f $t/state/sitzungen/alpha.json ]] || die "zu from another server: $rc $out"
a liste >/dev/null; [[ -f $t/state/sitzungen/alt/alpha.json && ! -e $t/state/sitzungen/alpha.json ]] || die "not put away on its own server"
# a claim from before has no path: it is one of the owner's usual server (the fake tmux answers, no real one is asked)
a plain >/dev/null; setz plain start 5; : >"$TS"
jq 'del(.server)' "$t/state/sitzungen/plain.json" >"$t/p.json"; mv "$t/p.json" "$t/state/sitzungen/plain.json"
TMUX_TMPDIR=$t/anderswo a liste >/dev/null; [[ -f $t/state/sitzungen/plain.json ]] || die "an old claim is gone"
ueblich=/run/user/$UID; [[ -d $ueblich ]] || ueblich=/tmp
TMUX_TMPDIR=$ueblich a liste >/dev/null; [[ -f $t/state/sitzungen/alt/plain.json && ! -e $t/state/sitzungen/plain.json ]] || die "an old claim stays for ever"

# neu_creates_git_repo_in_src, neu_refuses_existing, neu_rejects_bad_name
reset
a neu frisch >/dev/null
[[ -d $S/frisch/.git && $(sess) == frisch ]]
rc=0; a neu frisch >/dev/null 2>&1 || rc=$?
[[ $rc == 1 ]]
for bad in a/b .. -x "a b" ""; do
  rc=0; a neu "$bad" >/dev/null 2>&1 || rc=$?
  [[ $rc == 2 ]] || die "neu accepted '$bad'"
done
[[ ! -e $S/a && ! -e $S/-x ]]


# ── picker and next (spec 7) ──
reset
for p in alpha beta-repo plain my.proj; do a "$p" >/dev/null; done
setz alpha zustand arbeitet
setz beta-repo zustand wartet
setz plain zustand fragt
setz my.proj zustand wartet
# wahl_lists_sorted: fzf gets the lines of liste, need first; a preview of the pane
: >"$LOG"
TMUX=x PICK='' a wahl >/dev/null || true
[[ $(sed 1,2d "$LOG.fzf" | awk '{print $1}' | paste -sd' ') == "plain beta-repo my.proj alpha" ]] || die "wahl order: $(cat "$LOG.fzf")"
grep -q -- '--preview' "$LOG.fzf-args"
# wahl_names_its_keys: single letters act, "/" searches, the cursor stays on its row while the list is read again
for x in --no-input --footer; do grep -qxF -- "$x" "$LOG.fzf-args" || die "picker without $x"; done
for x in l s a x ctrl-x n e m / esc right-click click-footer 'every(2)' focus,result; do grep -qF -- "$x:" "$LOG.fzf-args" || die "picker: no key $x"; done
# the header counts, each row brings the keys that do something for it
[[ $(sed -n 2p "$LOG.fzf") == *"1 fragt · 2 warten · 1 arbeitet"* ]] || die "header: $(sed -n 2p "$LOG.fzf")"
fuss() { grep "^$1"$'\t' "$LOG.fzf" | cut -f3 | sed 's/\\033\[[0-9;]*m//g'; }
for x in r t u; do grep -qF -- "$x:" "$LOG.fzf-args" || die "picker: no key $x"; done
[[ $(fuss plain) == 'Enter hin · r umbenennen · x schließen\nn neu mit Claude · t neues Terminal · m Menü in Worten · / suchen · Esc zu' ]] || die "keys: $(fuss plain)"
[[ $(sed -n 2p "$LOG.fzf") == *"4 Sitzungen · "* ]] || die "header: $(sed -n 2p "$LOG.fzf")"
# wahl_most_useful_line: in Alt+A the question, a missing yes, the result, else the task; Alt+S only counts and points there
a _auswahl 150 | gq 'braucht ein Ja' && die "the question stands in Alt+S"
info() { a _auswahl --claude 150 | sed 's/\x1b\[[0-9;]*m//g' | grep "^$1"$'\t' | cut -f2; }
[[ $(info plain) == *"braucht ein Ja von dir"* ]] || die "permission prompt: $(info plain)"
setz plain zustand fertig ergebnis "Kernel baut"
[[ $(info plain) == *"✓ Kernel baut"* ]] || die "result: $(info plain)"
setz plain zustand fragt
[[ $(info beta-repo) == *"wartet auf dich" ]] || die "waits without a task: $(info beta-repo)"
# the first line: the menus, the open one as a block; narrow only the letters; tafel only when it is there
reiter() { a _auswahl ${2:-} "$1" | sed -n 1p | cut -f2; }
rein() { sed 's/\x1b\[[0-9;]*m//g'; }
[[ $(reiter 133 | rein) == " S Sitzungen  A Claude "*" Alt+Buchstabe wechselt das Menü" && $(reiter 45 --claude | rein) == " S  A Claude " ]] || die "first line without tafel: $(reiter 133)"
mkdir -p "$HOME/.local/bin"; printf '#!/bin/sh\n' >"$HOME/.local/bin/tafel"; chmod +x "$HOME/.local/bin/tafel"
out=$(reiter 133 | rein)
[[ $out == " S Sitzungen  A Claude  G Git  E Einsatz  R Rechner "*" Alt+Buchstabe wechselt das Menü" && $(LC_ALL=C.UTF-8 wc -L <<<"$out") == 132 ]] || die "first line: $out"
[[ $(reiter 43 | rein) == " S Sitzungen  A  G  E  R " && $(reiter 43 --claude | rein) == " S  A Claude  G  E  R " ]] || die "first line, narrow: $(reiter 43)"
[[ $(reiter 43 --claude | tr '\033' '~') == *"~[35;1;40m A Claude ~[0m"* ]] || die "the open one is no block: $(reiter 43 --claude | tr '\033' '~')"
mkdir -p "$t/rt-an"; touch "$t/rt-an/bar-stream-auto"
for x in 43 133; do
  out=$(XDG_RUNTIME_DIR=$t/rt-an TMUX_TMPDIR=/tmp reiter "$x")
  [[ $(tr '\033' '~' <<<"$out") == *"~[30;1;43m STREAM ~[0m" && $(rein <<<"$out" | wc -L) == $((x - 1)) ]] || die "STREAM at $x: $out"
done
chmod -x "$HOME/.local/bin/tafel"
# ── Alt+A: what each Claude does and asks (wahl --claude) ──
mkdir -p "$t/kontext"; export ARBEIT_STATUS=$t/kontext
a_info() { a _auswahl --claude "${2:-150}" | sed 's/\x1b\[[0-9;]*m//g' | grep "^$1"$'\t' | cut -f2; }
TMUX=x PICK='' a wahl --claude >/dev/null || true
for x in l s a d e m h / esc right-click click-footer 'every(2)' focus,result; do grep -qF -- "$x:" "$LOG.fzf-args" || die "Alt+A: no key $x"; done
grep -qE '^(n|x|ctrl-x):' "$LOG.fzf-args" && die "Alt+A opens or closes: $(cat "$LOG.fzf-args")"
grep -q '4 Claude · 1 fragt · 2 warten · 1 arbeitet' "$LOG.fzf" || die "Alt+A, counts: $(head -n 2 "$LOG.fzf")"
[[ $(fuss plain) == 'Enter hin und antworten · l Gespräch lesen · s schreiben · d Änderungen ansehen\ne einreihen · m Menü in Worten · h Hilfe · / suchen · Esc zu     Schließen und neu: Alt+S' ]] || die "Alt+A, keys, asks: $(fuss plain)"
[[ $(fuss beta-repo) == 'Enter hin · l Gespräch lesen · s schreiben · d Änderungen'* && $(fuss alpha) == *'a anhalten'* ]] || die "Alt+A, keys: $(fuss beta-repo) $(fuss alpha)"
[[ $(a_info plain) == *"braucht ein Ja von dir" && $(a_info beta-repo) == *"wartet auf dich" ]] || die "Alt+A, info: $(a_info plain)"
setz plain zustand fertig ergebnis "Kernel baut"; [[ $(a_info plain) == *"○ fertig"*"✓ Kernel baut" ]] || die "Alt+A, result: $(a_info plain)"; setz plain zustand fragt
# the bar: ten cells, green, yellow from 60, red from 80; the model; the changed files of the folder
setz beta-repo sid s-balken
balken() { echo "{\"kontext\":$1,\"modell\":\"Opus 5.6\"}" >"$t/kontext/s-balken.json"; a _auswahl --claude 150 | grep "^beta-repo"$'\t' | cut -f2 | tr '\033' '~'; }
for x in "59 32 6" "60 33 6" "79 33 8" "80 31 8" "100 31 10" "4 32 0"; do
  read -r p f n <<<"$x"; out=$(balken "$p"); v=""; for ((i = 0; i < n; i++)); do v+=━; done
  gq -E "~\[${f}m *$p % $v~\[0m" <<<"$out" || die "bar at $p %: $out"
  [[ $(grep -o ━ <<<"$out" | wc -l) == 10 ]] || die "bar at $p % is not ten cells"
done
touch "$S/beta-repo/eins" "$S/beta-repo/zwei"
[[ $(a_info beta-repo) == *"4 % "*"Opus 5.6  ±2 "* && $(a_info alpha) == *" –  "*" ±0 "* && $(a_info plain) != *±* ]] || die "model and files: $(a_info beta-repo) $(a_info alpha) $(a_info plain)"
echo '{"kontext":null,"modell":"Sonnet 5.5"}' >"$t/kontext/s-balken.json"; [[ $(a_info beta-repo) == *" –  "*"Sonnet  "* ]] || die "model without context: $(a_info beta-repo)"
[[ $(a_info beta-repo 45) == "beta-repo        ▲ wartet   –     "* ]] || die "Alt+A narrow: $(a_info beta-repo 45)"
rm "$S/beta-repo/eins" "$S/beta-repo/zwei"
# Alt+S has the same number in the same colours, "–" without one, and nothing else gives way for it
s_info() { FZF_COLUMNS=${2:-150} a _auswahl | sed 's/\x1b\[[0-9;]*m//g' | grep "^$1"$'\t' | cut -f2; }
setz beta-repo start "$(date +%s)" # fresh, or its sid without a Claude says "zu"
for x in "59 32" "60 33" "79 33" "80 31" "100 31"; do
  read -r p f <<<"$x"; echo "{\"kontext\":$p}" >"$t/kontext/s-balken.json"
  a _auswahl 43 | grep "^beta-repo"$'\t' | cut -f2 | tr '\033' '~' | gq -E "~\[${f}m *$p %~\[0m" || die "Alt+S, $p %: $(s_info beta-repo)"
done
for b in 43 70 84 85 110 150; do
  [[ $(s_info beta-repo $b) == *" 100 % "* && $(s_info alpha $b) == *" –  "* ]] || die "Alt+S, context at $b: $(s_info beta-repo $b) / $(s_info alpha $b)"
done
[[ $(s_info beta-repo 43) =~ ^"beta-repo        ▲ wartet   100 % "(jetzt|[0-9]+ min)$ ]] || die "Alt+S narrow: $(s_info beta-repo 43)"
setz beta-repo zustand fertig zustand_seit "$(($(date +%s) - 65))"
for b in 70 84 85 109 110; do [[ $(s_info beta-repo $b) == *" 1 min "*"100 %"*[a-z]* ]] || die "Alt+S at $b: $(s_info beta-repo $b)"; done
setz beta-repo zustand wartet sid ""
# the preview: wide with task and screen, narrow the question first
setz plain auftrag "Prüfe den Kernel"
out=$(FZF_PREVIEW_COLUMNS=130 FZF_PREVIEW_LINES=7 a _vorschau_claude plain "? Blau oder rot?" | sed 's/\x1b\[[0-9;]*m//g; s/^ //')
[[ $out == "plain · fragt · gestartet von vino gerade eben"*"keine Vollmacht"$'\n'"Auftrag: Prüfe den Kernel"$'\n'"? Blau oder rot?"$'\n'"── Schirm ──"$'\n'"pane text" ]] || die "Alt+A, preview: $out"
out=$(FZF_PREVIEW_COLUMNS=42 a _vorschau_claude plain "? Blau oder rot?" | sed 's/\x1b\[[0-9;]*m//g; s/^ //')
[[ $out == "? Blau oder rot?"$'\n'"Auftrag: Prüfe den Kernel"* && $out != *Schirm* ]] || die "Alt+A, narrow preview: $out"
setz plain auftrag ""
for x in 45 70 109 110 133 150; do
  (($(FZF_COLUMNS=$x a _auswahl --claude | sed 's/\x1b\[[0-9;]*m//g' | cut -f2 | LC_ALL=C.UTF-8 wc -L) < x)) || die "Alt+A wider than $x: $(FZF_COLUMNS=$x a _auswahl --claude)"
done
# wahl_narrow: nothing wider than a phone, nor than any other terminal
for x in 45 70 150; do
  (($(FZF_COLUMNS=$x a _auswahl | sed 's/\x1b\[[0-9;]*m//g' | cut -f2 | LC_ALL=C.UTF-8 wc -L) <= x)) || die "wider than $x: $(FZF_COLUMNS=$x a _auswahl)"
done
# wahl_shows_rank: HEAD first, its sessions indented below it, theirs below them, the owner's own last
a head >/dev/null
for p in alpha plain; do setz "$p" von HEAD; done
setz my.proj von alpha
TMUX=x PICK='' a wahl >/dev/null || true
[[ $(sed 1,2d "$LOG.fzf" | cut -f2 | awk '{match($0, /^ */); print RLENGTH $1}' | paste -sd' ') == "0HEAD 2plain 2alpha 4my.proj 0beta-repo" ]] || die "rank: $(cat "$LOG.fzf")"
# the colours of the bar, from the options of tmux: attention, work, quiet
printf '#!%s\ncase "$*" in "show-options -g") echo "@achtung \\"#010203\\""; echo "@gut green"; echo "@leise \\"#0a0b0c\\"" ;; *) exec bash "%s" "$@" ;; esac\n' "$BASH" "$t/bin/tmux-attrappe" >"$t/x"
mv "$t/bin/tmux" "$t/bin/tmux-attrappe"; mv "$t/x" "$t/bin/tmux"; chmod +x "$t/bin/tmux"
farbig=$(TMUX=x a _auswahl 100 | tr '\033' '~')
gq -E 'plain +~\[38;2;1;2;3m\? fragt~\[0m +~\[38;2;10;11;12mjetzt' <<<"$farbig" && gq -E '~\[32m● arbeitet' <<<"$farbig" || die "colours: $farbig"
mv "$t/bin/tmux-attrappe" "$t/bin/tmux"
# started by a session that is gone: with the owner's own; two that started each other are not lost
setz plain von weg; setz alpha von my.proj
TMUX=x PICK='' a wahl >/dev/null || true
[[ $(sed 1,2d "$LOG.fzf" | cut -f1 | paste -sd' ') == "HEAD plain beta-repo my.proj alpha" ]] || die "rank orphans: $(cat "$LOG.fzf")"
a zu HEAD <<<j >/dev/null
# wahl_escape_no_switch
calls | gq '^switch-client' && die "escape switched"
# wahl_enter_switches_exact
TMUX=x CLAUDECODE=1 PICK=my.proj a wahl >/dev/null # CLAUDECODE from tmux's env must not block the owner
calls | gq -xF 'switch-client -t =my_proj'
# a Claude delegating never switches the owner's screen
: >"$LOG"
TMUX=x CLAUDECODE=1 a alpha "noch einer" >/dev/null
calls | gq '^switch-client' && die "delegation switched the screen"
# the preview shows the last lines of that session's Claude pane
[[ $(FZF_PREVIEW_COLUMNS=130 a _vorschau_claude my.proj "" | sed 's/^ //; s/\x1b\[[0-9;]*m//g') == "my.proj · "*"Schirm"*"pane text" ]] && calls | gq '^capture-pane -p -t %4'
# next_waiting_cycles: fragt/wartet in need order, wraps, a client given by the key binding
: >"$LOG"
CURSESSION=plain ARBEIT_CLIENT=/dev/pts/9 a naechste
calls | gq -xF 'switch-client -c /dev/pts/9 -t =beta-repo'
: >"$LOG"
CURSESSION=my_proj ARBEIT_CLIENT=/dev/pts/9 a naechste
calls | gq -xF 'switch-client -c /dev/pts/9 -t =plain' || die "wrap: $(calls)"
: >"$LOG"
CURSESSION=alpha ARBEIT_CLIENT=/dev/pts/9 a naechste
calls | gq -xF 'switch-client -c /dev/pts/9 -t =plain' || die "from a busy one: $(calls)"
for p in plain beta-repo my.proj; do setz "$p" zustand arbeitet; done
: >"$LOG"
CURSESSION=alpha ARBEIT_CLIENT=/dev/pts/9 a naechste
calls | gq '^switch-client' && die "next with nobody waiting"
# odd folder names never reach a tmux name or a key binding unescaped
reset
mkdir -p "$S/we'ird;x"
a "we'ird" >/dev/null
[[ $(sess) == "we_ird_x" ]] || die "odd name: $(sess)"

# ── zeilen --json and hin: the data of the bar and the menu ──
cat >"$t/bin/lage" <<'FAKE'
#!/usr/bin/env bash
echo "lage $*" >>"$LOG.lage"
case $1 in
schritte) [[ -z ${LAGE_SLEEP:-} ]] || sleep "$LAGE_SLEEP"; printf '%s\n' "${LAGE_OUT:-}" ;;
hin) exit "${LAGE_RC:-0}" ;;
esac
FAKE
chmod +x "$t/bin/lage"
export ARBEIT_LAGE=$t/bin/lage LC_ALL=C.UTF-8 # one sort order everywhere, and … counts as one character
j() { a zeilen --json; }
reset
[[ $(j) == "[]" ]] || die "json empty: $(j)"
rc=0; a zeilen >/dev/null 2>&1 || rc=$?
[[ $rc == 2 ]] || die "zeilen without --json: $rc"
for p in head alpha beta-repo plain my.proj boxy; do a "$p" >/dev/null; done
bad=$'Größe "ändern" \\ $(id)\tTab\nzweite'
a alpha "$bad" >/dev/null
w=$(jq -r 'select(.name | startswith("alpha/")) | .name' "$t"/state/sitzungen/*.json)
n=$(date +%s)
setz HEAD zustand wartet zustand_seit $((n - 5)) sid sid-head
setz alpha zustand arbeitet zustand_seit $((n - 600)) sid sid-alpha
setz "$w" zustand wartet sid ""
setz beta-repo zustand fragt sid sid-beta
setz plain zustand fertig
setz my.proj zustand arbeitet zustand_seit $((n - 5)) sid sid-gone start $((n - 120)) # its process is gone → zu
setz boxy zustand zu auftrag "$(printf 'x%.0s' {1..70})"
touch "$t/state/sitzungen/my.proj.post"
live wild1 "$S/beta-repo/sub dir"
st() { local f; f=$(grep -l "\"sid-$1-0000\"" "$ARBEIT_SESSIONS"/*.json); jq --arg s "$2" '.status = $s' "$f" >"$f.n" && mv "$f.n" "$f"; }
export LAGE_OUT='{"sid-alpha":{"was":"Prüft \"x\"","status":"laeuft","zeit":"z"},"":{"was":"falsch"},"sid-wild1-0000":{"was":"wild Schritt"},"sid-beta":{"was":7}}'
out=$(j)
[[ $(wc -l <<<"$out") == 1 ]] || die "json: more than one line"
# order as in liste, HEAD in its place, the wild one last; every row has exactly the agreed keys
[[ $(jq -c 'map(.name)' <<<"$out") == "[\"beta-repo\",\"HEAD\",\"$w\",\"plain\",\"alpha\",\"boxy\",\"my.proj\",\"sub dir\"]" ]] || die "json order: $out"
[[ $(jq -r '.[] | select(.wild | not) | .name' <<<"$out") == "$(a liste --kurz | grep -v '^wild ' | sed 's/ · .*//')" ]] || die "json order differs from liste"
jq -e 'all(.[]; keys == ["agent","art","auftrag","branch","frage","geschrieben","name","ordner","post","schliesst","schritt","seit","sid","still","tmux","von","wild","zustand"])' <<<"$out" >/dev/null || die "json keys: $out"
jq -e 'map(.zustand) == ["fragt","wartet","wartet","fertig","arbeitet","zu","zu","zu"]' <<<"$out" >/dev/null || die "json zustand: $out"
jq -e --argjson s $((n - 600)) '.[4] | .seit == $s and .schritt == "Prüft \"x\"" and .sid == "sid-alpha" and .art == "projekt" and .post == false and .wild == false' <<<"$out" >/dev/null || die "json alpha: $out"
jq -e '.[1] | .art == "head" and .tmux == "HEAD"' <<<"$out" >/dev/null || die "json head: $out"
# a quoted auftrag arrives as it is (newline → space); an empty sid never finds a step, a step that is no text neither
jq -e --arg b "${bad//$'\n'/ }" --arg w "$w" '.[2] | .auftrag == $b and .schritt == "" and .sid == "" and .tmux == $w' <<<"$out" >/dev/null || die "json auftrag: $out"
jq -e '.[0].schritt == "" and .[5].auftrag[:59] == ("x" * 59) and .[5].auftrag[59:] == "…"' <<<"$out" >/dev/null || die "json cut: $out"
jq -e '.[6] | .tmux == "my_proj" and .post == true' <<<"$out" >/dev/null || die "json post: $out"
jq -e --arg o "$S/beta-repo/sub dir" 'all(.[:7][]; .ordner == "") and .[7] == {name: "sub dir", tmux: "", zustand: "zu", seit: null, auftrag: "", frage: "", ordner: $o, schritt: "wild Schritt", art: "projekt", post: false, wild: true, sid: "sid-wild1-0000", schliesst: "", geschrieben: null, still: false, von: "", branch: "", agent: "claude"}' <<<"$out" >/dev/null || die "json wild: $out"
for z in waiting:fragt busy:arbeitet idle:zu; do
  st wild1 "${z%:*}"
  [[ $(j | jq -r '.[7].zustand') == "${z#*:}" ]] || die "wild $z: $(j)"
done
a liste | grep -E "^wild +- +- +$S/beta-repo/sub dir$" >/dev/null || die "wild in liste: $(a liste)"
# still: works, but nothing was written for ten minutes, neither by it nor by one of its helpers. A hint, no state
export ARBEIT_PROJECTS=$HOME/.claude/projects
schrift() { j | jq -c '.[4] | [.geschrieben, .still]'; }
[[ $(schrift) == "[null,false]" ]] || die "no conversation file: $(schrift)"
mkdir -p "$ARBEIT_PROJECTS/p/sid-alpha/subagents"
echo '{}' >"$ARBEIT_PROJECTS/p/sid-alpha.jsonl"; touch -d "@$((n - 1200))" "$ARBEIT_PROJECTS/p/sid-alpha.jsonl"
[[ $(schrift) == "[$((n - 1200)),true]" ]] || die "still: $(schrift)"
a _auswahl 150 | gq 'tut seit 20 min nichts' || die "Alt+S, still: $(a _auswahl 150)"
for x in 43:'● still    – +20 min' 70:'● arbeitet  20 min  – +tut seit 20 mi' 80:'20 min  – +tut seit 20 min nichts' 85:'still 20 min – +tut seit 20 min nichts'; do
  a _auswahl "${x%%:*}" | sed 's/\x1b\[[0-9;]*m//g' | gq -E "${x#*:}" || die "Alt+S, still at ${x%%:*}: $(a _auswahl "${x%%:*}")"
done
a _auswahl --claude 150 | gq 'still 20 min' || die "picker, still: $(a _auswahl 150)"
echo '{}' >"$ARBEIT_PROJECTS/p/sid-alpha/subagents/agent-1.jsonl"; touch -d "@$((n - 30))" "$ARBEIT_PROJECTS/p/sid-alpha/subagents/agent-1.jsonl"
[[ $(schrift) == "[$((n - 30)),false]" ]] || die "a helper writes: $(schrift)"
rm -r "$ARBEIT_PROJECTS"
# the current step stands in the row
a _auswahl --claude 150 | sed 's/\x1b\[[0-9;]*m//g' | gq 'Schritt: Prüft "x"' || die "picker, step: $(a _auswahl 150)"
# the open question of a session that asks: in one line, cut, never one of an older conversation or an answered one
dialog() { jq --argjson d "$2" '.dialog = $d' "$t/state/sitzungen/$1.json" >"$t/d" && mv "$t/d" "$t/state/sitzungen/$1.json"; }
frage() { j | jq -r --arg n "$1" '.[] | select(.name == $n) | .frage'; }
[[ -z $(frage beta-repo) ]] || die "question without a dialog: $(frage beta-repo)"
dialog beta-repo '{"tool":"AskUserQuestion","sid":"sid-beta","seit":5,"fragen":[{"question":"Blau \"oder\"\n$(id)\u001f rot?"},{"question":"zwei"}]}'
[[ $(frage beta-repo) == 'Blau "oder" $(id)  rot?' ]] || die "question: $(frage beta-repo)"
jq -e --argjson o "$out" 'map(del(.frage)) == ($o | map(del(.frage)))' <<<"$(j)" >/dev/null || die "a question changes the rest: $(j)"
a liste --kurz | grep '^beta-repo · fragt · ' >/dev/null || die "liste with a question: $(a liste --kurz)"
dialog beta-repo "$(jq -n '{tool: "AskUserQuestion", sid: "sid-beta", seit: 5, fragen: [{question: ("ä" * 999)}]}')"
[[ $(frage beta-repo | tr -d '\n' | wc -m) == 200 ]] || die "long question: $(frage beta-repo)"
dialog beta-repo '{"tool":"ExitPlanMode","sid":"sid-beta","seit":5,"fragen":[],"plan":"geheim"}'
[[ $(frage beta-repo) == "Plan fertig: freigeben oder ändern?" ]] || die "plan: $(frage beta-repo)"
dialog beta-repo '{"tool":"AskUserQuestion","sid":"sid-alt","seit":5,"fragen":[{"question":"alt"}]}'
[[ -z $(frage beta-repo) ]] || die "question of an older conversation"
dialog alpha '{"tool":"AskUserQuestion","sid":"sid-alpha","seit":5,"fragen":[{"question":"beantwortet"}]}'
[[ -z $(frage alpha) ]] || die "question of a session that works"
for d in '["x"]' '"x"' 7 '{}' '[]'; do # a broken note costs only the question
  dialog beta-repo "{\"tool\":\"AskUserQuestion\",\"sid\":\"sid-beta\",\"seit\":5,\"fragen\":$d}"
  [[ $(j | jq -c 'length') == 8 && -z $(frage beta-repo) ]] || die "broken questions $d: $(j)"
done
# `lies` is the one way for a Claude to read another session, with its lock: the list gives it no question. Nobody gets one
# from a folder that nothing may leave, nor from a session that has touched files there.
dialog beta-repo '{"tool":"AskUserQuestion","sid":"sid-beta","seit":5,"fragen":[{"question":"Blau?"}]}'
[[ $(frage beta-repo) == "Blau?" ]] || die "question: $(frage beta-repo)"
[[ -z $(CLAUDECODE=1 a zeilen --json </dev/null | jq -r '.[].frage') ]] || die "question for a Claude"
ps=$(awk '{sub(/^.*\) /, ""); print $20}' "/proc/$$/stat")
jq -n --argjson pid $$ --arg ps "$ps" '{pid: $pid, procStart: $ps, sessionId: "sid-ich", cwd: "/", kind: "print"}' >"$ARBEIT_SESSIONS/$$.json"
[[ -z $(frage beta-repo) ]] || die "question for a process below a Claude"
rm "$ARBEIT_SESSIONS/$$.json"
o=$(claim beta-repo ordner)
setz beta-repo ordner "$S/sec/live/kunde"
[[ $(j | jq -r '.[0] | "\(.name) \(.zustand) \(.frage)"') == "beta-repo fragt " ]] || die "question from a no-egress folder: $(j)"
setz beta-repo ordner "$o"
[[ $(frage beta-repo) == "Blau?" ]] || die "question after the lock: $(frage beta-repo)"
mkdir -p "$HOME/.claude/projects/p"
echo sec/live >"$HOME/.claude/projects/p/sid-beta.jsonl"
[[ -z $(ARBEIT_EGRESS=$t/bin/egress-datei frage beta-repo) ]] || die "question of a session that read no-egress files"
rm -r "$HOME/.claude/projects"
for f in beta-repo alpha; do dialog "$f" null; done
# the state in the JSON is the one of liste: Claude's own status wins over the claim, with its time
live alpha "$S/alpha"
setz alpha sid sid-alpha-0000
f=$(grep -l '"sid-alpha-0000"' "$ARBEIT_SESSIONS"/*.json)
jq --argjson t "$((n - 30))" '.status = "waiting" | .statusUpdatedAt = $t * 1000' "$f" >"$f.n" && mv "$f.n" "$f"
[[ $(j | jq -c --argjson t "$((n - 30))" '.[] | select(.name == "alpha") | [.zustand, .seit == $t]') == '["fragt",true]' ]] || die "json state: $(j)"
[[ $(a liste --kurz) == *"alpha · fragt · "* ]] || die "liste state: $(a liste --kurz)"
rm -f "$f"
setz alpha sid sid-alpha
# lage missing, garbage, not an object, two documents, empty or hanging: no schritt, everything else stays
want=$(jq -c 'map(.schritt = "") | .[7].zustand = "zu"' <<<"$out")
for o in garbage '[1]' '{} {}' '{"sid-alpha":3}' ''; do
  [[ $(LAGE_OUT=$o j) == "$want" ]] || die "lage says '$o': $(LAGE_OUT=$o j)"
done
[[ $(ARBEIT_LAGE=$t/nichtda j) == "$want" ]] || die "lage missing"
SECONDS=0
[[ $(LAGE_SLEEP=20 j) == "$want" && $SECONDS -lt 10 ]] || die "lage hangs: $SECONDS s"
# the text output never asks lage
rm -f "$LOG.lage"
a liste >/dev/null; a zeile >/dev/null
[[ ! -e $LOG.lage ]] || die "text output calls lage"
# hin: exactly this session, also for the owner's key from a Claude env; a sid outside arbeit goes to lage
: >"$LOG"
TMUX=x CLAUDECODE=1 a hin my.proj
calls | grep -qxF 'switch-client -t =my_proj' || die "hin: $(calls)"
[[ ! -e $LOG.lage ]] || die "hin NAME asked lage"
: >"$LOG"
TMUX=x a hin sid-wild1-0000
[[ $(<"$LOG.lage") == "lage hin sid-wild1-0000" ]] || die "hin sid"
calls | grep -q '^switch-client' && die "hin sid switched tmux"
rc=0; LAGE_RC=1 a hin sid-wild1-0000 2>/dev/null || rc=$?
[[ $rc == 2 ]] || die "hin sid without a window: $rc"
rm -f "$LOG.lage"
for bad in alph nichtda --focus ""; do # no prefix match, no unknown name
  rc=0; TMUX=x a hin "$bad" 2>/dev/null || rc=$?
  [[ $rc == 2 ]] || die "hin accepted '$bad'"
done
rc=0; a hin 2>/dev/null || rc=$?
[[ $rc == 2 && ! -e $LOG.lage ]] || die "hin without a name"

# _menue: Alt+S opens the bar's list only for a terminal on this desktop, and only while the bar listens
cat >"$t/bin/hyprctl" <<'FAKE'
#!/usr/bin/env bash
case $1 in
globalshortcuts) printf '%s\n' "${LISTE:-none}" ;;
dispatch) printf '%s\n' "$HYPRLAND_INSTANCE_SIGNATURE $2" >>"$LOG.hypr"; exit "${HYPR_RC:-0}" ;;
esac
FAKE
klient() { env -i PATH="$PATH" "$@" sleep 300 & pids+=("$!"); pid=$!; until [[ $(tr '\0' ' ' <"/proc/$pid/cmdline") == "sleep 300 " ]]; do :; done; }
menue_rc() { rc=0; LISTE=${1-quickshell:sitzungen -> Menü} WAYLAND_DISPLAY=alt HYPRLAND_INSTANCE_SIGNATURE=alt a _menue "$pid" || rc=$?; }
klient WAYLAND_DISPLAY=wayland-1 HYPRLAND_INSTANCE_SIGNATURE=dieses
menue_rc
[[ $rc == 0 && $(<"$LOG.hypr") == 'dieses hl.dsp.global("quickshell:sitzungen")' ]] || die "_menue: $rc $(cat "$LOG.hypr")"
HYPR_RC=1 menue_rc
[[ $rc != 0 ]] || die "_menue: Hyprland refused"
rm "$LOG.hypr"
menue_rc none
[[ $rc != 0 ]] || die "_menue without the bar"
for e in SSH_CONNECTION SSH_TTY SSH_CLIENT; do
  klient WAYLAND_DISPLAY=wayland-1 HYPRLAND_INSTANCE_SIGNATURE=dieses "$e=192.0.2.7 1 2 3"
  menue_rc
  [[ $rc != 0 ]] || die "_menue over $e"
done
klient TERM=linux # no desktop of its own: that of the tmux server does not count
menue_rc
[[ $rc != 0 ]] || die "_menue without a desktop"
for pid in "" x 0 999999999 "1; id"; do
  menue_rc
  [[ $rc != 0 ]] || die "_menue '$pid'"
done
[[ ! -e $LOG.hypr ]] || die "_menue called Hyprland: $(<"$LOG.hypr")"

# _taste: Super+C and Super+N ask the bar while it listens; else HEAD and the next session, as without the bar
taste() { rm -f "$LOG.hypr"; : >"$LOG"; LISTE=$2 HYPRLAND_INSTANCE_SIGNATURE=dieses WAYLAND_DISPLAY=x a _taste "$1"; }
for x in sitzungen naechste; do
  taste "$x" $'quickshell:sitzungen -> Menü\nquickshell:naechste -> Weiter'
  [[ $(<"$LOG.hypr") == "dieses hl.dsp.global(\"quickshell:$x\")" ]] || die "_taste $x: $(cat "$LOG.hypr")"
  ! grep -q kitty "$LOG" || die "_taste $x: bar and arbeit"
done
setz HEAD zustand arbeitet; setz beta-repo zustand fragt
kitty_zeigt() { local i; for ((i = 0; i < 100; i++)); do ! grep -qxF "kitty --class cockpit tmux attach -t =$1" "$LOG" || return 0; sleep 0.05; done; die "no terminal with $1: $(cat "$LOG")"; }
taste sitzungen none; kitty_zeigt HEAD
taste naechste none; kitty_zeigt beta-repo
CURSESSION=beta-repo taste naechste none; kitty_zeigt beta-repo # tmux names the phone's session: no window here shows it
HYPR_RC=1 taste sitzungen 'quickshell:sitzungen -> Menü'; kitty_zeigt HEAD
rc=0; taste menue-zu none 2>/dev/null || rc=$?
[[ $rc == 2 ]] || die "_taste with another name: $rc"

# the menus sort themselves: below HEAD only what it started or was given, the others beside it; the sessions of a project
# together where the first of them needs him, its own one on top and below it only the topics
reset
a head >/dev/null; for x in alpha beta-repo plain my.proj; do a "$x" >/dev/null; done; a alpha "Erste Aufgabe" >/dev/null; a alpha "Zweite Aufgabe" >/dev/null
setz plain zustand fragt; setz alpha/zweite-aufgabe zustand fertig; setz my.proj zustand arbeitet von beta-repo
reihe() { a _auswahl "$@" | sed 's/\x1b\[[0-9;]*m//g' | tail -n +3 | cut -f2 | sed -E 's/^( *[^ ]+) .*/\1/'; }
soll='HEAD
plain
alpha
  erste-aufgabe
  zweite-aufgabe
beta-repo
  my.proj'
for x in "" --claude; do [[ $(reihe $x 150) == "$soll" ]] || die "order $x: $(reihe $x 150)"; done
setz plain projekt beta-repo # by its project, not by its name
[[ $(reihe 150) == $'HEAD\nbeta-repo\n  my.proj\n  plain\nalpha\n  erste-aufgabe\n  zweite-aufgabe' ]] || die "order, project: $(reihe 150)"
[[ $(claim alpha von) == vino ]] || die "the menu changed a claim"
# started by HEAD, by one that HEAD started, and by one of those that has closed since: all below HEAD. The same project does not pull the rest along
setz alpha von HEAD; setz alpha/erste-aufgabe von HEAD; setz beta-repo von HEAD; setz plain projekt plain von zwischen
mkdir -p "$t/state/sitzungen/alt"; echo '{"name":"zwischen","von":"davor"}' >"$t/state/sitzungen/alt/zwischen.json"; echo '{"name":"davor","von":"HEAD"}' >"$t/state/sitzungen/alt/davor.json"
for x in "" --claude; do
  [[ $(reihe $x 150) == $'HEAD\n  plain\n  alpha\n    erste-aufgabe\n  beta-repo\n    my.proj\nalpha/zweite-aufgabe' ]] || die "order, whose $x: $(reihe $x 150)"
done
echo '{"name":"davor","von":"zwischen"}' >"$t/state/sitzungen/alt/davor.json"; [[ $(timeout 20 bash "$tool" _auswahl 150 | grep -c '^plain') == 1 ]] || die "two closed ones that started each other"
rm "$t/state/sitzungen/alt/"{zwischen,davor}.json; [[ $(reihe 150) == *$'\nplain'* ]] || die "nobody knows whose: $(reihe 150)"
# the key u says what it does: out of HEAD, or below it; nothing for HEAD itself. Narrow it stands where there is room
fuss_s() { a _auswahl "${2:-150}" | grep "^$1"$'\t' | cut -f3 | sed 's/\\033\[[0-9;]*m//g'; }
for x in alpha my.proj; do [[ $(fuss_s $x) == 'Enter hin · r umbenennen · u aus HEAD holen · x schließen\n'* ]] || die "key u, $x: $(fuss_s $x)"; done
[[ $(fuss_s plain) == *' · u an HEAD geben · '* && $(fuss_s HEAD) != *'u a'* ]] || die "key u: $(fuss_s plain) / $(fuss_s HEAD)"
[[ $(fuss_s alpha 43) == *'\nu aus HEAD · m Menü · / suchen · Esc zu' && $(fuss_s plain 43) == *'\nu an HEAD · m Menü · / suchen · Esc zu' ]] || die "key u, narrow: $(fuss_s alpha 43)"
for x in 43 70 84 85 150; do for y in HEAD plain alpha; do
  (($(printf '%b\n' "$(fuss_s $y $x)" | LC_ALL=C.UTF-8 wc -L) <= x - 2)) || die "keys wider than $x: $(fuss_s $y $x)"
done; done
for x in alpha alpha/erste-aufgabe beta-repo; do setz "$x" von vino; done; setz plain von vino projekt beta-repo
# with vino's authority Alt+A asks lib-egress.sh about each session, all at once, and Alt+S, which does not show it, never: it took a second
printf 'ja\talle\t0\t%s\n' "$(($(date +%s) + 600))" >"$t/state/vollmacht"
printf '#!%s\necho x >>"%s"\nsleep 1\nexec bash "%s" "$@"\n' "$BASH" "$t/gefragt" "$ARBEIT_EGRESS" >"$t/bin/egress-langsam"
ARBEIT_EGRESS=$t/bin/egress-langsam a _auswahl 150 >/dev/null; [[ ! -e $t/gefragt ]] || die "Alt+S asks about the authority"
n=$(date +%s%N); out=$(ARBEIT_EGRESS=$t/bin/egress-langsam a _auswahl --claude 150); n=$((($(date +%s%N) - n) / 1000000))
((n < 3000)) || die "the menu asks one after the other: $n ms for six sessions"
[[ $(grep -cF '[Vollmacht ' <<<"$out") == 6 ]] || die "authority in the menu: $out"
rm "$t/state/vollmacht"
echo j | a zu HEAD >/dev/null
[[ $(reihe 150) == $'beta-repo\n  my.proj\n  plain\nalpha\n  erste-aufgabe\n  zweite-aufgabe' ]] || die "order without HEAD: $(reihe 150)"
echo j | a zu alpha >/dev/null # without its own one: the whole names, or nobody knows whose topic it is
[[ $(reihe 150) == $'beta-repo\n  my.proj\n  plain\nalpha/erste-aufgabe\nalpha/zweite-aufgabe' ]] || die "order without the own session: $(reihe 150)"

# the name of a new session says what it is about, not who asked for it and when
heisst() { reset; a alpha >/dev/null; a alpha "$1" >/dev/null; [[ $(sess | tail -n1) == "alpha/$2" ]] || die "name of '$1': $(sess | tail -n1)"; }
heisst 'Ziel (vino, 2026-12-27: "kannst du alle sessions unter dir versammeln", dann mit Bild der Liste)' sessions-versammeln-bild
heisst 'Auftrag von vino (2026-12-27, über slayerpc-9756eb19): Die Suche alpha messbar verbessern, mit Vergleich' suche-messbar-verbessern
heisst 'Ziel: Farben am Handy ändern' farben-handy-aendern
heisst 'alpha: das alphabet lernen' alphabet-lernen # the project goes only as a whole word
heisst '2026-12-27' 2026-12-27 # nothing better in it
echo "part 1 passed"
exit 0
fi

# ── names and reading with a real tmux (own server, own state) ──
# The fake Claude sits in a pane and runs the hook the way Claude does: as its child, JSON on stdin.
rm "$t/bin/tmux"
unset ARBEIT_NAME CLAUDE_CODE_ENTRYPOINT PANECMD CURSESSION
export ARBEIT_SOCKET=arbeit-namen-test TMUX_TMPDIR=$t/tm ARBEIT_PROJECTS=$t/gespraeche FEED=$t/feed ARBEIT_TOOL=$tool SHELL=$BASH
export HISTFILE= # else each bash in a window writes .bash_history when the server stops, while the folder is being removed
mkdir -p "$TMUX_TMPDIR" "$FEED" "$ARBEIT_PROJECTS/p"
trap 'tmux kill-server 2>/dev/null || true; kill "${pids[@]}" 2>/dev/null || true; rm -rf "$t"' EXIT
real=$(command -v tmux)
printf '#!%s\nexec %q -L arbeit-namen-test -f /dev/null "$@"\n' "$BASH" "$real" >"$t/bin/tmux"
cat >"$t/bin/claude" <<'FAKE'
#!/usr/bin/env bash
# registers itself like Claude, then runs every command file that the test puts into $FEED/<pane>/
[[ $1 != agents ]] || exit 1
d=$FEED/${TMUX_PANE#%}
mkdir -p "$d"
[[ $1 == -p ]] || rm -f "$d"/*
[[ $1 != -p ]] || d=$FEED/p # claude -p "command": registers too, but has no terminal
ps=$(awk '{sub(/^.*\) /, ""); print $20}' "/proc/$$/stat")
jq -n --argjson pid $$ --arg ps "$ps" --arg cwd "$PWD" '{pid: $pid, procStart: $ps, sessionId: "x", cwd: $cwd, kind: "interactive", entrypoint: "cli"}' >"$ARBEIT_SESSIONS/$$.json"
if [[ $1 == -p ]]; then CLAUDECODE=1 bash -c "$2" </dev/null; rc=$?; rm "$ARBEIT_SESSIONS/$$.json"; exit "$rc"; fi
touch "$d/da"
while :; do
  if [[ -f $d/los ]]; then
    rm "$d/los"
    CLAUDECODE=1 bash "$d/cmd" >"$d/out" 2>"$d/err" <"$d/in"; echo $? >"$d/rc"
    touch "$d/fertig"
  fi
  sleep 0.02
done
FAKE
cat >"$t/bin/egress" <<'FAKE'
#!/usr/bin/env bash
scrub() { local x; x=$(cat); printf '%s\n' "$x" | sed 's/geheim[0-9]*/[REDACTED]/g'; } # an empty line for nothing, as the real one
if [[ ${BASH_SOURCE[0]} == "$0" ]]; then
  [[ $1 == */sec/live/* ]] || { [[ -n ${2:-} ]] && grep -q sec/live "$2"; }
fi
FAKE
find "$t/bin" -type f -exec chmod +x {} + # not the link to bash
warte() { local i; for ((i = 0; i < 300; i++)); do eval "$1" 2>/dev/null && return 0; sleep 0.05; done; die "timeout: $1 (lines ${BASH_LINENO[*]})"; }
da() { warte "[[ -f $FEED/${1#%}/da ]]"; }
neustart() { rm -f "$FEED/${1#%}/da"; tmux respawn-pane -k -t "$1" "${@:2}"; da "$1"; } # PANE ARGS: another Claude in it
# im PANE COMMAND [STDIN]: run a command as a child of the Claude in PANE; output in $out, exit code in $rc
im() {
  local d=$FEED/${1#%}
  rm -f "$d/fertig"; printf '%s\n' "$2" >"$d/cmd"; printf '%s' "${3:-}" >"$d/in"; touch "$d/los"
  warte "[[ -f $d/fertig ]]"
  out=$(cat "$d/out" "$d/err") rc=$(<"$d/rc")
}
# ev PANE EVENT SID CWD [SOURCE|PROMPT] [TITLE]
# shellcheck disable=SC2016 # expands in the pane
ev() {
  im "$1" 'bash "$ARBEIT_TOOL" _haken' "$(jq -cn --arg e "$2" --arg s "$3" --arg c "$4" --arg x "${5:-}" --arg t "${6:-}" \
    '{hook_event_name: $e, session_id: $s, cwd: $c} + (if $e == "SessionStart" then {source: $x} elif $e == "UserPromptSubmit" then {prompt: $x} else {} end)
      + (if $t == "" then {} else {session_title: $t} end)')"
  [[ $rc == 0 ]] || die "hook rc $rc: $out"
}
titel() { jq -r '.hookSpecificOutput.sessionTitle // empty' <<<"$out"; }
wo() { tmux display -p -t "$1" '#{session_name}'; }
# passt PANE NAME: tmux, claim and the picker agree, and no other claim has this pane
passt() {
  [[ $(wo "$1") == "${2//./_}" ]] || die "tmux: $(wo "$1") instead of $2 (line ${BASH_LINENO[0]})"
  [[ $(claim "$2" name) == "$2" && $(claim "$2" pane) == "$1" ]] || die "claim $2 (line ${BASH_LINENO[0]})"
  [[ $(jq -r --arg p "$1" 'select(.pane == $p) | .name' "$t"/state/sitzungen/*.json | wc -l) == 1 ]] || die "two claims for $1"
  TMUX=x PICK='' a wahl >/dev/null 2>&1 || true
  cut -f1 "$LOG.fzf" | gq -xF -- "$2" || die "picker lacks $2: $(cat "$LOG.fzf")"
}
frisch() { # everything empty, a commit in alpha and one worktree
  tmux kill-server 2>/dev/null || true
  reset
  FEED=$(mktemp -d "$t/feed.XXXX")
  git -C "$S/alpha" -c user.email=t@t -c user.name=t commit -q --allow-empty -m x
  git -C "$S/alpha" worktree add -q "$S/alpha/.worktrees/farben" -b farben 2>/dev/null
}
sitzung() { tmux new-session -d -P -F '#{pane_id}' -x 120 -y 30 -c "$2" ${1:+-s "$1"} claude; }

if [[ $teil =~ ^[56]$ ]]; then
# ── the picker as the surface, and sessions taken in by hand ──
# This Claude goes on with the conversation it is asked for, like the real one (tried on 2026-12-26 with 2.1.358): the same
# session id, "No conversation found" and exit 1 without a file, and SIGTERM ends it cleanly.
cat >"$t/bin/claude" <<'FAKE'
#!/usr/bin/env bash
if [[ $1 == agents ]]; then [[ -z ${AGENTEN:-} ]] || cat "$AGENTEN"; exit "${AGENTEN_RC:-0}"; fi
printf '%s\n' "$PWD: $*" >>"$LOG.claude"
sid=${NEUE_SID:-neu-$$}
while (($#)); do
  if [[ $1 == --resume ]]; then
    sid=$2
    v=("$ARBEIT_PROJECTS"/*/"$sid.jsonl")
    [[ -f ${v[0]} && ! -e $FEED/kaputt ]] || { echo "No conversation found with session ID: $sid"; exit 1; }
  fi
  shift
done
f=$ARBEIT_SESSIONS/$$.json
trap 'rm -f "$f"; exit 143' TERM
ps=$(awk '{sub(/^.*\) /, ""); print $20}' "/proc/$$/stat")
jq -n --argjson pid $$ --arg ps "$ps" --arg cwd "$PWD" --arg s "$sid" '{pid: $pid, procStart: $ps, sessionId: $s, cwd: $cwd, kind: "interactive", entrypoint: "cli", status: "idle"}' >"$f.neu"
mv "$f.neu" "$f"
echo "Claude $sid"
while :; do sleep 0.1; done
FAKE
frisch
export FEED LOG ARBEIT_STATUS=$t/kontext ARBEIT_LAGE=$t/bin/true
mkdir -p "$ARBEIT_STATUS"
# gespraech SID DIR PROMPT [TITLE] [ENTRYPOINT]: a conversation file as Claude keeps it
gespraech() {
  local d=$ARBEIT_PROJECTS/${2//[^A-Za-z0-9]/-}
  mkdir -p "$d"
  {
    jq -cn --arg s "$1" --arg d "$2" --arg e "${5:-cli}" '{type: "attachment", cwd: $d, entrypoint: $e, sessionId: $s}'
    jq -cn --arg s "$1" --arg d "$2" --arg e "${5:-cli}" --arg p "$3" '{type: "user", message: {role: "user", content: $p}, cwd: $d, entrypoint: $e, sessionId: $s}'
    jq -cn '{type: "assistant", message: {content: [{type: "text", text: "Antwort steht hier"}]}}'
    [[ -z ${4:-} ]] || jq -cn --arg t "$4" '{type: "custom-title", customTitle: $t}'
  } >"$d/$1.jsonl"
}
draussen() { "$real" -L draussen -f /dev/null "$@"; } # a terminal that has nothing to do with our tmux
trap 'tmux kill-server 2>/dev/null || true; draussen kill-server 2>/dev/null || true; "$real" -L schirm kill-server 2>/dev/null || true; kill "${pids[@]}" 2>/dev/null || true; rm -rf "$t"' EXIT
akte() { grep -l "\"$1\"" "$ARBEIT_SESSIONS"/*.json 2>/dev/null | head -n1; }
lebt_noch() { [[ -n $(akte "$1") ]] && kill -0 "$(jq .pid "$(akte "$1")")" 2>/dev/null; }
sagt() { local f; f=$(akte "$1"); jq --arg s "$2" '.status = $s' "$f" >"$t/sagt" && mv "$t/sagt" "$f"; }
im_tmux() { tmux new-session -d -P -F '#{pane_id}' -x 120 -y 30 -c "$2" -e "NEUE_SID=$1" ${3:+-s "$3"} claude; }
ausserhalb() { draussen new-session -d -x 120 -y 30 -c "$2" -e "NEUE_SID=$1" claude; warte "lebt_noch $1"; }
nein() { # nein RC TEXT COMMAND…: it says so and does nothing
  local vor r=0 w=$1 x=$2
  shift 2
  vor=$(ls "$t/state/sitzungen"; tmux list-sessions -F '#S' 2>/dev/null)
  out=$("$@" 2>&1 <<<j) || r=$?
  [[ $r == "$w" && $out == *"$x"* ]] || die "'$x' expected (line ${BASH_LINENO[0]}): $r $out"
  [[ $(ls "$t/state/sitzungen"; tmux list-sessions -F '#S' 2>/dev/null) == "$vor" ]] || die "it did something (line ${BASH_LINENO[0]})"
}
fi

if [[ $teil == 6 ]]; then
# ── sessions on another tmux server that is called the same (its socket is in another folder), and sessions put below HEAD ──
dort() { TMUX_TMPDIR=$t/dort "$@"; }
trap 'dort tmux kill-server 2>/dev/null || true; tmux kill-server 2>/dev/null || true; kill "${pids[@]}" 2>/dev/null || true; rm -rf "$t"' EXIT
mkdir -p "$t/dort"
zeile_von() { a _auswahl "${@:2}" | sed 's/\x1b\[[0-9;]*m//g' | grep "^$1"$'\t'; }
suche=beta-repo/suche-bauen akte_suche=$t/state/sitzungen/beta-repo__suche-bauen.json
gespraech o-eins "$S/alpha" "Farben"; gespraech o-zwei "$S/beta-repo" "Suche bauen"; gespraech o-drei "$S/beta-repo" "Etwas anderes"
# there: one opened by hand in a session with a name, one that arbeit started. Here: a terminal with the name and the pane number of the first
dort im_tmux o-eins "$S/alpha" alpha >/dev/null; warte 'lebt_noch o-eins'; dort a einreihen o-eins </dev/null >/dev/null
dort a einreihen o-zwei </dev/null >/dev/null; warte 'lebt_noch o-zwei'
[[ $(claim alpha server) == "$t/dort/"* && $(claim "$suche" server) == "$t/dort/"* ]] || die "not made there: $(cat "$t"/state/sitzungen/*.json)"
tmux new-session -d -s alpha -x 120 -y 30 "echo 'Schirm von hier'; exec sleep 300"
[[ $(tmux display -p -t =alpha: '#{pane_id}') == "$(claim alpha pane)" ]] || die "the pane numbers differ, the test shows nothing"
a head >/dev/null; k=$(claim HEAD pane); warte '[[ $(ls "$ARBEIT_SESSIONS" | wc -l) == 3 ]]'

# in every list, marked; Alt+S also shows the terminal here with the same name
out=$(a liste); gq -E '^alpha +wartet .* anderes tmux · Farben' <<<"$out" && gq -E "^$suche +wartet .* anderes tmux" <<<"$out" || die "liste: $out"
a zeilen --json | jq -e '[.[] | select(.schliesst == "anderes tmux" and (.wild | not) and .tmux == "") | .name] == ["alpha", "beta-repo/suche-bauen"]' >/dev/null || die "json: $(a zeilen --json)"
for b in 150 100 60; do
  [[ $(zeile_von alpha "$b") == *wartet*"anderes tmux"* && $(zeile_von alpha --claude "$b") == *wartet*"anderes tmux"* ]] || die "row $b: $(zeile_von alpha "$b") / $(zeile_von alpha --claude "$b")"
done
[[ $(zeile_von '\$[0-9]*' 150) == *alpha*Terminal* ]] || die "the terminal here is gone: $(a _auswahl 150)"
[[ $(zeile_von HEAD 150) != *"anderes tmux"* ]] || die "HEAD is here"
# the preview shows the screen there, not that of the same pane number here
for x in _vorschau _vorschau_claude; do
  out=$(FZF_PREVIEW_COLUMNS=120 FZF_PREVIEW_LINES=9 a "$x" alpha ""); [[ $out == *"Claude o-eins"* && $out != *"Schirm von hier"* ]] || die "$x: $out"
done
# the next one that waits is always one of here
WAYLAND_DISPLAY=x a naechste; warte 'grep -q "^kitty" "$LOG"'; grep -qF "attach -t =HEAD" "$LOG" || die "naechste: $(grep ^kitty "$LOG")"
# a message is typed there, never into the pane with that number here
out=$(a sag alpha "Hallo dort"); [[ $out == "Getippt in alpha." ]] || die "sag: $out"
warte 'dort tmux capture-pane -p -t =alpha: | gq "Hallo dort"'; tmux capture-pane -p -t =alpha: | gq "Hallo dort" && die "typed into the wrong pane"
# the pane has the number of a claim from before that server started again: whoever is in it now gets nothing
v=$(claim alpha start); setz alpha start 5; out=$(a sag alpha "Zu spät"); [[ $out == *"nichts getippt"* ]] || die "sag to an old number: $out"; setz alpha start "$v"
# an open question: `lies` shows the screen there
sagt o-eins waiting; out=$(a lies alpha); [[ $out == *"Claude o-eins"* && $out != *"Schirm von hier"* ]] || die "lies: $out"; sagt o-eins idle
# HEAD is no session to take in, from there neither
v=$(jq -r 'select(.cwd == env.HOME) | .sessionId' "$ARBEIT_SESSIONS"/*.json); setz HEAD sid "$v"
nein 2 "HEAD" dort a einreihen "$v"; lebt_noch "$v" || die "HEAD ended"; setz HEAD sid ""
# Enter opens it there: a new window with a terminal of that server
: >"$LOG"; (export WAYLAND_DISPLAY=x TMUX="$(tmux display -p '#{socket_path}'),1,0" ARBEIT_CLIENT=x; a hin alpha); warte 'grep -qF "kitty --class cockpit tmux attach -t =alpha" "$LOG"'
[[ $(<"$LOG.kitty") == "$t/dort|" ]] || die "the window asks another server: $(<"$LOG.kitty")"

# below HEAD: by name, then all; only who gets the news changes
printf 'ja\talle\t0\t%s\n' "$(($(date +%s) + 600))" >"$t/state/vollmacht"; vor=$(cat "$t/state/vollmacht")
[[ $(zeile_von alpha 150) == $'alpha\talpha '* ]] || die "vino started it, but it stands below HEAD: $(zeile_von alpha 150)"
im_tmux h-eins "$S/my.proj" hier >/dev/null; warte 'lebt_noch h-eins'; a einreihen h-eins </dev/null >/dev/null
nein 2 "keine Sitzung" a unter HEAD gibt-es-nicht; nein 2 "HEAD" a unter HEAD HEAD; nein 2 "Aufruf" a unter alpha hier; nein 2 "Aufruf" a unter HEAD
a unter HEAD hier >/dev/null; [[ $(claim hier von) == HEAD && $(claim alpha von) == vino ]] || die "von: $(claim hier von), $(claim alpha von)"
[[ $(zeile_von hier 150) == $'hier\t  hier'* ]] || die "not below HEAD: $(zeile_von hier 150)"
im_tmux w-wild "$S/plain" >/dev/null; warte 'lebt_noch w-wild'
out=$(a unter HEAD alle); [[ $out == *"ohne Eintrag: 1"* ]] || die "alle: $out"
for x in alpha "$suche" hier; do [[ $(claim "$x" von) == HEAD && $(zeile_von "$x" 150) == "$x"$'\t  '"$x"* ]] || die "alle, $x: $(zeile_von "$x" 150)"; done
[[ $(claim HEAD von) == vino && $(cat "$t/state/vollmacht") == "$vor" ]] || die "HEAD or the authority changed"
# and out again: by name, also one that stands there through another one, by the key, then all. The other one keeps its own; nothing closes
nein 2 "keine Sitzung" a aus HEAD gibt-es-nicht; nein 2 "HEAD" a aus HEAD HEAD; nein 2 "Aufruf" a aus alpha hier; nein 2 "Aufruf" a aus HEAD
setz hier von alpha; [[ $(zeile_von hier 150) == $'hier\t    hier'* ]] || die "below alpha: $(zeile_von hier 150)"
x=$(tmux list-sessions -F '#S'); out=$(CLAUDECODE=1 a aus HEAD hier </dev/null); [[ $out == "Aus HEAD geholt: hier" && $(claim hier von) == vino && $(claim alpha von) == HEAD && $(zeile_von hier 150) == $'hier\thier '* ]] || die "out: $out $(zeile_von hier 150)"
nein 2 "nicht unter HEAD" a aus HEAD hier
out=$(a _griff u hier </dev/null); [[ $out == "Unter HEAD: hier" && $(claim hier von) == HEAD ]] || die "key u, in: $out"
out=$(a _griff u hier </dev/null); [[ $out == "Aus HEAD geholt: hier" && $(claim hier von) == vino ]] || die "key u, out: $out"
setz hier von alpha; a _griff u hier </dev/null >/dev/null; [[ $(claim hier von) == vino ]] || die "key u, through another one: $(claim hier von)"
nein 2 "HEAD" a _griff u HEAD; nein 2 "einreihen" a _griff u w-wild
[[ $(tmux list-sessions -F '#S') == "$x" && $(cat "$t/state/vollmacht") == "$vor" ]] || die "it closed something, or changed the authority"
mkdir -p "$t/state/sitzungen/alt"; echo '{"name":"zwischen","von":"HEAD"}' >"$t/state/sitzungen/alt/zwischen.json"; setz alpha von zwischen; setz hier von alpha
a aus HEAD alle >/dev/null; rm "$t/state/sitzungen/alt/zwischen.json"; [[ $(claim alpha von) == vino && $(claim "$suche" von) == vino && $(claim hier von) == alpha && $(claim HEAD von) == vino ]] || die "out, alle: $(cat "$t"/state/sitzungen/*.json)"
[[ $(zeile_von alpha 150) == $'alpha\talpha '* && $(zeile_von hier 150) == $'hier\t  hier'* ]] || die "out, alle: $(a _auswahl 150)"
gq -P '\taus HEAD hier$' <"$t/state/protokoll" || die "not in the log: $(cat "$t/state/protokoll")"
a unter HEAD alle >/dev/null
# wache tells about them, and knows the same pane number here and there apart
export ARBEIT_TAKT=0.2
tmux kill-session -t =alpha; im_tmux h-zwei "$S/plain" platz >/dev/null; warte 'lebt_noch h-zwei'; a einreihen h-zwei </dev/null >/dev/null; a unter HEAD platz >/dev/null
setz platz pane "$(claim alpha pane)"; for x in alpha "$suche" hier platz; do setz "$x" zustand_seit "$(($(date +%s) - 60))"; done
out=$(TMUX_PANE=$k a wache </dev/null | sort | paste -sd' '); [[ $out == "alpha: wartet $suche: wartet hier: wartet platz: wartet" ]] || die "wache: $out"
mv "$t/state/sitzungen/platz.json" "$t/platz"; setz alpha zustand_seit 5; setz hier zustand arbeitet; out=$(TMUX_PANE=$k timeout 20 bash "$tool" wache </dev/null) || true; [[ $out == "alpha: wartet" ]] || die "wache, same number, and closed is no news: $out"
# taken out while it works: HEAD hears nothing more of it, not even that it closes; given back it is told at once
sagt h-eins busy; TMUX_PANE=$k timeout 2 bash "$tool" wache </dev/null >/dev/null || true
grep -q "arbeitet .*hier$\|arbeitet .*hier"$'\t' "$t/state/wache-HEAD" || die "the test shows nothing: $(cat "$t/state/wache-HEAD")"
a aus HEAD hier >/dev/null; sagt h-eins idle; setz hier zustand wartet zustand_seit 7
rc=0; out=$(TMUX_PANE=$k timeout 2 bash "$tool" wache </dev/null) || rc=$?; [[ $rc == 124 && -z $out ]] || die "wache, taken out: $out"
mv "$t/state/sitzungen/hier.json" "$t/hier"
rc=0; out=$(TMUX_PANE=$k timeout 2 bash "$tool" wache </dev/null) || rc=$?; [[ $rc == 124 && -z $out ]] || die "wache, taken out and closed: $out"
cp "$t/hier" "$t/state/sitzungen/hier.json"; a unter HEAD hier >/dev/null; out=$(TMUX_PANE=$k timeout 20 bash "$tool" wache </dev/null) || true; [[ $out == "hier: wartet" ]] || die "wache, given back: $out"
# its Claude there ends: HEAD hears of it
kill "$(jq .pid "$(akte o-eins)")"; warte '! lebt_noch o-eins'
rc=0; out=$(TMUX_PANE=$k timeout 2 bash "$tool" wache </dev/null) || rc=$?; [[ $rc == 124 && -z $out ]] || die "wache: gone, but its claim does not say so: $out"
setz alpha zustand zu
rc=0; out=$(TMUX_PANE=$k timeout 2 bash "$tool" wache </dev/null) || rc=$?; [[ $rc == 124 && -z $out ]] || die "wache, ended there: $out"

# taken in: the question for vino as for one outside tmux, then it goes on here under its name
nein 2 "vino selbst" env CLAUDECODE=1 bash "$tool" einreihen o-zwei; lebt_noch o-zwei || die "a Claude ended it"
sagt o-zwei busy; nein 1 "arbeitet gerade" a einreihen o-zwei; sagt o-zwei idle
out=$(a einreihen o-zwei <<<n); [[ $out == *"Nichts getan"* ]] && lebt_noch o-zwei && [[ $(claim "$suche" server) == "$t/dort/"* ]] || die "No: $out"
out=$(a _griff e "$suche" <<<n); [[ $out == *"Suche bauen"*"Nichts getan"* ]] || die "the key e: $out"
alt=$(jq .pid "$(akte o-zwei)"); setz "$suche" halten true
out=$(a einreihen o-zwei <<<j) || die "taken in: $out"
! kill -0 "$alt" 2>/dev/null || die "the old one lives"
warte 'lebt_noch o-zwei'; passt "$(claim "$suche" pane)" "$suche"
[[ $(claim "$suche" sid) == o-zwei && $(claim "$suche" halten) == true && $(claim "$suche" von) == HEAD && $(claim "$suche" server) == "$t/tm/"* && $(claim "$suche" zustand) == wartet ]] || die "claim: $(cat "$akte_suche")"
[[ $(jq -r .server "$t/state/sitzungen/alt/${akte_suche##*/}") == "$t/dort/"* ]] || die "the old claim is not kept"
a liste | gq "^$suche .*anderes tmux" && die "still elsewhere: $(a liste)"
nein 2 "schon in der Liste" a einreihen o-zwei
# its old window there has the same name: neither its shell nor a new Claude in it speaks for the claim here
vor=$(cat "$akte_suche")
dort tmux respawn-pane -k -t "=$suche:" "bash $tool fertig Falsch; echo rc=\$?; exec sleep 300"; warte 'dort tmux capture-pane -p -t "=$suche:" | gq "rc=[0-9]"'
[[ $(cat "$akte_suche") == "$vor" ]] || die "the old window changed the claim: $(cat "$akte_suche")"
dort tmux respawn-pane -k -t "=$suche:" -c "$S/beta-repo" -e NEUE_SID=o-drei claude; warte 'lebt_noch o-drei'; dort a einreihen o-drei </dev/null >/dev/null
[[ $(cat "$akte_suche") == "$vor" && $(jq -r 'select(.sid == "o-drei") | .server' "$t"/state/sitzungen/*.json) == "$t/dort/"* ]] || die "a new Claude there took the claim: $(cat "$t"/state/sitzungen/*.json)"
# an arbeit from before this rule wrote "zu" by the name of its session, a moment after its Claude had ended: not into the new claim
printf '#!/bin/bash\nNEUE_SID=o-vier claude\nsleep 1; f=$ARBEIT_STATE/sitzungen/vier.json; jq ".zustand = \\"zu\\"" "$f" >"$f.x" && mv "$f.x" "$f"\nexec sleep 300\n' >"$t/alt-arbeit"
gespraech o-vier "$S/plain" "Vier"; dort tmux new-session -d -s vier -c "$S/plain" "bash $t/alt-arbeit _lauf vier"; warte 'lebt_noch o-vier'; dort a einreihen o-vier </dev/null >/dev/null
out=$(a einreihen o-vier <<<j) || die "vier: $out"
sleep 1.5; [[ $(claim vier zustand) == wartet && $(claim vier server) == "$t/tm/"* ]] || die "the old arbeit wrote into the new claim: $(claim vier zustand)"
echo "part 6 passed"
exit 0
fi

if [[ $teil == 5 ]]; then
# in tmux, no claim: taken in at once, with the topic of its conversation, a title, or the name given
gespraech s-eins "$S/alpha" "Bitte mach die Farben schöner"
p=$(im_tmux s-eins "$S/alpha"); warte 'lebt_noch s-eins'
out=$(a zeilen --json); jq -e --arg s "$(wo "$p")" '.[0] | .wild and .tmux == $s' <<<"$out" >/dev/null || die "a wild one in tmux: $out"
a einreihen s-eins </dev/null >/dev/null
passt "$p" alpha/farben-schoener
[[ $(claim alpha/farben-schoener sid) == s-eins && $(claim alpha/farben-schoener ordner) == "$S/alpha" && $(claim alpha/farben-schoener hand) == false ]] || die "claim: $(cat "$t"/state/sitzungen/*.json)"
[[ $(claim alpha/farben-schoener auftrag) == "Bitte mach die Farben schöner" ]] || die "task: $(claim alpha/farben-schoener auftrag)"
nein 2 "alpha/farben-schoener" a einreihen s-eins
p=$(im_tmux s-zwei "$S/beta-repo"); warte 'lebt_noch s-zwei' # has not written anything yet
a einreihen s-zwei "Mein Name" </dev/null >/dev/null
passt "$p" Mein-Name; [[ $(claim Mein-Name hand) == true ]] || die "a name by hand"
gespraech s-drei "$S/plain" "egal" "plain/titel"
p=$(tmux split-window -d -P -F '#{pane_id}' -t =Mein-Name: -c "$S/plain" -e NEUE_SID=s-drei claude); warte 'lebt_noch s-drei'
a einreihen s-drei </dev/null >/dev/null
passt "$p" plain/titel; tmux has-session -t =Mein-Name || die "the other one is gone"
# nothing leaves a no-egress folder with a name
mkdir -p "$S/sec/live/kunde"; gespraech s-eng "$S/sec/live/kunde" "Passwort von Müller"
p=$(im_tmux s-eng "$S/sec/live/kunde"); warte 'lebt_noch s-eng'
a einreihen s-eng </dev/null >/dev/null; passt "$p" kunde; [[ -z $(claim kunde auftrag) ]] || die "topic from a no-egress folder"

# outside tmux: the folder and the topic, a question, then exactly this Claude ends and the conversation goes on in its own session
gespraech d-eins "$S/beta-repo" "Suche bauen"; gespraech d-zwei "$S/beta-repo" "Etwas anderes"
ausserhalb d-eins "$S/beta-repo"; ausserhalb d-zwei "$S/beta-repo"
out=$(a einreihen d-eins <<<n); [[ $out == *"~/src/beta-repo"*"Suche bauen"* ]] && lebt_noch d-eins || die "No: $out"
[[ ! -e $t/state/sitzungen/beta-repo__suche-bauen.json ]] || die "No opened it"
sagt d-eins busy; nein 1 "arbeitet gerade" a einreihen d-eins; lebt_noch d-eins || die "ended while it worked"
sagt d-eins waiting; nein 1 "Frage offen" a einreihen d-eins; lebt_noch d-eins || die "ended with an open question"
sagt d-eins idle; nein 2 "vino selbst" env CLAUDECODE=1 bash "$tool" einreihen d-eins; lebt_noch d-eins || die "a Claude ended it"
alt=$(jq .pid "$(akte d-eins)"); : >"$LOG.claude"
out=$(a einreihen d-eins <<<j) || die "outside: $out"
! kill -0 "$alt" 2>/dev/null || die "the old one lives"
lebt_noch d-zwei || die "the wrong one ended"
p=$(claim beta-repo/suche-bauen pane); warte 'lebt_noch d-eins'; passt "$p" beta-repo/suche-bauen
[[ $(claim beta-repo/suche-bauen sid) == d-eins && $(<"$LOG.claude") == "$S/beta-repo: --resume d-eins --name beta-repo/suche-bauen --permission-mode auto --autocompact 250k" ]] || die "resumed: $(<"$LOG.claude")"
# what cannot come back is not ended: no conversation file, the folder is gone
ausserhalb d-leer "$S/plain"; nein 1 "noch kein Gespräch" a einreihen d-leer; lebt_noch d-leer || die "ended without a file"
mkdir "$S/weg"; gespraech d-weg "$S/weg" "x"; ausserhalb d-weg "$S/weg"; rmdir "$S/weg"
nein 1 "gibt es nicht mehr" a einreihen d-weg; lebt_noch d-weg || die "ended without a folder"
# it does not open: the command to get it back is on the screen, here and in its own window
touch "$FEED/kaputt"; rc=0
out=$(a einreihen d-zwei Kaputt <<<j) || rc=$?
[[ $rc == 1 && $out == *"cd $S/beta-repo && claude --resume d-zwei"* ]] || die "not opened: $rc $out"
warte 'tmux capture-pane -p -t =Kaputt: | gq -F "claude --resume d-zwei"'
rm "$FEED/kaputt"; a zu Kaputt <<<j >/dev/null

# a conversation that has ended: chosen from the list of the last ones, by hand the same way
gespraech z-alt "$S/plain" "Uralte Sache"; touch -d '3 days ago' "$ARBEIT_PROJECTS"/*/z-alt.jsonl
gespraech z-sdk "$S/plain" "claude -p" "" sdk-cli
gespraech z-eng "$S/sec/live/kunde" "Geheimer Auftrag"
gespraech z-neu "$S/plain" "Neue Sache, geheim77" "plain/neue-sache"
# one that begins with a picture: its content is a list
v=$(echo "$ARBEIT_PROJECTS"/*/z-alt.jsonl); v=${v%/*}/z-bild.jsonl
jq -cn --arg d "$S/plain" '{type: "user", message: {content: [{type: "image"}, {type: "text", text: "Was ist auf dem Bild"}]}, cwd: $d, entrypoint: "cli"},
  {type: "user", message: {content: "und noch etwas"}, cwd: $d, entrypoint: "cli"}' >"$v"; touch -d '2 days ago' "$v"
PICK=z-alt a einreihen </dev/null >/dev/null
gq -E '^z-alt.*3 T.*plain.*Uralte Sache' <"$LOG.fzf" && gq -E '^z-neu.*plain/neue-sache' <"$LOG.fzf" && gq -E '^z-bild.*Was ist auf dem Bild' <"$LOG.fzf" || die "last conversations: $(cat "$LOG.fzf")"
[[ $(grep -nE '^(d-leer|z-neu|z-alt)' "$LOG.fzf" | cut -d: -f2 | cut -f1 | paste -sd' ') == "d-leer z-neu z-alt" ]] || die "order: $(cat "$LOG.fzf")"
grep -E 'z-sdk|s-eins|d-eins|geheim77|Geheimer' "$LOG.fzf" && die "this does not belong there"
warte 'lebt_noch z-alt'; passt "$(claim plain/uralte-sache pane)" plain/uralte-sache
# its window is gone, its claim still there (after a restart of the laptop): it can come back, by its ID and from the choice
for x in z-alt ""; do
  f=$(akte z-alt); tmux kill-session -t =plain/uralte-sache; warte '! lebt_noch z-alt'; rm -f "$f"; setz plain/uralte-sache start 1
  PICK=z-alt a einreihen $x </dev/null >/dev/null || die "a claim without a window keeps the conversation away"
  [[ -n $x ]] || gq '^z-alt' <"$LOG.fzf" || die "not in the choice: $(cat "$LOG.fzf")"
  warte 'lebt_noch z-alt'
done
PICK='' a einreihen </dev/null >/dev/null || die "Esc in the choice is no mistake"
mkdir -p "$t/leer"; PICK='' ARBEIT_PROJECTS=$t/leer a einreihen </dev/null >/dev/null; grep -q '^$' "$LOG.fzf" && die "an empty row without old conversations"
# chosen before the old ones are read
mkdir "$t/schnell"; printf '#!/bin/sh\nIFS= read -r x; printf "%%s\\n" "$x"\n' >"$t/schnell/fzf"; chmod +x "$t/schnell/fzf"
nein 1 "noch kein Gespräch" env PATH="$t/schnell:$PATH" bash "$tool" einreihen
nein 2 "kein Gespräch" a einreihen gibt-es-nicht
nein 2 "kein Gespräch" a einreihen '../../x'

# the picker shows the ones without a claim too; what does not work there says so in one sentence
p=$(im_tmux w-eins "$S/my.proj" fremd); warte 'lebt_noch w-eins'
gespraech w-eins "$S/my.proj" "Hallo wild"
zeile_von() { a _auswahl --claude 150 | sed 's/\x1b\[[0-9;]*m//g' | grep "^$1"$'\t'; }
[[ $(zeile_von w-eins) == *"my.proj"*"von Hand gestartet"* && $(zeile_von d-leer) == *"in einem anderen Fenster"* ]] || die "wild rows: $(a _auswahl 150)"
nein 2 "einreihen" a _griff s w-eins; nein 2 "einreihen" a _griff a w-eins; nein 2 "außerhalb von tmux" a _griff x d-leer
printf '#!/bin/sh\ncat >"$LOG.less"\n' >"$t/bin/less"; chmod +x "$t/bin/less"
a _griff l w-eins; gq "Hallo wild" <"$LOG.less" || die "read a wild one: $(cat "$LOG.less")"
a _griff l alpha/farben-schoener; gq "Bitte mach die Farben" <"$LOG.less" || die "read: $(cat "$LOG.less")"
nein 2 "nichts nach außen" a _griff l kunde
nein 2 "nur HEAD" env CLAUDECODE=1 bash "$tool" _griff l w-eins
# the rules of `arbeit lies` count for one without a claim as well: what its helpers read, the log of what HEAD does
env CLAUDECODE=1 ARBEIT_NAME=HEAD bash "$tool" _lies w-eins </dev/null >/dev/null; gq -P '\tHEAD\tlies w-eins$' <"$t/state/protokoll" || die "not in the log: $(cat "$t/state/protokoll")"
v=$(echo "$ARBEIT_PROJECTS"/*/w-eins.jsonl); mkdir -p "${v%.jsonl}/subagents"; echo '{"x":"/src/sec/live/kunde"}' >"${v%.jsonl}/subagents/h.jsonl"
nein 2 "nach außen" a _griff l w-eins; rm "${v%.jsonl}/subagents/h.jsonl"
# the rows show vino the results, another Claude not
setz kunde zustand fertig ergebnis Vertraulich
[[ $(zeile_von kunde) == *Vertraulich* ]] || die "result: $(zeile_von kunde)"
env CLAUDECODE=1 bash "$tool" _auswahl --claude 150 </dev/null | gq Vertraulich && die "a Claude reads the result of another one"
gq -P '^\d+\t\tw-eins\t\t\ttaste:l$' <"$t/state/verlauf.tsv" || die "keys are not counted: $(cat "$t/state/verlauf.tsv")"
# nothing written: nothing typed, no note
a _griff s alpha/farben-schoener <<<"" >/dev/null; [[ ! -e $t/state/sitzungen/alpha__farben-schoener.post ]] || die "an empty line was sent"
a _griff x w-eins <<<j >/dev/null; warte '! tmux has-session -t =fremd'
# another Claude in the window of a closed one: the claim is about the new one, and only that
p=$(im_tmux r-eins "$S/alpha" wieder); warte 'lebt_noch r-eins'; a einreihen r-eins </dev/null >/dev/null; passt "$p" wieder
f=$(akte r-eins); setz wieder zustand zu auftrag "Alte Aufgabe" ergebnis Altes
tmux respawn-pane -k -t "$p" -c "$S/my.proj" -e NEUE_SID=r-zwei claude; rm -f "$f"; warte 'lebt_noch r-zwei'
a einreihen r-zwei </dev/null >/dev/null || die "the window of a closed one"
passt "$p" wieder
[[ $(claim wieder projekt) == my.proj && $(claim wieder ordner) == "$S/my.proj" && -z $(claim wieder auftrag) && -z $(claim wieder ergebnis) && $(claim wieder sid) == r-zwei ]] ||
  die "old things in the claim: $(cat "$t/state/sitzungen/wieder.json")"
f=$(akte r-zwei); tmux kill-session -t =wieder; warte '! lebt_noch r-zwei'; rm -f "$f"
# the context of the conversation, from Claude's own status line
echo '{"kontext":63}' >"$ARBEIT_STATUS/s-eins.json"; [[ $(zeile_von alpha/farben-schoener) == *" 63 % ━"* ]] || die "context: $(zeile_von alpha/farben-schoener)"

# the second witness: `claude agents --json` knows another Claude, or not all of ours. No answer is no news
wissen() { live_ids=$(for f in "$ARBEIT_SESSIONS"/*.json; do ! kill -0 "$(jq .pid "$f")" 2>/dev/null || cat "$f"; done | jq -s '[.[] | {sessionId, kind, pid, cwd, status}]'); }
export AGENTEN=$t/agenten; wissen
echo "$live_ids" >"$AGENTEN"; a liste | gq Warnung && die "warning without a reason: $(a liste)"
jq '. + [{sessionId: "unbekannt", kind: "interactive"}]' <<<"$live_ids" >"$AGENTEN"; a liste | gq "Warnung: claude agents" || die "no warning: $(a liste)"
AGENTEN_RC=1 a liste >/dev/null; echo kaputt >"$AGENTEN"; a liste | gq Warnung && die "a broken answer is news"
# Claude changed its session files: the list goes on with what `claude agents` says
wissen; echo "$live_ids" >"$AGENTEN"
mkdir "$t/alt-akten"; cp "$ARBEIT_SESSIONS"/*.json "$t/alt-akten"
for f in "$ARBEIT_SESSIONS"/*.json; do jq 'del(.procStart)' "$f" >"$t/x" && mv "$t/x" "$f"; done
a zeilen --json | jq -e 'any(.[]; .sid == "d-leer" and .wild)' >/dev/null || die "without procStart: $(a zeilen --json)"
cp "$t/alt-akten"/*.json "$ARBEIT_SESSIONS"
# an old file of a dead one is no reason to ask it
echo '[{"sessionId":"geist","kind":"interactive","pid":1,"cwd":"/x","status":"idle"}]' >"$AGENTEN"; echo '{"pid":999999999}' >"$ARBEIT_SESSIONS/999999999.json"
a zeilen --json | jq -e 'any(.[]; .sid == "geist")' >/dev/null && die "asked because of a dead one"
rm "$ARBEIT_SESSIONS/999999999.json"; unset AGENTEN
# the first file is gone between the glob and the reading
ln -s /gibt-es-nicht "$ARBEIT_SESSIONS/0.json"
a zeilen --json | jq -e 'any(.[]; .sid == "d-leer")' >/dev/null || die "one file gone, all gone"
rm "$ARBEIT_SESSIONS/0.json"

# the real fzf, wide and on a phone: letters act, "/" searches, Esc goes back and then out, the list is read again below the cursor
ln -sf "$echtes_fzf" "$t/bin/fzf"
mkdir "$t/lauf"
schirm() { XDG_RUNTIME_DIR=$t/lauf "$real" -L schirm -f /dev/null "$@"; }
bild() { schirm capture-pane -p -t "$1"; }
# taste SESSION KEY CONDITION: once more after 3 s without an effect, fzf drops a key while a command of it still runs
taste() {
  local i j
  for i in 1 2 3 4 5; do
    schirm send-keys -t "$1" "$2" 2>/dev/null || true
    for ((j = 0; j < 60; j++)); do eval "$3" 2>/dev/null && return 0; sleep 0.05; done
  done
  die "key $2 without effect: $3 (lines ${BASH_LINENO[*]})"
}
# suche SESSION TEXT: waits for the picture, not for the clock (a busy machine is slow); no TEXT here fits Mein-Name
suche() { schirm send-keys -t "$1" /; warte "bild $1 | gq 'Suche>'"; schirm send-keys -t "$1" "$2"; warte "bild $1 | gq 'Suche> $2'"; warte "! bild $1 | gq Mein-Name"; }
for b in 150 45; do
  schirm new-session -d -s "b$b" -x "$b" -y 34 "env -u TMUX -u TMUX_PANE SHELL=$BASH $BASH $tool wahl --claude"
  warte "bild b$b | gq 'Esc zu'"; warte "bild b$b | gq farben"
  schirm send-keys -t "b$b" Down; sleep 0.2
  suche "b$b" uralte; bild "b$b" | gq -e Mein-Name -e '[▌ ]weg ' && die "search does not filter at $b: $(bild "b$b")"
  schirm send-keys -t "b$b" Escape; warte "bild b$b | gq Mein-Name"; sleep 0.3 # Esc and a letter at once are Alt and that letter
  rm -f "$LOG.less"; schirm send-keys -t "b$b" l; warte 'gq "Uralte Sache" <"$LOG.less"' || die "l after the search at $b"
  # a second search starts empty; then back to the first one
  for x in farben:Farben uralte:Uralte; do
    suche "b$b" "${x%:*}"
    schirm send-keys -t "b$b" Escape; warte "bild b$b | gq Mein-Name"; sleep 0.3
    rm -f "$LOG.less"; schirm send-keys -t "b$b" l; warte "gq '${x#*:}' <\"$LOG.less\"" || die "search for $x at $b"
  done
  # another order while searching: the cursor stays on its hit
  suche "b$b" plain; warte "bild b$b | gq '▌plain/titel'" || die "first hit at $b: $(bild "b$b")"
  setz alpha/farben-schoener zustand fertig; sleep 2.6
  bild "b$b" | gq '▌plain/titel' || die "the cursor left its hit at $b: $(bild "b$b")"
  setz alpha/farben-schoener zustand wartet; schirm send-keys -t "b$b" Escape; warte "bild b$b | gq Mein-Name"; sleep 0.3
  suche "b$b" uralte; schirm send-keys -t "b$b" Escape; warte "bild b$b | gq Mein-Name"; sleep 0.3
  # another order: the row above goes down, and up again
  for x in fertig wartet; do setz alpha/farben-schoener zustand "$x"; warte "bild b$b | gq 'farben-sc.* $x'"; done
  im_tmux "neu-$b" "$S/alpha" "neu$b" >/dev/null; warte "bild b$b | gq 'neu$b'"
  rm -f "$LOG.less"; schirm send-keys -t "b$b" l; warte 'gq "Uralte Sache" <"$LOG.less"' || die "the cursor left its row at $b"
  (($(bild "b$b" | LC_ALL=C.UTF-8 wc -L) <= b)) || die "too wide at $b"
  # no key gets lost while the list is read again (fzf takes none while it looks for the row of the cursor)
  [[ $b != 45 ]] || for ((i = 0; i < 30; i++)); do schirm send-keys -t "b$b" Down; sleep 0.08; schirm send-keys -t "b$b" Up; sleep 0.08; done
  rm -f "$LOG.less"; sleep 0.3; schirm send-keys -t "b$b" l; warte 'gq "Uralte Sache" <"$LOG.less"' || die "a key got lost at $b"
  sleep 0.5; taste "b$b" Escape "! schirm has-session -t =b$b" # a key pressed while a command runs is lost
done
# the menu of a row: with m or the right mouse button, in whole words, one click is enough
klick() { # klick SESSION TEXT [BUTTON]: 0 = left, 2 = right, on the first place with this text
  local z x y
  warte "bild $1 | gq -F -- '$2'"; z=$(bild "$1" | grep -nF -- "$2" | head -n1); y=${z%%:*} z=${z#*:}; x=${z%%"$2"*}
  schirm send-keys -t "$1" -l $'\033[<'"${3:-0};$((${#x} + 2));${y}M"$'\033[<'"${3:-0};$((${#x} + 2));${y}m"
}
for b in 150 45; do
  setz alpha/farben-schoener zustand wartet; m=m$b
  schirm new-session -d -s "$m" -x "$b" -y 34 "env -u TMUX -u TMUX_PANE SHELL=$BASH $BASH $tool wahl --claude"
  warte "bild $m | gq 'Esc zu'"; warte "bild $m | gq titel"
  schirm send-keys -t "$m" Down; sleep 0.3; taste "$m" m "bild $m | gq 'Zurück zur Liste'"
  for x in Öffnen "Nachricht schreiben" "Änderungen ansehen" "Gespräch zurückholen" Suchen Hilfe "Zurück zur Liste"; do
    bild "$m" | gq -F "$x" || die "menu at $b without $x: $(bild "$m")"
  done
  (($(bild "$m" | LC_ALL=C.UTF-8 wc -L) <= b)) || die "menu too wide at $b"
  schirm send-keys -t "$m" Escape; warte "bild $m | gq 'Esc zu'"; sleep 0.3
  # right button on another row: its menu, not the one of the cursor; one click reads
  klick "$m" plain/titel 2; warte "bild $m | gq 'Zurück zur Liste'"; bild "$m" | head -n 3 | gq plain/titel || die "menu of the wrong row at $b: $(bild "$m")"
  klick "$m" "Enter los"; klick "$m" "plain/titel · "; sleep 0.4; bild "$m" | gq 'Zurück zur Liste' || die "a click beside the rows at $b"
  rm -f "$LOG.less"; klick "$m" "Gespräch lesen"; warte '[[ -s $LOG.less ]]'; gq plain/titel <"$LOG.less" || die "read from the menu: $(cat "$LOG.less")"
  warte "bild $m | gq 'Esc zu'"; sleep 0.3
  # the words below the list: each does what it says
  klick "$m" schreiben; warte "bild $m | gq 'An plain/titel'"; schirm send-keys -t "$m" Enter; warte "bild $m | gq 'Esc zu'"; sleep 0.3
  klick "$m" "Menü $( ((b < 70)) && echo · || echo in)"; warte "bild $m | gq 'Zurück zur Liste'"; rm -f "$LOG.less"; schirm send-keys -t "$m" h; warte 'gq "Was die Zeichen bedeuten" <"$LOG.less"'
  warte "bild $m | gq 'Esc zu'"; sleep 0.3
  # what the list itself does, from the menu
  taste "$m" m "bild $m | gq 'Zurück zur Liste'"; klick "$m" Suchen; warte "bild $m | gq 'Suche>'"; schirm send-keys -t "$m" Escape; warte "bild $m | gq 'Esc zu'"; sleep 0.5
  taste "$m" Escape "! schirm has-session -t =$m"
done
# the menu has the state of the list: a dead Claude is closed there as well
setz Mein-Name zustand arbeitet sid tot start 1
schirm new-session -d -s zu -x 150 -y 34 "env -u TMUX -u TMUX_PANE SHELL=$BASH $BASH $tool wahl"
warte "bild zu | gq 'Mein-Name .* zu '"; klick zu Mein-Name 2; warte "bild zu | gq 'Umbenennen'"
bild zu | gq -e Anhalten -e 'Nachricht schreiben' && die "the menu of a dead one: $(bild zu)"
schirm kill-session -t =zu
# a new name: tmux and the claim, and it counts as given by hand
a _griff r plain/titel <<<"Mein neuer Titel" >/dev/null; [[ $(wo "$(claim Mein-neuer-Titel pane)") == Mein-neuer-Titel && $(claim Mein-neuer-Titel hand) == true ]] || die "a name by hand"
a _griff r Mein-neuer-Titel <<<"" >/dev/null; [[ -f $t/state/sitzungen/Mein-neuer-Titel.json ]] || die "an empty name is no name"
# its first task still gets into the list, and another tmux server keeps its sessions
setz Mein-neuer-Titel server /anderswo; nein 2 "anderen tmux" a _griff r Mein-neuer-Titel; setz Mein-neuer-Titel server "$(tmux display -p '#{socket_path}')"
p=$(im_tmux u-eins "$S/my.proj" 77); warte 'lebt_noch u-eins'; a einreihen u-eins </dev/null >/dev/null; u=$(jq -r 'select(.sid == "u-eins") | .name' "$t"/state/sitzungen/*.json)
a _griff r "$u" <<<"Eigener Name" >/dev/null; [[ $(claim Eigener-Name benennen) == true && $(claim Eigener-Name hand) == true ]] || die "the first task would get lost: $(cat "$t/state/sitzungen/Eigener-Name.json")"
tmux kill-session -t =Eigener-Name
nein 2 "nur vino" env CLAUDECODE=1 bash "$tool" _griff r Mein-neuer-Titel
# what changed in the folder
git -C "$S/alpha" -c user.email=t@t -c user.name=t commit -q --allow-empty -m y; echo Zeile-neu >"$S/alpha/neu.txt"
a _griff d alpha/farben-schoener </dev/null >/dev/null; gq neu.txt <"$LOG.less" || die "changes: $(cat "$LOG.less")"
p=$(im_tmux v-eins "$S/alpha" 78); warte 'lebt_noch v-eins'; rm -f "$LOG.less"
out=$(a _griff d v-eins </dev/null 2>&1) || die "changes of one without a claim: $out"
gq neu.txt <"$LOG.less" || die "changes of one without a claim: $(cat "$LOG.less")"; tmux kill-session -t =78
git -C "$S/alpha" add neu.txt; a _griff d alpha/farben-schoener </dev/null >/dev/null; sed 's/\x1b\[[0-9;]*m//g' "$LOG.less" | gq -F '+Zeile-neu' || die "changes: $(cat "$LOG.less")"
nein 2 "nur vino" env CLAUDECODE=1 bash "$tool" _griff d alpha/farben-schoener
git -C "$S/alpha" rm -q -f neu.txt
nein 2 "nichts geändert" a _griff d beta-repo/suche-bauen
# ── Alt+S: every tmux session, also one without Claude ──
tmux new-session -d -s werkzeug -n sleep -x 100 -y 30 -c "$S/plain" "sleep 900"; tid=$(tmux display -p -t =werkzeug: '#{session_id}')
s_zeile() { a _auswahl "${2:-150}" | sed 's/\x1b\[[0-9;]*m//g' | awk -F'\t' -v n="$1" '$2 ~ "^ *" n " "'; }
[[ $(s_zeile werkzeug) == "$tid"$'\t'*"▪ Terminal  läuft              1 F sleep      ~/src/plain"*$'\t'Terminal$'\t' ]] || die "a terminal: $(a _auswahl 150)"
[[ $(s_zeile werkzeug 45) == *"werkzeug         ▪ Terminal läuft"* ]] || die "a terminal, narrow: $(s_zeile werkzeug 45)"
a _auswahl 150 | sed -n 2p | gq '1 Terminal ohne Claude' || die "counts: $(a _auswahl 150 | sed -n 2p)"
a _auswahl 150 | cut -f1 | gq d-leer && die "one outside tmux stands in Alt+S"
ARBEIT_STILL=-1 a _auswahl 150 | gq 'nichts getippt' && die "a program is no prompt: $(a _auswahl 150)"
for x in 45 70 109 110 133 150; do
  (($(FZF_COLUMNS=$x a _auswahl | sed 's/\x1b\[[0-9;]*m//g' | cut -f2 | LC_ALL=C.UTF-8 wc -L) < x)) || die "Alt+S wider than $x: $(FZF_COLUMNS=$x a _auswahl)"
done
# started by hand in tmux: with the state of its Claude, under the name of tmux, once
p=$(im_tmux h-eins "$S/alpha" handwerk); warte 'lebt_noch h-eins'
[[ $(s_zeile handwerk) == h-eins$'\t'*"▲ wartet"* && $(s_zeile handwerk | wc -l) == 1 ]] || die "started by hand: $(a _auswahl 150)"
a _griff r h-eins <<<"handwerk zwei" >/dev/null; tmux has-session -t =handwerk-zwei || die "rename one without a claim"
f=$(akte h-eins); tmux kill-session -t =handwerk-zwei; warte '! lebt_noch h-eins'; rm -f "$f"
# the preview
out=$(FZF_PREVIEW_COLUMNS=130 a _vorschau "$tid" Terminal | sed 's/\x1b\[[0-9;]*m//g')
[[ $out == " werkzeug · Terminal · 1 Fenster: 0:sleep*"$'\n'" ~/src/plain"*$'\n'" ── Schirm ──"* ]] || die "preview: $out"
out=$(FZF_PREVIEW_COLUMNS=43 a _vorschau "$tid" Terminal | sed 's/\x1b\[[0-9;]*m//g'); [[ $out == " ~/src/plain"$'\n'" 1 Fenster: 0:sleep*" ]] || die "narrow preview: $out"
# r and x work on it; x asks once
a _griff r "$tid" <<<"Mein Werkzeug" >/dev/null; tmux has-session -t =Mein-Werkzeug || die "rename a terminal"
a _griff x "$tid" <<<n >/dev/null; tmux has-session -t =Mein-Werkzeug || die "No closed it"
a _griff x "$tid" <<<j >/dev/null; tmux has-session -t =Mein-Werkzeug 2>/dev/null && die "x does not close a terminal"
# t: only the name, then it is there, in the folder of the window below
p=$(tmux new-session -d -P -F '#{session_id}' -s unten -c "$S/beta-repo" "sleep 900")
schirm new-session -d -s t -x 100 -y 34 "env -u TMUX_PANE TMUX=$(tmux display -p '#{socket_path}'),1,${p#?} SHELL=$BASH $BASH $tool wahl 2>&1; sleep 60"
warte "bild t | gq 'Esc zu'"; schirm send-keys -t t t; warte "bild t | gq 'Name für das Terminal'"; schirm send-keys -t t "Neue Ecke" Enter; warte 'tmux has-session -t =Neue-Ecke'
[[ $(tmux display -p -t =Neue-Ecke: '#{pane_current_path}') == "$S/beta-repo" ]] || die "t: another folder"
ls "$t/state/sitzungen" | gq '^Neue-Ecke' && die "a terminal has a claim"
tmux kill-session -t =Neue-Ecke; tmux kill-session -t =unten; schirm kill-session -t =t
# the row menu and the words of Alt+S; what has moved says where, and the same key again goes there
for b in 150 45; do
  m=s$b; schirm new-session -d -s "$m" -x "$b" -y 34 "env -u TMUX -u TMUX_PANE SHELL=$BASH $BASH $tool wahl"
  warte "bild $m | gq 'Esc zu'"; klick "$m" Mein-Name 2; warte "bild $m | gq 'Zurück zur Liste'"
  for x in Öffnen Umbenennen "An HEAD geben" Schließen "Neue Sitzung starten" "Neues Terminal" Suchen Hilfe; do bild "$m" | gq -F "$x" || die "menu at $b without $x: $(bild "$m")"; done
  bild "$m" | gq -e 'Gespräch' -e schreiben && die "the menu of Alt+S has things of Alt+A"
  schirm send-keys -t "$m" Escape; warte "bild $m | gq 'Esc zu'"; sleep 0.3
  klick "$m" schließen; warte "bild $m | gq -E '^Sitzung |Trotzdem'"; schirm send-keys -t "$m" n; warte "bild $m | gq 'Esc zu'"; sleep 0.3
  klick "$m" umbenennen; warte "bild $m | gq 'Neuer Name'"; schirm send-keys -t "$m" Enter; warte "bild $m | gq 'Esc zu'"; sleep 0.3
  klick "$m" Terminal; warte "bild $m | gq 'Name für das Terminal'"; schirm send-keys -t "$m" Enter; warte "bild $m | gq 'Esc zu'"; sleep 0.5
  taste "$m" l "bild $m | gq 'Das ist jetzt in Alt+A'"; sleep 0.3; schirm send-keys -t "$m" s; warte "bild $m | gq 'nochmal s'"; bild "$m" | gq 'Sitzungen ·' || die "another key went there"
  sleep 0.3; schirm send-keys -t "$m" s; warte "bild $m | gq 'Claude ·'" || die "the same key again: $(bild "$m")"
  sleep 0.3; taste "$m" Escape "! schirm has-session -t =$m"
done
# u and its words below the list: below HEAD and out again, the cursor goes along
a head >/dev/null
for b in 100 45; do
  schirm new-session -d -s u -x "$b" -y 34 "env -u TMUX -u TMUX_PANE SHELL=$BASH $BASH $tool wahl"
  warte "bild u | gq 'Esc zu'"; klick u Mein-Name; warte "bild u | gq '▌Mein-Name'"; klick u "$( ((b < 85)) && echo an HEAD || echo HEAD geben)"
  warte '[[ $(claim Mein-Name von) == HEAD ]]'; warte "bild u | gq '▌  Mein-Name'"; warte "bild u | gq 'u aus HEAD'"; sleep 0.3
  taste u u '[[ $(claim Mein-Name von) == vino ]]'; warte "bild u | gq '▌Mein-Name'"; warte "bild u | gq 'u an HEAD'"; schirm kill-session -t =u
done
a zu HEAD <<<j >/dev/null
# Alt and a letter: the other menu, and those of tafel; the cursor starts on the session of the window, else on the first that asks
mkdir -p "$HOME/.local/bin"; printf '#!%s\necho "tafel: $*"; sleep 60\n' "$BASH" >"$HOME/.local/bin/tafel"; chmod +x "$HOME/.local/bin/tafel"
for x in g:git e:einsatz r:rechner; do for y in "" --claude; do
  schirm new-session -d -s w -x 100 -y 34 "env -u TMUX -u TMUX_PANE SHELL=$BASH $BASH $tool wahl $y"; warte "bild w | gq 'Esc zu'"
  taste w "M-${x%:*}" "bild w | gq 'tafel: ${x#*:}'"; schirm kill-session -t =w
done; done
x=$(tmux display -p '#{socket_path}'),1,$(tmux display -p -t =Mein-Name: '#{session_id}' | tr -d '$')
schirm new-session -d -s w -x 100 -y 34 "env -u TMUX_PANE TMUX=$x SHELL=$BASH $BASH $tool wahl"
warte "bild w | gq '▌Mein-Name .*du bist hier'"; taste w M-a "bild w | gq 'Claude ·'"; warte "bild w | gq '▌Mein-Name'"
taste w M-s "bild w | gq 'Sitzungen ·'"; warte "bild w | gq '▌Mein-Name'"; schirm kill-session -t =w
setz plain/uralte-sache sid "" zustand fragt
schirm new-session -d -s w -x 100 -y 34 "env -u TMUX -u TMUX_PANE SHELL=$BASH $BASH $tool wahl --claude"
warte "bild w | gq '▌plain/uralte-sache .*[?] fragt'"; schirm kill-session -t =w
setz plain/uralte-sache zustand wartet; chmod -x "$HOME/.local/bin/tafel"
# claims that cannot be read: every session is still there, as a terminal, and can be closed
echo kaputt >"$t/state/sitzungen/Mein-Name.json.weg"; cp "$t/state/sitzungen/Mein-Name.json" "$t/mein-name"; echo kaputt >"$t/state/sitzungen/Mein-Name.json"
out=$(a _auswahl 150 | tr '\033' '~'); gq -F '~[33mClaude-Daten fehlen~[0m' <<<"$out" && gq 'Mein-Name.*▲ wartet' <<<"$out" || die "a broken claim: $out"
a _auswahl --claude 150 | tr '\033' '~' | gq -F '~[31mClaude-Daten fehlen: 1 von ' || die "Alt+A, a broken claim: $(a _auswahl --claude 150)"
mv "$t/mein-name" "$t/state/sitzungen/Mein-Name.json"; rm "$t/state/sitzungen/Mein-Name.json.weg"
mkdir "$t/ohne-jq"; printf '#!/bin/sh\nexit 1\n' >"$t/ohne-jq/jq"; chmod +x "$t/ohne-jq/jq"
out=$(PATH="$t/ohne-jq:$PATH" a _auswahl 150); [[ $(tail -n +3 <<<"$out" | grep -c '▪ Terminal') == "$(tmux list-sessions | wc -l)" ]] && gq 'Claude-Daten fehlen' <<<"$out" || die "without jq: $out"

# ── closing by itself: fertig and zu after 15 min, everything else never ──
vor() { echo "$(($(date +%s) - $1 * 60))"; }
p=$(im_tmux q-eins "$S/alpha" 90); warte 'lebt_noch q-eins'; a einreihen q-eins "von selbst" </dev/null >/dev/null; q=von-selbst
grund() { a _auto_zu --probe | awk -F'\t' -v n="$q" '$1 == n {print $2}'; }
hinweis() { s_zeile "$q" | cut -f2; }
bleibts() { # REASON: it says why, and it does stay
  [[ $(grund) == "$1" ]] || die "'$1' expected (line ${BASH_LINENO[0]}): $(a _auto_zu --probe)"
  a _auto_zu; tmux has-session -t "=$q" || die "closed in spite of: $1 (line ${BASH_LINENO[0]})"
}
setz $q zustand fertig zustand_seit "$(vor 14)"
bleibts "noch nicht so weit"; [[ $(hinweis) == *"schließt in 1 min" ]] || die "the list: $(hinweis)"
setz $q zustand_seit "$(vor 9)"; [[ $(hinweis) == *"schließt in 6 min" ]] || die "the list: $(hinweis)"
a zeilen --json | jq -e --arg q "$q" 'any(.[]; .name == $q and .schliesst == "schließt in 6 min") and any(.[]; .name != $q and .schliesst == "")' >/dev/null || die "for the bar: $(a zeilen --json)"
setz $q zustand_seit "$(vor 16)"; [[ $(grund) == schließt && $(hinweis) == *"schließt gleich" ]] || die "due: $(grund) $(hinweis)"
for x in wartet fragt arbeitet; do setz $q zustand $x zustand_seit "$(vor 120)"; bleibts "nicht fertig"; done
setz $q zustand fertig zustand_seit "$(vor 16)"
sagt q-eins busy; bleibts arbeitet; sagt q-eins shell; bleibts Befehl; sagt q-eins waiting; bleibts "nicht fertig"; sagt q-eins idle
a _halten $q | gq 'bleibt offen'; bleibts "von dir"; [[ $(hinweis) == *"bleibt offen: von dir" ]] || die "the list: $(hinweis)"; a _halten $q | gq 'wieder von selbst'
setz $q art head; bleibts HEAD; setz $q art projekt
touch "$t/state/sitzungen/$q.post"; bleibts Post
touch -d "@$(vor 20)" "$t/state/sitzungen/$q.post"; bleibts Post # it came before the session said fertig
setz $q gesehen "$(vor 18)"; [[ $(grund) == schließt ]] || die "mail that was shown: $(grund)"
rm "$t/state/sitzungen/$q.post"
jq '.dialog = {sid: "q-eins", tool: "AskUserQuestion"}' "$t/state/sitzungen/$q.json" >"$t/x" && mv "$t/x" "$t/state/sitzungen/$q.json"; bleibts Frage
jq 'del(.dialog)' "$t/state/sitzungen/$q.json" >"$t/x" && mv "$t/x" "$t/state/sitzungen/$q.json"
x=$(tmux split-window -d -P -F '#{pane_id}' -t "$p" "$BASH --norc"); warte '[[ $(grund) == schließt ]]' # a shell alone keeps nothing
tmux send-keys -t "$x" "sleep 800" Enter; warte '[[ $(grund) == Programm ]]'; bleibts Programm; tmux kill-pane -t "$x"
x=$(tmux split-window -d -P -F '#{pane_id}' -t "$p" "sleep 800"); bleibts Programm; tmux kill-pane -t "$x"
schirm new-session -d -s da -x 100 -y 30 "env -u TMUX -u TMUX_PANE $BASH -c 'tmux attach -t =$q'"; warte '[[ -n $(tmux list-clients -t =$q -F x) ]]'
bleibts Schirm; schirm kill-session -t =da; warte '[[ -z $(tmux list-clients -t =$q -F x) ]]'
mkdir -p "$HOME/.config/arbeit"; echo aus >"$HOME/.config/arbeit/auto-zu"; a _auto_zu; [[ -z $(a _auto_zu --probe) && $(hinweis) != *schließt* ]] && tmux has-session -t =$q || die "aus: $(hinweis)"
echo 30 >"$HOME/.config/arbeit/auto-zu"; bleibts "noch nicht so weit"; echo unsinn >"$HOME/.config/arbeit/auto-zu"; [[ $(grund) == schließt ]] || die "nonsense is not 15 min: $(grund)"
rm "$HOME/.config/arbeit/auto-zu"
nein 2 "nur der Zeitgeber" env CLAUDECODE=1 bash "$tool" _auto_zu
tmux new-session -d -s langeruhe -c "$S/plain" "$BASH --norc"
mkdir -p "$t/state/sitzungen/alt"; echo '{"name":"frueher"}' >"$t/state/sitzungen/alt/$q.json"
x=$(tmux list-sessions | wc -l); f=$(akte q-eins); a _auto_zu
tmux has-session -t =$q 2>/dev/null && die "fertig for 16 min and still there: $(grund)"
(($(tmux list-sessions | wc -l) == x - 1)) && tmux has-session -t =langeruhe || die "it closed another one too: $(tmux list-sessions)"
[[ $(jq -r .sid "$t/state/sitzungen/alt/$q.json") == q-eins && ! -e $t/state/sitzungen/$q.json ]] && cat "$t/state/sitzungen/alt/$q".*.json | gq frueher || die "alt/: $(ls "$t/state/sitzungen/alt")"
gq -P "^\d+\t$q\tq-eins\tfertig\tweg\tzu-auto$" <"$t/state/verlauf.tsv" && gq -P "\tvon selbst\tauto-zu $q$" <"$t/state/protokoll" || die "not in the logs"
rm -f "$f"; tmux kill-session -t =langeruhe
# zu: only a shell is left
p=$(im_tmux q-zwei "$S/alpha" 91); warte 'lebt_noch q-zwei'; a einreihen q-zwei "ist zu" </dev/null >/dev/null; q=ist-zu
f=$(akte q-zwei); tmux respawn-pane -k -t "$p" "$BASH --norc"; rm -f "$f"; setz $q zustand zu zustand_seit "$(vor 14)"
bleibts "noch nicht so weit"; setz $q zustand_seit "$(vor 16)"
echo '{' >"$t/state/sitzungen/000.json"; x=$(grund); [[ $x == schließt ]] || die "a broken claim keeps the others open: $x"; mv "$t/state/sitzungen/000.json" "$t/kaputt-000"
a _auto_zu; tmux has-session -t =$q 2>/dev/null && die "zu for 16 min and still there: $(grund)"
p=$(im_tmux q-drei "$S/alpha" 92); warte 'lebt_noch q-drei'; a einreihen q-drei "geht eben" </dev/null >/dev/null; q=geht-eben
setz $q zustand fertig zustand_seit "$(vor 16)"; [[ $(grund) == schließt ]] || die "q-drei: $(grund)"
tmux new-session -d -s unbeteiligt -c "$S/plain" "$BASH --norc"; x=$(tmux list-sessions | wc -l); mkdir -p "$t/weg"
cat >"$t/weg/tmux" <<X
#!$BASH
if [[ "\$*" == "display -p -t $p #{session_id}" ]]; then
  echo x >>"$t/weg/zahl"
  ((\$(wc -l <"$t/weg/zahl") < 2)) || "$(command -v tmux)" kill-pane -t "$p"
fi
exec "$(command -v tmux)" "\$@"
X
chmod +x "$t/weg/tmux"; PATH="$t/weg:$PATH" a _auto_zu
[[ $(wc -l <"$t/weg/zahl") -ge 2 ]] || die "the pane did not end between check and kill"
tmux has-session -t =unbeteiligt && (($(tmux list-sessions | wc -l) == x - 1)) || die "a pane that ended took another session along: $(tmux list-sessions)"
tmux kill-session -t =unbeteiligt

# ── stream: nothing of a session in ~/pentest or ~/src/sec, by its name or behind a symlink ──
export XDG_RUNTIME_DIR=$t/rt; mkdir -p "$t/rt" "$HOME/pentest/zielfirma" "$HOME/pentestfoo" "$t/woanders/geheimdir" "$S/sec/lab"
ln -s "$t/woanders" "$HOME/pentest/verweis"; ln -s "$HOME/pentest/zielfirma" "$HOME/harmlos"
tmux new-session -d -s zielterm -c "$HOME/pentest/zielfirma" "sleep 900"; tmux new-session -d -s offen -c "$HOME/pentestfoo" "sleep 900"
tmux new-session -d -s secterm -c "$S/sec/lab" "sleep 900"
tmux new-session -d -s zweitfenster -c "$S/plain" "sleep 900"; tmux split-window -d -t =zweitfenster: -c "$HOME/pentest/zielfirma" "sleep 900"
p=$(im_tmux z-eins "$HOME/pentest/zielfirma" zielclaude); warte 'lebt_noch z-eins'; gespraech z-eins "$HOME/pentest/zielfirma" "Geheimauftrag"
a einreihen z-eins "zielname" </dev/null >/dev/null
jq '.auftrag = "Geheimauftrag" | .zustand = "fragt" | .dialog = {sid: .sid, tool: "AskUserQuestion", seit: 1, fragen: [{question: "Geheimfrage?", options: []}]}' "$t/state/sitzungen/zielname.json" >"$t/x" && mv "$t/x" "$t/state/sitzungen/zielname.json"
sagt z-eins waiting; p=$(im_tmux z-wild "$HOME/pentest/zielfirma" zielwild); warte 'lebt_noch z-wild'
setz Mein-Name von zielname
GEHEIM='ziel|Geheim|pentest/|secterm|zweitfenster|sec/lab'
sichtbar() { sed 's/\x1b\[[0-9;]*m//g' | cut -f2-; } # all but the hidden key field
zid() { tmux display -p -t "=$1:" '#{session_id}'; }
a _auswahl 150 | sichtbar | gq zielname && a _auswahl --claude 150 | sichtbar | gq Geheimfrage || die "hidden without a stream"
for art in manual auto; do
  : >"$t/rt/bar-stream-$art"
  for b in 45 100 150; do for x in "" --claude; do
    out=$(a _auswahl $x "$b" | sichtbar); gq -E "$GEHEIM" <<<"$out" && die "stream ($art, $b $x): $out"
    [[ -n $x || $(grep -c ••• <<<"$out") == 6 ]] || die "stream ($art, $b): not six hidden rows: $out"
    [[ -n $x ]] || gq offen <<<"$out" || die "~/pentestfoo is not ~/pentest: $out"
  done; done
  rm "$t/rt/bar-stream-$art"
done
# the stream starts while such a session is chosen: row and preview go with the next look at the list
schirm new-session -d -s los -x 150 -y 44 "env -u TMUX -u TMUX_PANE XDG_RUNTIME_DIR=$t/rt SHELL=$BASH $BASH $tool wahl"
warte "bild los | gq 'Esc zu'"; klick los zielterm; warte "bild los | gq 'zielterm · Terminal'"
: >"$t/rt/bar-stream-manual"; warte "! bild los | gq -E '$GEHEIM'"; bild los | gq 'Im Stream verborgen' || die "stream, switched on: $(bild los)"; schirm kill-session -t =los
mv "$t/rt/bar-stream-manual" "$t/rt/aus"; schirm new-session -d -s los -x 150 -y 44 "env -u TMUX -u TMUX_PANE XDG_RUNTIME_DIR=$t/rt SHELL=$BASH $BASH $tool wahl"
warte "bild los | gq 'Esc zu'"; schirm send-keys -t los /; warte "bild los | gq 'Suche>'"; schirm send-keys -t los -l ziel; warte "bild los | gq zielterm"
mv "$t/rt/aus" "$t/rt/bar-stream-manual"; warte "! bild los | grep -v 'Suche>' | gq -E '$GEHEIM'"; bild los | gq 'Suche> ziel' || die "stream under the search: $(bild los)"; schirm kill-session -t =los
for x in "$(zid zielterm)" zielname z-wild "$(zid zweitfenster)"; do for b in 43 130; do for v in _vorschau _vorschau_claude; do
  [[ $v$x != _vorschau_claude\$* ]] || continue
  out=$(FZF_PREVIEW_COLUMNS=$b a "$v" "$x" Terminal); gq -E "$GEHEIM" <<<"$out" && die "stream, preview of $x: $out"
  gq 'Im Stream verborgen' <<<"$out" || die "stream, preview of $x says nothing: $out"
done; done; done
out=$(FZF_PREVIEW_COLUMNS=130 a _vorschau_claude Mein-Name ""); gq zielname <<<"$out" && die "stream, started by a hidden one: $out"
rm -f "$LOG.less"; for k in l d; do nein 2 "Im Stream verborgen" a _griff "$k" zielname; done; [[ ! -e $LOG.less ]] || die "stream: the pager opened"
for x in zielname z-wild "$(zid zielterm)"; do
  schirm new-session -d -s fr -x 100 -y 10 "env -u TMUX -u TMUX_PANE XDG_RUNTIME_DIR=$t/rt $BASH $tool _griff x '$x'; sleep 60"
  warte "bild fr | gq -F 'Sitzung ••• schließen?'"; bild fr | gq -E "$GEHEIM" && die "stream, the question names it: $(bild fr)"; schirm kill-session -t =fr
done
# the row menu, the choice of a project and of an old conversation
schirm new-session -d -s str -x 150 -y 44 "env -u TMUX -u TMUX_PANE XDG_RUNTIME_DIR=$t/rt SHELL=$BASH $BASH $tool wahl"
warte "bild str | gq 'Esc zu'"; warte "bild str | gq '•••'"; klick str "•••" 2; warte "bild str | gq 'Zurück zur Liste'"; bild str | gq -E "$GEHEIM" && die "stream, menu: $(bild str)"
schirm send-keys -t str Escape; warte "bild str | gq 'Esc zu'"; sleep 0.3; schirm send-keys -t str n; warte "bild str | gq 'Projekt>'"; warte "bild str | gq beta-repo"; bild str | gq boxy && die "stream, projects: $(bild str)"
schirm kill-session -t =str
schirm new-session -d -s alt -x 150 -y 44 "env -u TMUX -u TMUX_PANE XDG_RUNTIME_DIR=$t/rt SHELL=$BASH $BASH $tool einreihen"
warte "bild alt | gq 'Welches Gespräch'"; warte "bild alt | gq '•••'"; bild alt | gq -E "$GEHEIM" && die "stream, conversations: $(bild alt)"; schirm kill-session -t =alt
# the key field still works: Enter goes there, x closes it
[[ $(a _auswahl 150 | cut -f1 | grep -cxF -e zielname -e z-wild -e "$(zid zielterm)") == 3 ]] || die "stream: the keys are gone: $(a _auswahl 150)"
x=$(zid zielterm); a _griff x "$x" <<<j >/dev/null; tmux has-session -t =zielterm 2>/dev/null && die "stream: x does not close"
# behind a symlink, both ways
rm "$t/rt/bar-stream-manual"; tmux new-session -d -s linkeins -c "$HOME/pentest/verweis/geheimdir" "sleep 900"; tmux new-session -d -s linkzwei -c "$HOME/harmlos" "sleep 900"; : >"$t/rt/bar-stream-manual"
a _auswahl 150 | sichtbar | gq -e linkeins -e linkzwei -e geheimdir && die "a symlink leaks: $(a _auswahl 150)"
rm "$t/rt/bar-stream-manual"
for x in linkeins linkzwei zielname zielwild offen secterm zweitfenster; do tmux kill-session -t "=$x"; done; a liste >/dev/null; rm "$HOME/harmlos"
setz Mein-Name von vino; unset XDG_RUNTIME_DIR
# n: project, task, and it is there
schirm new-session -d -s n -x 100 -y 34 "env -u TMUX -u TMUX_PANE ARBEIT_NAME=alpha/farben-schoener SHELL=$BASH $BASH $tool wahl 2>&1; echo RC \$?; sleep 60"
warte "bild n | gq 'Esc zu'"; schirm send-keys -t n n; warte "bild n | gq 'Projekt>'"; schirm send-keys -t n boxy; warte "bild n | gq 'Projekt> boxy'"; sleep 0.3; schirm send-keys -t n Enter
warte "bild n | gq 'Auftrag für boxy'"; schirm send-keys -t n "Neue Aufgabe" Enter; warte '[[ -f $t/state/sitzungen/boxy.json ]]'
[[ $(claim boxy auftrag) == "Neue Aufgabe" ]] || die "n: $(claim boxy auftrag)"
[[ $(claim boxy von) == vino ]] || die "the popup has the name of the session below it: $(claim boxy von)"
sleep 0.5; bild n | gq "keine Sitzung" && die "n takes its own output for a row: $(bild n)"
# what it refuses stays on the screen
ausserhalb d-proj "$S/my.proj"
schirm new-session -d -s nein -x 100 -y 34 "env -u TMUX -u TMUX_PANE SHELL=$BASH $BASH $tool wahl 2>&1"
warte "bild nein | gq 'Esc zu'"; schirm send-keys -t nein n; warte "bild nein | gq 'Projekt>'"; schirm send-keys -t nein my.proj; warte "bild nein | gq 'Projekt> my.proj'"; sleep 0.3; schirm send-keys -t nein Enter
warte "bild nein | gq 'Auftrag für my.proj'"; schirm send-keys -t nein Enter; warte "bild nein | gq 'Weiter mit einer Taste'"
bild nein | gq "außerhalb von tmux" || die "n, refused: $(bild nein)"
schirm send-keys -t nein q; warte '! schirm has-session -t =nein'
# no session at all: the keys are there, and e brings an old conversation back
mkdir "$t/keine"
schirm new-session -d -s leer -x 100 -y 34 "env -u TMUX -u TMUX_PANE ARBEIT_STATE=$t/keine ARBEIT_SESSIONS=$t/keine SHELL=$BASH $BASH $tool wahl --claude 2>&1"
warte "bild leer | gq 'Kein Claude läuft'"; sleep 0.5; bild leer | gq 'e einreihen' || die "no keys without sessions: $(bild leer)"
schirm send-keys -t leer e; warte "bild leer | gq 'Welches Gespräch'"; schirm send-keys -t leer Escape; warte "bild leer | gq 'Kein Claude läuft'"; sleep 0.5; schirm send-keys -t leer Escape
warte '! schirm has-session -t =leer'
ls "$t/lauf"/arbeit-wahl.* 2>/dev/null && die "the picker leaves files behind"

echo "part 5 passed"
exit 0
fi

if [[ $teil == 4 ]]; then
# ── vino's authority: HEAD answers, releases plans, stops and closes; everything else is refused ──
# A fake Claude with a dialog on its screen, drawn like Claude 2.1.358, with the same keys. Its result goes to $FEED/<pane>/antwort.
cat >"$t/bin/dialog" <<'FAKE'
#!/usr/bin/env bash
# dialog SID frage JSON | plan | rechte | arbeit
sid=$1 art=$2 q=${3:-[]} d=$FEED/${TMUX_PANE#%}
mkdir -p "$d"; rm -f "$d"/*
clear() { printf '\033[H\033[2J'; } # the Nix sandbox has no clear
ps=$(awk '{sub(/^.*\) /, ""); print $20}' "/proc/$$/stat")
melde() { jq -n --argjson pid $$ --arg ps "$ps" --arg cwd "$PWD" --arg sid "$sid" --arg st "$1" '{pid: $pid, procStart: $ps, sessionId: $sid, cwd: $cwd, kind: "interactive", entrypoint: "cli", status: $st, statusUpdatedAt: (now * 1000 | floor)}' >"$ARBEIT_SESSIONS/$$.tmp"; mv "$ARBEIT_SESSIONS/$$.tmp" "$ARBEIT_SESSIONS/$$.json"; }
ende() { # stopped at once, Claude puts the prompt back into its input line
  local r=""; [[ $1 != ESC ]] || r="Bau etwas"
  clear; printf '❯\302\240%s\n' "$r"; printf '%s\n' "$1" >"$d/antwort"; melde "${ENDE:-idle}"
  while IFS= read -rsn1 k; do [[ $k != $'\025' ]] || { clear; printf '❯\302\240\n'; }; done
}
n=$(jq length <<<"$q") i=0 feld="" text="" wahl=() z=1
declare -A an
male() {
  clear; echo "❯ Bau etwas"; echo "────────"
  if [[ $art == arbeit ]]; then echo "✻ Denkt"; printf '❯\302\240\n'; return; fi
  if [[ $art == rechte ]]; then printf ' Bash command\n touch x\n Do you want to proceed?\n ❯ 1. Yes\n   2. No\n esc to cancel · tab to amend\n'; return; fi
  if [[ $art == plan ]]; then
    printf ' Ready to code?\n Plan A\n Would you like to proceed?\n %s 1. Yes, and use auto mode\n   2. Yes, manually approve edits\n %s 3. %s\n ctrl+g to edit · esc to cancel\n' "$([[ $feld ]] || echo ❯)" "$([[ -z $feld ]] || echo ❯)" "${text:-Tell Claude what to change}"
    return
  fi
  if ((n == 1)); then echo "  Ask · Kopf"; else echo "  Ask  Eins ✔   Zwei   Submit"; fi
  if ((i == n)); then printf '  Eins: x\n  ❯ 1. Submit answers\n    2. Cancel\n  ↑/↓ to navigate · esc to cancel\n'; return; fi
  jq -r ".[$i].question | \"  \" + ." <<<"$q"
  local k=0 l m=""
  while IFS= read -r l; do
    k=$((k + 1)); [[ $multi != true ]] || { m="[ ] "; [[ -z ${an[$k]:-} ]] || m="[✔] "; }
    printf '  %s %s. %s%s\n       Beschreibung\n' "$([[ $k == "$z" ]] && echo ❯ || echo ' ')" "$k" "$m" "$l"
  done < <(jq -r ".[$i].options[].label" <<<"$q")
  [[ $multi == true ]] && m="[ ] " || m=""
  printf '  %s %s. %s%s\n' "$([[ $feld ]] && echo ❯ || echo ' ')" "$((k + 1))" "$m" "${text:-Type something else}"
  [[ $multi != true || $n != 1 ]] || printf '  %s Submit\n' "$([[ $z == s ]] && echo ❯ || echo ' ')"
  echo "  ↑/↓ to navigate · enter to select · esc to cancel"
}
weiter() { wahl+=("$1"); i=$((i + 1)) feld="" text="" z=1; an=(); ((n > 1)) || ende "${wahl[*]}"; }
stty -echo -icanon
[[ $art == arbeit ]] && melde busy || melde waiting
touch "$d/da"
while :; do
  multi=$(jq -r ".[$i].multi // false" <<<"$q") anz=$(jq -r ".[$i].options | length" <<<"$q")
  male; touch "$d/bild"
  IFS= read -rsn1 k; printf '%q ' "$k" >>"$d/tasten"
  if [[ $k == $'\e' ]]; then
    IFS= read -rsn2 -t 0.1 k2
    if [[ $k2 != '[C' ]]; then ende ESC; fi
    if ((n == 1)); then z=s; else weiter "$(tr ' ' '\n' <<<"${!an[*]}" | sort | paste -sd,)"; fi
  elif [[ $art == rechte || $art == arbeit ]]; then ende "TASTE $k"
  elif [[ -n $feld ]]; then
    if [[ -n $k ]]; then text+=$k; elif [[ $art == plan ]]; then ende "plan: $text"; else weiter "$text"; fi
  elif [[ $art == plan ]]; then
    [[ $k == 3 ]] && feld=1 || ende "plan $k"
  elif ((i == n)); then
    [[ $k != 1 ]] || ende "${wahl[*]}"
  elif [[ -z $k && $z == s ]]; then ende "$(tr ' ' '\n' <<<"${!an[*]}" | sort | paste -sd,)"
  elif [[ $k =~ [1-9] ]] && ((k == anz + 1)); then feld=1 z=0
  elif [[ $k =~ [1-9] ]] && ((k <= anz)); then
    if [[ $multi == true ]]; then [[ -n ${an[$k]:-} ]] && unset "an[$k]" || an[$k]=1; else weiter "$k"; fi
  fi
done
FAKE
chmod +x "$t/bin/dialog"
E='[{"question":"Welche `Farbe` soll das Menü haben?","multi":false,"options":[{"label":"Rot","description":"laut"},{"label":"Blau","description":"ruhig"}]}]'
M='[{"question":"Welche Früchte?","multi":true,"options":[{"label":"Apfel"},{"label":"Birne"},{"label":"Kirsche"}]}]'
Z=$(jq -cn --argjson a "$E" --argjson b "$M" '$a + $b')
# zeige PANE CLAIM ART [QUESTIONS]: the dialog opens in PANE, and the claim has what the hook notes
zeige() {
  local tool="" x=${4:-[]}
  neustart "$1" -e "ENDE=${ENDE:-idle}" -- dialog "sid-$2" "$3" "$x"; warte "[[ -f $FEED/${1#%}/bild ]]"
  case $3 in frage) tool=AskUserQuestion ;; plan) tool=ExitPlanMode ;; esac
  jq --arg t "$tool" --arg s "sid-$2" --argjson q "$x" '.sid = $s | .zustand = (if $t == "" then "arbeitet" else "fragt" end) | if $t == "" then del(.dialog) else .dialog = {tool: $t, sid: $s, fragen: $q, plan: "Plan A", seit: (now | floor)} end' \
    "$t/state/sitzungen/$2.json" >"$t/c" && mv "$t/c" "$t/state/sitzungen/$2.json"
}
ergebnis() { warte "[[ -s $FEED/${1#%}/antwort ]]"; cat "$FEED/${1#%}/antwort"; }
unberuehrt() { [[ ! -e $FEED/${1#%}/tasten ]] || die "keys arrived (line ${BASH_LINENO[0]}): $(<"$FEED/${1#%}/tasten")"; }
h() { im "$k" "bash \"\$ARBEIT_TOOL\" $1"; } # a command from HEAD
nein() { h "$1"; [[ $rc == 2 ]] || die "not refused (line ${BASH_LINENO[0]}): $1: $out"; }
# vino types in his own shell. Screen emptied first, own end word per call: the last command's text must not count for this one
nr=0
vino() {
  nr=$((nr + 1))
  tmux send-keys -R -t "$shell"
  tmux send-keys -t "$shell" -l "$1; echo EN''DE$nr"
  tmux send-keys -t "$shell" Enter
  if [[ -n ${2:-} ]]; then
    warte 'tmux capture-pane -p -t "$shell" | gq "j/N"'
    tmux send-keys -t "$shell" "$2" Enter
  fi
  warte 'tmux capture-pane -p -t "$shell" | gq -x "ENDE$nr"'
  out=$(tmux capture-pane -p -t "$shell")
}

frisch
a head >/dev/null; k=$(claim HEAD pane); da "$k"
a alpha >/dev/null; w=$(claim alpha pane); da "$w"
a beta-repo >/dev/null; b=$(claim beta-repo pane); da "$b"
mkdir -p "$S/sec/live/kunde"; a kunde >/dev/null; l=$(claim kunde pane); da "$l"
shell=$(tmux new-session -d -P -F '#{pane_id}' -s shell -x 160 -y 40 "$BASH" --norc)

# without authority: refused, logged, no key arrives; the same for every command
zeige "$w" alpha frage "$E"
nein 'antwort alpha 2'; [[ $out == *"keine Vollmacht"* ]] || die "$out"
nein 'plan alpha ja'; nein 'stopp alpha'; nein 'zu alpha --ja'; nein 'zu alpha'; unberuehrt "$w"
grep -q $'\tHEAD\tABGELEHNT antwort alpha: 2$' "$t/state/protokoll" || die "refusal not logged: $(cat "$t/state/protokoll")"
# only vino gives it, in a terminal, with a time and his yes
nein 'vollmacht alpha 2h'; nein 'vollmacht alle 2h'; nein 'vollmacht weg'
rc=0; out=$(a vollmacht alpha 2h 2>&1 <<<j) || rc=$?; [[ $rc == 2 && $out == *Terminal* ]] || die "granted without a terminal: $out"
for x in 'alpha' 'alpha 13h' 'alpha 0m' 'alpha 721m' 'alpha immer' 'kunde 1h' 'HEAD 1h' 'gibtsnicht 1h'; do vino "bash $tool vollmacht $x"; [[ ! -s $t/state/vollmacht ]] || die "granted: $x"; done
vino "bash $tool vollmacht alpha 2h" n; [[ ! -s $t/state/vollmacht ]] || die "granted after n"
vino "bash $tool vollmacht alpha 2h" j; [[ $(a vollmacht) == "alpha "*"noch 2 h" ]] || die "vollmacht: $(a vollmacht)"
h vollmacht; [[ $rc == 0 && $out == alpha* ]] || die "HEAD cannot see it: $out"
[[ $(stat -c %a "$t/state/vollmacht") == 600 ]] || die "mode"
TMUX=x PICK='' a wahl --claude >/dev/null 2>&1 || true; gq -E 'alpha +[?] fragt .*\[Vollmacht 2 h\]' <"$LOG.fzf" || die "picker: $(cat "$LOG.fzf")"
# Codex is no vino either: in a terminal, where nothing but its process tells, and from its sandbox, where only its variable does
ln -s "$BASH" "$t/bin/codex"
cx() { vino "codex -c 'bash $tool $1; echo rc=\$?'"; [[ $out == *rc=2* ]] || die "Codex may: $1: $out"; }
cx 'vollmacht alpha 3h'; cx 'zu alpha --ja'; cx 'antwort alpha 1'; cx 'stopp alpha'; unberuehrt "$w"
[[ $(a vollmacht) == "alpha "*"noch 2 h" ]] || die "Codex changed it: $(a vollmacht)"
for x in 'vollmacht alpha 3h' 'zu alpha' 'antwort alpha: 1' 'stopp alpha'; do grep -qF "ABGELEHNT $x" "$t/state/protokoll" || die "Codex not logged: $x: $(cat "$t/state/protokoll")"; done
rc=0; out=$(CODEX_THREAD_ID=x a zu alpha --ja 2>&1 </dev/null) || rc=$?; [[ $rc == 2 ]] || die "Codex in its sandbox may: $out"; unberuehrt "$w"
# its permission prompt: after "Yes" no hook runs until the command ends, only the title tells
c=$(tmux new-session -d -P -F '#{pane_id}' -s cx -c "$S/plain" codex --norc); p=$(tmux display -p -t "$c" '#{pane_pid}')
mkdir -p "$t/state/codex"
jq --arg p "$c" '.name = "cx" | .tmux = "cx" | .pane = $p | .sid = "sid-cx" | .agent = "codex" | .zustand = "fragt"' "$t/state/sitzungen/alpha.json" >"$t/state/sitzungen/cx.json"
jq -n --argjson pid "$p" --arg ps "$(awk '{sub(/^.*\) /, ""); print $20}' "/proc/$p/stat")" --arg cwd "$S/plain" \
  '{pid: $pid, procStart: $ps, sessionId: "sid-cx", cwd: $cwd, kind: "interactive", agent: "codex", status: "waiting", freigabe: true, statusUpdatedAt: (now * 1000 | floor)}' >"$t/state/codex/$p.json"
tmux select-pane -t "$c" -T "[ ! ] Action Required | plain"; a liste | gq "^cx .*fragt" || die "Codex asks: $(a liste)"
tmux select-pane -t "$c" -T "plain"; a liste | gq "^cx .*arbeitet" || die "Codex got its yes: $(a liste)"
rm "$t/state/sitzungen/cx.json"; a liste | gq "^wild .*/plain$" && die "a Codex without a claim is listed as a Claude: $(a liste)"
tmux kill-session -t =cx; rm "$t/state/codex/$p.json"
# the question in full, then the answer: work goes on, and the log has it
printf '{"type":"user","message":{"content":"Bau"}}\n' >"$ARBEIT_PROJECTS/p/sid-alpha.jsonl"
h 'lies alpha'; [[ $out == *"OFFENE FRAGE 1: Welche"*"  2. Blau: ruhig"* ]] || die "lies: $out"
nein 'antwort alpha 3'; nein 'antwort alpha 1,2'; nein 'antwort alpha 1 2'; nein 'antwort alpha " "'; nein 'plan alpha ja'; unberuehrt "$w"
h 'antwort alpha 2'; [[ $rc == 0 && $out == "Beantwortet: alpha" && $(ergebnis "$w") == 2 ]] || die "antwort: $out"
grep -q $'\tHEAD\tantwort alpha: 2$' "$t/state/protokoll" || die "answer not logged"
nein 'antwort alpha 2' # nothing open any more
# own words, several at once, several questions
zeige "$w" alpha frage "$E"; h 'antwort alpha "lieber 2 Grüntöne"'; [[ $(ergebnis "$w") == "[HEAD] lieber 2 Grüntöne" ]] || die "own words: $out"
zeige "$w" alpha frage "$M"; nein 'antwort alpha Obst'; unberuehrt "$w"; h 'antwort alpha 1,3'; [[ $(ergebnis "$w") == 1,3 ]] || die "several: $out"
zeige "$w" alpha frage "$Z"; h 'antwort alpha 1 2,3'; [[ $(ergebnis "$w") == "1 2,3" ]] || die "two questions: $out"
# plans
zeige "$w" alpha plan; nein 'antwort alpha 1'; unberuehrt "$w"; h 'plan alpha ja'; [[ $(ergebnis "$w") == "plan 2" ]] || die "plan ja: $out"
zeige "$w" alpha plan; h 'plan alpha "Nimm Blau"'; [[ $(ergebnis "$w") == "plan: [HEAD] Nimm Blau" ]] || die "plan back: $out"
jq -e 'has("dialog") | not' "$t/state/sitzungen/alpha.json" >/dev/null || die "the note of a plan sent back stays"
# a permission prompt is no question, also when an old one is still noted
zeige "$w" alpha rechte; for x in 'antwort alpha 1' 'plan alpha ja' 'stopp alpha' 'zu alpha --ja'; do nein "$x"; done; unberuehrt "$w"
for x in frage:AskUserQuestion:'antwort alpha 1' plan:ExitPlanMode:'plan alpha ja'; do
  jq --arg t "$(cut -d: -f2 <<<"$x")" --argjson q "$E" '.dialog = {tool: $t, sid: .sid, fragen: $q}' "$t/state/sitzungen/alpha.json" >"$t/c" && mv "$t/c" "$t/state/sitzungen/alpha.json"
  nein "${x##*:}"; unberuehrt "$w"
done
h 'lies alpha'; [[ $rc == 0 && $out == *"Do you want to proceed?"* && $out != *"OFFENER PLAN"* ]] || die "old plan above a permission prompt: $out"
# another question on the screen than the noted one: nothing typed
zeige "$w" alpha frage "$E"; jq '.dialog.fragen[0].options |= reverse' "$t/state/sitzungen/alpha.json" >"$t/c" && mv "$t/c" "$t/state/sitzungen/alpha.json"
nein 'antwort alpha 2'; unberuehrt "$w"; grep -q 'ABGEBROCHEN antwort alpha: 2' "$t/state/protokoll" || die "abort not logged"
# only this session, only HEAD: not beta-repo, not from beta-repo, not with HEAD's name in the environment
zeige "$b" beta-repo frage "$E"; nein 'antwort beta-repo 1'; unberuehrt "$b"
neustart "$b" claude; zeige "$w" alpha frage "$E"
for x in '' 'ARBEIT_NAME=HEAD ' "TMUX_PANE=$k "; do im "$b" "${x}bash \"\$ARBEIT_TOOL\" antwort alpha 1"; [[ $rc == 2 ]] || die "another session answers: $out"; done; unberuehrt "$w"
# it belongs to the pane: a new name keeps it, a new session with the old name gets nothing
tmux rename-session -t =alpha farbe; a liste >/dev/null; [[ $(a vollmacht) == farbe* ]] || die "rename: $(a vollmacht)"
a alpha "x" >/dev/null; n=$(jq -r 'select(.name | startswith("alpha")) | .name' "$t"/state/sitzungen/*.json); [[ -n $n && $(a vollmacht) != *alpha* ]] || die "inherited: $(a vollmacht)"
h 'antwort farbe 1'; [[ $(ergebnis "$w") == 1 ]] || die "after the rename: $out"
# time over; too long in the file counts as nothing
zeige "$w" farbe frage "$E"; cp "$t/state/vollmacht" "$t/v"
awk -F'\t' -v OFS='\t' '{$4 = 1; print}' "$t/v" >"$t/state/vollmacht"; nein 'antwort farbe 1'
awk -F'\t' -v OFS='\t' '{$4 = 9999999999; print}' "$t/v" >"$t/state/vollmacht"; nein 'antwort farbe 1'
# a new tmux server counts panes from %0 again: the same pane number, another session
awk -F'\t' -v OFS='\t' '{$3 = $3 - 1; print}' "$t/v" >"$t/state/vollmacht"; nein 'antwort farbe 1'
# all: new sessions too, never sec/live, never a session that touched it; one taken out stays out; weg ends it
vino "bash $tool vollmacht alle 30m" j; [[ $(a vollmacht) == "Für alle Sitzungen, auch neue: noch 30 min"*beta-repo* && $(a vollmacht) != *kunde* ]] || die "alle: $(a vollmacht)"
zeige "$l" kunde frage "$E"; nein 'antwort kunde 1'; nein 'zu kunde --ja'; unberuehrt "$l"
echo '{"type":"assistant","message":{"content":[{"type":"tool_use","name":"Read","input":{"file_path":"/h/src/sec/live/x"}}]}}' >"$ARBEIT_PROJECTS/p/sid-farbe.jsonl"
nein 'antwort farbe 1'; rm "$ARBEIT_PROJECTS/p/sid-farbe.jsonl"
# the pane number of an old claim belongs to another session now
jq --arg p "$l" '.name = "alt" | .pane = $p | .start = 5' "$t/state/sitzungen/farbe.json" >"$t/state/sitzungen/alt.json"; zeige "$l" kunde arbeit; nein 'stopp alt'; unberuehrt "$l"; rm "$t/state/sitzungen/alt.json"
vino "bash $tool vollmacht weg farbe"; nein 'antwort farbe 1'; [[ $(a vollmacht) == *beta-repo* ]] || die "weg took all"
unberuehrt "$w"
vino "bash $tool vollmacht farbe 1h" j; h 'antwort farbe 1'; [[ $(ergebnis "$w") == 1 ]] || die "given again: $out"
# stopp: only while it works; the claim says wartet, sag can go on. A new task after fertig needs the authority too
zeige "$w" farbe arbeit; h 'zu farbe --ja'; [[ $rc == 1 && $out == "farbe arbeitet noch."* ]] || die "zu --ja while it works: $out"
h 'stopp farbe'; [[ $rc == 0 && $(ergebnis "$w") == ESC && $(claim farbe zustand) == wartet ]] || die "stopp: $out"
verlauf farbe sid-farbe arbeitet wartet stopp
tmux -u capture-pane -p -t "$w" | gq "Bau etwas" && die "the old prompt is left in the input line"
nein 'stopp farbe'
ENDE=shell zeige "$w" farbe arbeit; h 'stopp farbe'; [[ $rc == 0 && $(claim farbe zustand) == wartet ]] || die "stopp with a command in the background: $out"
im "$b" true; setz beta-repo zustand fertig sid sid-beta; jq '.status = "idle" | .sessionId = "sid-beta"' "$ARBEIT_SESSIONS/$(tmux display -p -t "$b" '#{pane_pid}').json" >"$t/c" && cp "$t/c" "$ARBEIT_SESSIONS/$(tmux display -p -t "$b" '#{pane_pid}').json"
h 'sag beta-repo "Noch etwas"'; [[ $out == "Getippt in beta-repo." ]] || die "sag after fertig: $out"
vino "bash $tool vollmacht weg"; [[ $(a vollmacht) == "Keine Sitzung"* ]] || die "weg: $(a vollmacht)"
h 'sag beta-repo "Noch etwas"'; [[ $out == *"nichts getippt"* ]] || die "sag after fertig without authority: $out"
nein 'zu beta-repo --ja'
# frisch: /clear first, the task only into the new conversation. The fake Claude takes a new sid at /clear, as the hook writes it
cat >"$t/bin/klar" <<'FAKE'
#!/usr/bin/env bash
# klar CLAIM [stumm|halb]: a waiting Claude with a dim suggestion that logs each line it gets; at /clear it starts a new
# conversation, "stumm" does not; "halb": the owner has typed something
ps=$(awk '{sub(/^.*\) /, ""); print $20}' "/proc/$$/stat"); c=$ARBEIT_STATE/sitzungen/$1.json; d=$FEED/${TMUX_PANE#%}
mkdir -p "$d"; rm -f "$d"/*
melde() { jq -n --argjson pid $$ --arg ps "$ps" --arg cwd "$PWD" --arg sid "$1" '{pid: $pid, procStart: $ps, sessionId: $sid, cwd: $cwd, kind: "interactive", entrypoint: "cli", status: "idle"}' >"$ARBEIT_SESSIONS/$$.json"; }
v=$'\e[2mein Vorschlag\e[0m'; [[ ${2:-} != halb ]] || v="halb getippt"
melde alt-sid; printf '❯\302\240%s\n' "$v"; touch "$d/da" "$d/bild"
while IFS= read -r z; do
  printf '%s\n' "$z" >>"$d/zeilen"
  [[ $z != /clear || ${2:-} == stumm ]] || { melde neu-sid; jq '.sid = "neu-sid"' "$c" >"$c.x" && mv "$c.x" "$c"; }
done
FAKE
chmod +x "$t/bin/klar"
klar() { neustart "$w" -- klar farbe "${1:-}"; warte "[[ -f $FEED/${w#%}/bild ]]"; setz farbe sid alt-sid zustand "${2:-wartet}"; }
klar; nein 'frisch farbe "Neues Thema"'; [[ ! -e $FEED/${w#%}/zeilen ]] || die "frisch without authority typed"
vino "bash $tool vollmacht farbe 1h" j
klar "" fertig; h 'frisch farbe "Neues Thema"'; warte "[[ \$(wc -l <$FEED/${w#%}/zeilen) == 2 ]]"
[[ $rc == 0 && $out == *"claude --resume alt-sid"* && $(head -n1 "$FEED/${w#%}/zeilen") == /clear ]] || die "frisch: $out"
[[ $(tail -n1 "$FEED/${w#%}/zeilen") == "[HEAD] Neues Thema Wenn du fertig bist: "* && $(claim farbe auftrag) == "Neues Thema" ]] || die "frisch, the task: $(cat "$FEED/${w#%}/zeilen")"
klar halb; nein 'frisch farbe "Neues Thema"'; [[ $out == *"schon Text"* && ! -e $FEED/${w#%}/zeilen ]] || die "typed behind the owner's text: $out"
klar stumm; nein 'frisch farbe "Neues Thema"'; [[ $(cat "$FEED/${w#%}/zeilen") == /clear ]] || die "the task went into the old conversation"
zeige "$w" farbe arbeit; nein 'frisch farbe x'; unberuehrt "$w"
vino "bash $tool vollmacht weg farbe"
vino "bash $tool vollmacht beta-repo 5m" j; h 'zu beta-repo --ja'; [[ $rc == 0 && ! -e $t/state/sitzungen/beta-repo.json ]] || die "zu --ja: $out"
gq -P '^\d+\tbeta-repo\tsid-beta\t(fertig|wartet)\tweg\tzu-head$' <"$t/state/verlauf.tsv" || die "HEAD's close is not in the log: $(cat "$t/state/verlauf.tsv")"
[[ $(a protokoll 3) == *"zu beta-repo"* && $(a protokoll) == *$'\tvino\tvollmacht beta-repo 5m'* ]] || die "protokoll: $(a protokoll)"

# ── the state is what Claude says: no hook runs after "Yes", after Esc, or at the trust question ──
zustand() { a liste | awk -v n="$1" '$1 == n {print $2}'; }
# each change that only Claude's status tells is one line in the log, with its time, however often somebody looks
zeige "$w" farbe arbeit; x=$ARBEIT_SESSIONS/$(tmux display -p -t "$w" '#{pane_pid}').json
status() { jq --arg s "$1" --argjson t "$2" '.status = $s | .statusUpdatedAt = $t * 1000' "$x" >"$t/c" && cp "$t/c" "$x"; a liste >/dev/null; a liste >/dev/null; }
um() { gq -xF "$1"$'\tfarbe\tsid-farbe\t'"$2"$'\t'"$3"$'\tstatus' <"$t/state/verlauf.tsv" || die "no status line $*: $(cat "$t/state/verlauf.tsv")"; }
zeilen_status() { grep -c $'\tstatus$' "$t/state/verlauf.tsv" || true; }
: >"$t/state/verlauf.tsv"
setz farbe zustand fragt zustand_seit 1000; status waiting 995; [[ $(zeilen_status) == 0 ]] || die "nothing changed"
status busy 1090; um 1090 fragt arbeitet # "Yes" to a permission prompt
status waiting 1200; um 1200 arbeitet fragt # the next prompt, before its hook
setz farbe zustand_seit 1205; status waiting 1200; [[ $(zeilen_status) == 2 ]] || die "the hook's line came, one more is wrong: $(cat "$t/state/verlauf.tsv")"
status busy 1300; um 1300 fragt arbeitet
setz farbe zustand arbeitet zustand_seit 2000; status idle 1999; [[ $(zeilen_status) == 3 ]] || die "a status from before the hook: $(cat "$t/state/verlauf.tsv")"
zeige "$w" farbe arbeit; setz farbe zustand fragt; [[ $(zustand farbe) == arbeitet ]] || die "after Yes: $(a liste)"
zeige "$w" farbe rechte; setz farbe zustand arbeitet; [[ $(zustand farbe) == fragt ]] || die "open prompt: $(a liste)"
tmux send-keys -t "$w" 1; ergebnis "$w" >/dev/null; [[ $(zustand farbe) == wartet ]] || die "idle: $(a liste)"
setz farbe zustand fertig; [[ $(zustand farbe) == fertig ]] || die "fertig stays: $(a liste)"
# wache: the time is Claude's, so the hook that comes later is no second news; a session that touched sec/live tells no result
export ARBEIT_TAKT=0.2; for x in "$t"/state/sitzungen/*.json; do jq '.von = "x"' "$x" >"$t/c" && mv "$t/c" "$x"; done
zeige "$w" farbe rechte; setz farbe von HEAD zustand arbeitet zustand_seit 5; x=$ARBEIT_SESSIONS/$(tmux display -p -t "$w" '#{pane_pid}').json
rc=0; TMUX_PANE=$k timeout 2 bash "$tool" wache >"$t/w" || rc=$?; [[ $rc == 124 && ! -s $t/w ]] || die "wache before 10 s: $(<"$t/w")"
jq '.statusUpdatedAt -= 20000' "$x" >"$t/c" && cp "$t/c" "$x"; h wache; [[ $out == "farbe: fragt" ]] || die "wache: $out"
setz farbe zustand fragt zustand_seit "$(($(date +%s) - 11))"; rc=0; TMUX_PANE=$k timeout 2 bash "$tool" wache >"$t/w" || rc=$?; [[ $rc == 124 && ! -s $t/w ]] || die "wache tells it twice: $(<"$t/w")"
echo '{"type":"assistant","message":{"content":[{"type":"tool_use","name":"Read","input":{"file_path":"/h/src/sec/live/x"}}]}}' >"$ARBEIT_PROJECTS/p/sid-farbe.jsonl"
jq '.status = "idle"' "$x" >"$t/c" && cp "$t/c" "$x"; setz farbe zustand fertig ergebnis "Kunde X" zustand_seit 6; h wache; [[ $out == "farbe: fertig" ]] || die "wache shows a locked result: $out"
printf '#!%s\necho "$*" >>"$LOG.bm"\n' "$BASH" >"$t/bin/bm"; chmod +x "$t/bin/bm"; rm -f "$LOG.bm"; setz HEAD sid sid-head
neustart "$w" claude; im "$w" 'bash "$ARBEIT_TOOL" fertig "Kunde X"'; [[ $rc == 0 && ! -e $LOG.bm ]] || die "fertig sends a locked result: $out"
rm "$ARBEIT_PROJECTS/p/sid-farbe.jsonl"; im "$w" 'bash "$ARBEIT_TOOL" fertig "Alles da"'; [[ -s $LOG.bm ]] || die "fertig sends nothing"
setz farbe zustand arbeitet start 5; tmux respawn-pane -k -t "$w" "echo ' Trust this folder?'; exec sleep 300"
warte '[[ $(zustand farbe) == fragt ]]' # started again: the claim still has the sid from before

echo "part 4 passed"
exit 0
fi

if [[ $teil == 2 ]]; then
# start_with_arbeit: the name stays through the first prompt, Claude already has it as its title
frisch
a alpha "Farben" >/dev/null
p=$(claim alpha pane); da "$p"
ev "$p" SessionStart s1 "$S/alpha" startup alpha; [[ -z $out ]] || die "title again: $out"
ev "$p" UserPromptSubmit s1 "$S/alpha" "Bitte mach die Farben schöner" alpha
passt "$p" alpha
touch -d "@$(($(date +%s) - 5))" "$t/state/sitzungen/alpha.post"; a liste | gq "^alpha .*✉" || die "no ✉ for mail"
ev "$p" Stop s1 "$S/alpha"; a liste | gq "^alpha .*✉" || die "Stop shows no mail, ✉ must stay"
ev "$p" UserPromptSubmit s1 "$S/alpha" "weiter" alpha; a liste | gq "^alpha .*✉" && die "✉ after the prompt that showed the mail"

# start_without_arbeit: a number as tmux name → project, then the topic of the first real prompt; Claude gets the title
p=$(sitzung "" "$S/beta-repo"); da "$p"
[[ $(wo "$p") =~ ^[0-9]+$ ]]
ev "$p" SessionStart s2 "$S/beta-repo" startup
passt "$p" beta-repo; [[ $(titel) == beta-repo && $(claim beta-repo von) == vino ]] || die "wild start: $out"
for x in "ja, mach weiter" "/model opus" "<task-notification>fertig</task-notification>"; do
  ev "$p" UserPromptSubmit s2 "$S/beta-repo" "$x" beta-repo
  passt "$p" beta-repo
done
ev "$p" UserPromptSubmit s2 "$S/beta-repo" $'Kannst du bitte die Überschrift geheim123 größer machen?\nzweite Zeile' beta-repo
passt "$p" beta-repo/ueberschrift-groesser
[[ $(titel) == beta-repo/ueberschrift-groesser && $(claim beta-repo/ueberschrift-groesser auftrag) == *"[REDACTED]"* ]] || die "topic: $out"
ev "$p" UserPromptSubmit s2 "$S/beta-repo" "Jetzt etwas ganz anderes" beta-repo/ueberschrift-groesser
passt "$p" beta-repo/ueberschrift-groesser; [[ -z $out ]] || die "second prompt renames"

# clear: the name stays until the first new task, then follows it; a title Claude still has from before is no name by hand
ev "$p" SessionStart s3 "$S/beta-repo" clear beta-repo/ueberschrift-groesser
[[ -z $out ]] || die "title at clear: $out"
passt "$p" beta-repo/ueberschrift-groesser
ev "$p" UserPromptSubmit s3 "$S/beta-repo" "Login kaputt" beta-repo/ueberschrift-groesser
passt "$p" beta-repo/login-kaputt; [[ $(titel) == beta-repo/login-kaputt ]]
ev "$p" UserPromptSubmit s3 "$S/beta-repo" "noch ein Satz dazu" beta-repo/login-kaputt
passt "$p" beta-repo/login-kaputt; [[ -z $out ]] || die "title again: $out"
# the SessionStart of clear got lost: a new session id does the same
jq '.sid = "s3"' "$t/state/sitzungen/beta-repo__login-kaputt.json" >"$t/x" && mv "$t/x" "$t/state/sitzungen/beta-repo__login-kaputt.json"
ev "$p" UserPromptSubmit s4 "$S/beta-repo" "Suche verbessern" beta-repo/login-kaputt
passt "$p" beta-repo/suche-verbessern
# a session started with arbeit follows after clear too; fertig and von use the new name, ARBEIT_NAME is still the old one
p1=$(claim alpha pane)
ev "$p1" SessionStart s5 "$S/alpha" clear alpha
ev "$p1" UserPromptSubmit s5 "$S/alpha" "Doku schreiben" alpha
passt "$p1" alpha/doku-schreiben
im "$p1" 'echo "$ARBEIT_NAME"; bash "$ARBEIT_TOOL" fertig "Doku steht."'
[[ $out == alpha$'\n'* && $(claim alpha/doku-schreiben zustand) == fertig ]] || die "fertig after rename: $out"
im "$p1" 'bash "$ARBEIT_TOOL" plain "hilf"'
[[ $(claim plain von) == alpha/doku-schreiben ]] || die "von after rename: $(claim plain von)"
# its child keeps its parent through the next rename
ev "$p1" SessionStart s6 "$S/alpha" clear alpha/doku-schreiben
ev "$p1" UserPromptSubmit s6 "$S/alpha" "Bilder tauschen" alpha/doku-schreiben
passt "$p1" alpha/bilder-tauschen; [[ $(claim plain von) == alpha/bilder-tauschen ]] || die "child lost its parent"

# project_change: other worktree, other project; a folder outside every project changes nothing
ev "$p1" UserPromptSubmit s6 "$S/alpha/.worktrees/farben" "weiter" alpha/bilder-tauschen
passt "$p1" alpha/farben; [[ $(claim alpha/farben ordner) == "$S/alpha/.worktrees/farben" ]]
ev "$p1" Stop s6 "$HOME"; passt "$p1" alpha/farben
ev "$p1" Stop s6 "$S/my.proj"; passt "$p1" my.proj/farben
[[ $(claim my.proj/farben projekt) == my.proj ]]

# double names get a number
q=$(sitzung "" "$S/beta-repo"); da "$q"
ev "$q" SessionStart d1 "$S/beta-repo" startup; passt "$q" beta-repo
ev "$q" UserPromptSubmit d1 "$S/beta-repo" "Suche verbessern"; passt "$q" beta-repo/suche-verbessern-2
passt "$p" beta-repo/suche-verbessern
r=$(sitzung "" "$S/beta-repo"); da "$r"; ev "$r" SessionStart d2 "$S/beta-repo" startup; passt "$r" beta-repo
r2=$(sitzung "" "$S/beta-repo"); da "$r2"; ev "$r2" SessionStart d3 "$S/beta-repo" startup; passt "$r2" beta-repo-2

# a name by hand stays: tmux rename-session (also seen by the list alone), /rename, a tmux session named at its start
tmux rename-session -t "=beta-repo" mein-name
a liste >/dev/null; passt "$r" mein-name
ev "$r" SessionStart d4 "$S/beta-repo" clear beta-repo
ev "$r" UserPromptSubmit d4 "$S/beta-repo" "Ganz neues Thema" beta-repo
passt "$r" mein-name; [[ $(titel) == mein-name && $(claim mein-name auftrag) == "Ganz neues Thema" ]] || die "hand: $out"
ev "$r" UserPromptSubmit d4 "$S/alpha" "woanders" mein-name
passt "$r" mein-name; [[ $(claim mein-name projekt) == alpha ]]
ev "$r2" UserPromptSubmit d3 "$S/beta-repo" "Hallo Welt bauen" "Größe & Menüs"
passt "$r2" "Groesse-_-Menues"; [[ -z $out ]] || die "the owner's title was changed: $out"
ev "$r2" SessionStart d5 "$S/beta-repo" clear "Größe & Menüs"
ev "$r2" UserPromptSubmit d5 "$S/beta-repo" "Noch was Neues" "Größe & Menüs"; passt "$r2" "Groesse-_-Menues"
# /rename back to an earlier title counts too, also to one that arbeit gave
ev "$r2" UserPromptSubmit d5 "$S/beta-repo" "x" "foo"; passt "$r2" foo
ev "$r2" UserPromptSubmit d5 "$S/beta-repo" "x" "Größe & Menüs"; passt "$r2" "Groesse-_-Menues"
ev "$q" UserPromptSubmit d1 "$S/beta-repo" "x" beta-repo/suche-verbessern-2; [[ -z $out ]] || die "title: $out"
ev "$q" UserPromptSubmit d1 "$S/beta-repo" "x" beta-repo; passt "$q" beta-repo; [[ -z $out && $(claim beta-repo hand) == true ]] || die "/rename to the project: $out"
# also right after the first automatic name, before Claude ever showed it
mkdir -p "$S/tafel"; o=$(sitzung "" "$S/tafel"); da "$o"; ev "$o" SessionStart n1 "$S/tafel" startup
ev "$o" UserPromptSubmit n1 "$S/tafel" "Tabelle bauen" tafel; passt "$o" tafel/tabelle-bauen
ev "$o" UserPromptSubmit n1 "$S/tafel" "x" tafel; passt "$o" tafel; [[ -z $out && $(claim tafel hand) == true ]] || die "/rename at once: $out"
# a project with a dot: its resumed title is no name by hand
o=$(sitzung "" "$S/my.proj"); da "$o"; ev "$o" SessionStart o1 "$S/my.proj" resume my.proj/login
passt "$o" my.proj/login; [[ $(claim my.proj/login hand) == false && -z $out ]] || die "dot: $out"
# a rename that was cut off after tmux: the list finishes it, still not by hand
jq '.titel += ["my.proj/neu"]' "$t/state/sitzungen/my.proj__login.json" >"$t/x" && mv "$t/x" "$t/state/sitzungen/my.proj__login.json"
tmux rename-session -t =my_proj/login my_proj/neu; a liste >/dev/null; [[ $(claim my_proj/neu hand) == false ]] || die "cut off rename counts as by hand"
h=$(sitzung werkstatt "$S/beta-repo"); da "$h"
ev "$h" UserPromptSubmit d6 "$S/beta-repo" "Alles umbauen"; passt "$h" werkstatt
# claims from before the field "hand": a name without its project was given by hand
h=$(sitzung altname "$S/beta-repo"); da "$h"; ev "$h" SessionStart d7 "$S/beta-repo" startup
jq 'del(.hand, .titel)' "$t/state/sitzungen/altname.json" >"$t/x" && mv "$t/x" "$t/state/sitzungen/altname.json"
ev "$h" UserPromptSubmit d7 "$S/beta-repo" "Alles umbauen"; passt "$h" altname

# zeigen: only a tmux client in a window of this desktop is switched. The "windows" are tmux servers of their own, each with a
# client of the test's server in its pane; the "phone" is one that hyprctl does not know.
frisch
cat >"$t/bin/hyprctl" <<'FAKE'
#!/usr/bin/env bash
case $1 in
clients) cat "$HYPR" ;;
dispatch) printf '%s\n' "$2" >>"$LOG.hypr" ;;
esac
FAKE
chmod +x "$t/bin/hyprctl"
export HYPR=$t/fenster
aussen() { "$real" -L "aussen-$1" -f /dev/null "${@:2}"; }
trap 'for x in handy eins zwei; do aussen "$x" kill-server 2>/dev/null || true; done; tmux kill-server 2>/dev/null || true; kill "${pids[@]}" 2>/dev/null || true; rm -rf "$t"' EXIT
declare -A fp=()
for x in eins zwei drei; do tmux new-session -d -s "$x" "sleep 300"; done
offen() { # WINDOW SESSION: a terminal window that shows it
  aussen "$1" new-session -d -x 80 -y 20 "env -u TMUX -u TMUX_PANE bash -c 'tmux attach -t =$2; :'"
  fp[$1]=$(aussen "$1" display -p '#{pid}')
  warte "[[ -n \$(zeigt $1) ]]"
}
zeigt() { # WINDOW → the session its client shows
  local tty; tty=$(aussen "$1" display -p '#{pane_tty}')
  tmux list-clients -F '#{client_name} #{session_name}' | awk -v t="$tty" '$1 == t {print $2}'
}
fenster() { # PID CLASS FOCUS ...
  while (($#)); do jq -nc --argjson p "$1" --arg c "$2" --argjson f "$3" '{pid: $p, class: $c, focusHistoryID: $f, address: "0x\($p)"}'; shift 3; done | jq -s . >"$HYPR"
}
springe() { rm -f "$LOG.hypr"; : >"$LOG"; (unset TMUX TMUX_PANE; WAYLAND_DISPLAY=x a hin "$1"); }
fokus() { [[ $(cat "$LOG.hypr" 2>/dev/null) == "hl.dsp.focus({ window = \"address:0x$1\" })" ]] || die "focus: $(cat "$LOG.hypr") instead of $1 (line ${BASH_LINENO[0]})"; }
sieht() { [[ "$(zeigt handy) $(zeigt eins) $(zeigt zwei)" == "$*" ]] || die "clients: $(zeigt handy) $(zeigt eins) $(zeigt zwei) instead of $* (line ${BASH_LINENO[0]})"; }
a alpha >/dev/null
offen handy eins; offen eins eins; offen zwei zwei
fremd=$$ # a window without any tmux client
# the phone is the first client; the cockpit window has the second
fenster "$fremd" firefox 0 "${fp[eins]}" cockpit 1
springe alpha; sieht eins alpha zwei; fokus "${fp[eins]}"
# the focused window goes first, whatever its class
tmux switch-client -c "$(aussen eins display -p '#{pane_tty}')" -t =eins
fenster "${fp[eins]}" cockpit 1 "${fp[zwei]}" kitty 0
springe alpha; sieht eins eins alpha; fokus "${fp[zwei]}"
tmux switch-client -c "$(aussen zwei display -p '#{pane_tty}')" -t =zwei
# a kitty window in the background is none to take, a cockpit window without a client neither: the next one, or a new one
fenster "$fremd" cockpit 0 "${fp[zwei]}" kitty 1 "${fp[eins]}" cockpit 2
springe alpha; sieht eins alpha zwei; fokus "${fp[eins]}"
tmux switch-client -c "$(aussen eins display -p '#{pane_tty}')" -t =eins
# only the phone is left, two windows of one process (which one has the client?), the window of `zeig`, no answer: a new window
fenster "$fremd" cockpit 0; neu_offen() { warte 'grep -q "^kitty --class cockpit tmux attach -t =alpha" "$LOG"'; sieht eins eins zwei; [[ ! -e $LOG.hypr ]] || die "focus: $(cat "$LOG.hypr")"; }
springe alpha; neu_offen
fenster "${fp[eins]}" cockpit 0 "${fp[eins]}" cockpit 1; springe alpha; neu_offen
fenster "${fp[eins]}" claude-zeigt 0; springe alpha; neu_offen
echo garbage >"$HYPR"; springe alpha; neu_offen
# Super+N without the bar: the only session that waits is on screen already, but another window has the focus
tmux switch-client -c "$(aussen eins display -p '#{pane_tty}')" -t =alpha
fenster "$fremd" firefox 0 "${fp[eins]}" cockpit 1
rm -f "$LOG.hypr"; (unset TMUX TMUX_PANE; WAYLAND_DISPLAY=x a naechste); sieht eins alpha zwei; fokus "${fp[eins]}"

# on another tmux server (tmux -L look) none of our sessions is there: no listing, key or command may put a claim away or write over one
mkdir "$t/fremd"
fremd() { rc=0; out=$(TMUX=/run/tmux/look,1,0 PATH="$t/fremd:$PATH" "$@" 2>&1 </dev/null) || rc=$?; }
printf '#!%s\nexec %q -L look -f /dev/null "$@"\n' "$BASH" "$real" >"$t/fremd/tmux"; chmod +x "$t/fremd/tmux"
a head >/dev/null
for x in alpha HEAD; do setz "$x" start 5; done # not fresh
stand_vorher=$(cd "$t/state/sitzungen" && cat ./*.json | cksum; ls "$t/state/sitzungen")
for x in liste zeile "zeile --tmux" "zeilen --json" naechste _auswahl _zu head alpha "zu alpha" "zu HEAD" "hin alpha"; do
  read -ra worte <<<"$x"
  fremd bash "$tool" "${worte[@]}"
  [[ $(cd "$t/state/sitzungen" && cat ./*.json | cksum; ls "$t/state/sitzungen") == "$stand_vorher" ]] || die "'$x' on another server changed the claims: $out"
done
[[ $(a liste) == *alpha*  ]] || die "gone on the own server"
# made on a server that lives: its claim stays, and a pane number from there means nothing here. Once that server has ended it is put away
look() { ARBEIT_SOCKET=look PATH="$t/fremd:$PATH" bash "$tool" "$@"; }
weg() { [[ -f $t/state/sitzungen/alt/$1.json && ! -e $t/state/sitzungen/$1.json ]]; }
look plain >/dev/null; look my.proj >/dev/null; look beta-repo >/dev/null
ep=$(tmux display -p -t =eins: '#{pane_id}')
for x in plain my.proj beta-repo; do setz "$x" start "$(($(date +%s) - 30))"; done
setz plain pane "$ep"
a liste >/dev/null; lebend=$(cd "$t/state/sitzungen" && echo plain.json my.proj.json beta-repo.json && ls plain.json my.proj.json beta-repo.json 2>&1 | wc -l)
rc=0; a my.proj >/dev/null 2>&1 || rc=$?; rc2=0; TMUX_PANE=$ep a fertig x >/dev/null 2>&1 || rc2=$?
"$t/fremd/tmux" kill-server
[[ $lebend == *3 && $rc != 0 && $rc2 == 2 ]] || die "while the other server lives: $lebend, start $rc, pane $rc2"
rc=0; out=$(a zu beta-repo 2>&1 </dev/null) || rc=$?
[[ $rc == 2 && $out == *"keine Sitzung"* ]] && weg beta-repo || die "zu, other server ended: $rc $out"
a my.proj >/dev/null || die "arbeit NAME, other server ended"
tmux has-session -t "=my_proj" && [[ -f $t/state/sitzungen/alt/my.proj.json ]] || die "not started here"
a liste >/dev/null; weg plain || die "liste, other server ended"
echo j | a zu my.proj >/dev/null; rm "$t/state/sitzungen/alt/"{plain,my.proj,beta-repo}.json

# zu from a key: the popup as Alt+X opens it, in the window "eins", with a CLAUDECODE left over in tmux's environment
klient() { tmux list-clients -F '#{client_name} #{session_name}' | awk -v t="$(aussen eins display -p '#{pane_tty}')" '$1 == t {print $1}'; }
schaut() { for x in "$@"; do tmux switch-client -c "$(klient)" -t "=$x"; done; } # the last one is on screen
gibt() { tmux has-session -t "=$1" 2>/dev/null; }
taste_zu() { # KEY QUESTION
  tmux display-popup -E -c "$(klient)" -e CLAUDECODE=1 -e "ARBEIT_STATE=$ARBEIT_STATE" -w 100% -h 6 "$BASH $tool _zu" &
  frage=$2; warte 'aussen eins capture-pane -p | gq -F -- "$frage"'
  aussen eins send-keys "$1"
}
a beta-repo >/dev/null
tmux new-session -d -s "un'fug x" "sleep 300"
schaut drei HEAD alpha
taste_zu n "Sitzung alpha schließen? [j/N]"; sleep 0.5
gibt alpha && [[ -f $t/state/sitzungen/alpha.json && $(zeigt eins) == alpha ]] || die "No closed it"
setz alpha zustand arbeitet
# a key typed before the question shows is no answer
tmux display-popup -E -c "$(klient)" -e CLAUDECODE=1 -e "ARBEIT_STATE=$ARBEIT_STATE" -w 100% -h 6 "sleep 0.6; $BASH $tool _zu" &
sleep 0.3; aussen eins send-keys j
warte 'aussen eins capture-pane -p | gq -F "Trotzdem schließen? [j/N]"' || die "no question after an early key"
sleep 0.5; gibt alpha || die "an early key closed it"
aussen eins send-keys n; sleep 0.3; gibt alpha || die "No closed it"
# renamed while the question is open: the same session closes, and its claim goes along
setz beta-repo start "$(($(date +%s) - 30))"
schaut beta-repo; [[ $(zeigt eins) == beta-repo ]]
tmux display-popup -E -c "$(klient)" -e CLAUDECODE=1 -e "ARBEIT_STATE=$ARBEIT_STATE" -w 100% -h 6 "$BASH $tool _zu" &
warte 'aussen eins capture-pane -p | gq -F "Sitzung beta-repo schließen? [j/N]"'
bp=$(jq -r .pane "$t/state/sitzungen/beta-repo.json")
tmux rename-session -t =beta-repo umgetauft; a liste >/dev/null
aussen eins send-keys j
warte '! gibt umgetauft && ! gibt beta-repo' || die "renamed meanwhile: it lives on"
warte '[[ -z $(jq -r --arg p "$bp" "select(.pane == \$p) | .name" "$t"/state/sitzungen/*.json) ]]' || die "its claim stays"
jq -e --arg p "$bp" 'select(.pane == $p)' "$t"/state/sitzungen/alt/*.json >/dev/null || die "its claim is lost"
# "sicht" is the window of zeig: its client leaves tmux instead of showing another session, the next zeig opens a new one
aussen sichtfenster new-session -d -x 80 -y 24 "env -u TMUX -u TMUX_PANE $BASH -c 'tmux new-session -s sicht \"sleep 300\"'"
warte 'gibt sicht'
sk=$(tmux list-clients -t =sicht -F '#{client_name}')
tmux display-popup -E -c "$sk" -e "ARBEIT_STATE=$ARBEIT_STATE" -w 100% -h 6 "$BASH $tool _zu" &
warte 'aussen sichtfenster capture-pane -p | gq -F "Sitzung sicht schließen? [j/N]"'
aussen sichtfenster send-keys j; warte '! gibt sicht'; sleep 0.3
! tmux list-clients -F '#{client_name}' | gq -xF -- "$sk" || die "the window of zeig shows another session"
a beta-repo >/dev/null; schaut HEAD alpha
taste_zu j "alpha arbeitet gerade. Trotzdem schließen? [j/N]"
warte '! gibt alpha && [[ -f $t/state/sitzungen/alt/alpha.json ]]'
[[ $(zeigt eins) == HEAD ]] || die "not in its last session: $(zeigt eins)"
taste_zu j "Sitzung HEAD schließen? [j/N]"
warte '! gibt HEAD && [[ ! -e $t/state/sitzungen/HEAD.json ]]'
[[ -n $(zeigt eins) ]] || die "out of tmux after HEAD"
# one without a claim, whatever its name
schaut beta-repo "un'fug x"
taste_zu j "Sitzung un'fug x schließen? [j/N]"
warte "! gibt \"un'fug x\""
[[ $(zeigt eins) == beta-repo && -f $t/state/sitzungen/beta-repo.json ]] || die "after one without a claim: $(zeigt eins)"
# the phone looks at the same one: it stays in tmux too
schaut drei; gibt eins; [[ $(zeigt handy) == eins ]]; schaut eins
taste_zu j "Sitzung eins schließen? [j/N]"; warte '! gibt eins'
[[ -n $(zeigt handy) && $(zeigt eins) == drei ]] || die "after eins: phone '$(zeigt handy)', window '$(zeigt eins)'"
# Ctrl+X in the picker, with the real fzf: the question, then the list again; Enter after j picks no row, Esc leaves
a plain >/dev/null
ln -sf "$echtes_fzf" "$t/bin/fzf"
tmux display-popup -E -c "$(klient)" -e CLAUDECODE=1 -e "ARBEIT_STATE=$ARBEIT_STATE" -e "SHELL=$BASH" -w 100% -h 100% "$BASH $tool wahl" &
warte 'aussen eins capture-pane -p | gq -F "x schließen"'; warte 'aussen eins capture-pane -p | gq "plain "'
aussen eins send-keys /; warte 'aussen eins capture-pane -p | gq "Suche>"'; aussen eins send-keys plain
warte 'aussen eins capture-pane -p | gq "Suche> plain"'; warte '! aussen eins capture-pane -p | gq "beta-repo "'; aussen eins send-keys C-x
warte 'aussen eins capture-pane -p | gq -F "Sitzung plain schließen? [j/N]"'
aussen eins send-keys j Enter
warte '! gibt plain && [[ -f $t/state/sitzungen/alt/plain.json ]]'
sleep 0.5; aussen eins send-keys Escape; warte 'aussen eins capture-pane -p | gq "beta-repo "'
aussen eins capture-pane -p | gq "plain " && die "the picker still shows it"
[[ $(zeigt eins) == drei ]] || die "the picker jumped"
aussen eins send-keys Escape
# a phone, 45 columns: name, state, context and time of a long name fit
aussen handy kill-server; tmux new-session -d -s "sehr-lang" "sleep 300"
a my.proj "Noch ein sehr langer Auftrag für das Telefon" >/dev/null; a my.proj "Und ein zweiter ziemlich langer Auftrag" >/dev/null
aussen handy new-session -d -x 45 -y 30 "env -u TMUX -u TMUX_PANE SHELL=$BASH ARBEIT_STATE=$ARBEIT_STATE bash -c '$BASH $tool wahl'"
warte 'aussen handy capture-pane -p | gq -E "  [a-z-]+… (▲ wartet|● arbeitet) +– +jetzt"' || die "picker at 45 columns"
warte 'aussen handy capture-pane -p | gq -F "m Menü · / suchen · Esc zu"' || die "keys at 45 columns: $(aussen handy capture-pane -p)"
# a Claude gets nothing by it: its stdin is no terminal
id=$(tmux display -p -t "=drei:" '#{session_id}')
rc=0; out=$(echo j | TMUX="$t/x/default,1,${id#?}" CLAUDECODE=1 a _zu 2>&1) || rc=$?
[[ $rc == 2 && $out == *"bestätigt vino selbst"* ]] && gibt drei || die "a Claude closes one without a claim: $rc $out"

echo "part 2 passed"
exit 0
fi

# hidden in HEAD: the window moves into its own session, HEAD keeps name, claim and pane
frisch
a head >/dev/null
k=$(claim HEAD pane); da "$k"
ev "$k" SessionStart h1 "$HOME" startup HEAD; ev "$k" SessionStart h2 "$HOME" clear HEAD
ev "$k" UserPromptSubmit h2 "$S/alpha" "Neues Thema für den Kopf" HEAD; passt "$k" HEAD
w=$(tmux new-window -d -P -F '#{pane_id}' -t =HEAD: -c "$S/alpha/.worktrees/farben" claude); da "$w"
u=$(tmux split-window -d -P -F '#{pane_id}' -t "$k" -c "$S/plain" claude); da "$u"
[[ $(a liste | grep -c '^wild') == 2 ]] || die "hidden windows not listed: $(a liste)"
im "$w" 'bash "$ARBEIT_TOOL" fertig x'; [[ $rc == 2 ]] || die "a window in HEAD speaks as HEAD: $out"
ev "$w" SessionStart w1 "$S/alpha/.worktrees/farben" startup; passt "$w" alpha/farben
[[ $(claim alpha/farben von) == vino ]] || die "von: $(claim alpha/farben von)"
ev "$u" SessionStart u1 "$S/plain" startup; passt "$u" plain
passt "$k" HEAD
[[ $(tmux list-panes -s -t "=alpha/farben" | wc -l) == 1 ]] || die "helper window left"
# HEAD keeps its name against tmux rename-session too, and the HEAD key starts no second one
tmux rename-session -t =HEAD kopf; a liste >/dev/null; passt "$k" HEAD
tmux rename-session -t =HEAD kopf; a head >/dev/null; passt "$k" HEAD
# HEAD's pane moved into another session: that session keeps its name
tmux join-pane -d -s "$k" -t "$w"; tmux kill-session -t =HEAD 2>/dev/null || true
a liste >/dev/null; [[ $(wo "$w") == alpha/farben ]] || die "HEAD took the name of $(wo "$w")"
tmux new-session -d -s HEAD -x 200 -y 50 "sleep 300"; tmux move-pane -d -s "$k" -t =HEAD:; passt "$k" HEAD
# a Claude moved into another session goes back into one of its own; its old name is taken: both change
tmux split-window -d -t "$w" "sleep 300"; tmux join-pane -d -s "$w" -t "$u"
ev "$w" UserPromptSubmit w1 "$S/alpha/.worktrees/farben" "weiter" alpha/farben
passt "$w" alpha/farben-2; [[ $(claim alpha/farben-2 hand) == false ]] || die "moved: by hand"
passt "$u" plain
# started again in the shell of a closed session: the claim goes on, no second one
a beta-repo >/dev/null; b=$(claim beta-repo pane); da "$b"
unten=$(tmux list-panes -t "$b" -F '#{pane_id}' | grep -vx -- "$b")
setz beta-repo zustand zu
neustart "$unten" -c "$S/beta-repo" claude
ev "$unten" SessionStart b2 "$S/beta-repo" startup; passt "$unten" beta-repo
# the closed one is from before tmux itself was started again: the claim must count for the new server
setz beta-repo zustand zu start 5; ev "$unten" SessionStart b2b "$S/beta-repo" startup
im "$unten" 'bash "$ARBEIT_TOOL" fertig ok'; [[ $rc == 0 && $(claim beta-repo ergebnis) == ok ]] || die "claim from an older tmux server: $out"
setz beta-repo ergebnis "" zustand wartet
# resumed there with a conversation of another project: its title and project win
setz beta-repo zustand zu; neustart "$unten" -c "$S/alpha/.worktrees/farben" claude
ev "$unten" SessionStart b3 "$S/alpha/.worktrees/farben" resume alpha/login
passt "$unten" alpha/login; [[ -z $out && $(claim alpha/login projekt) == alpha && $(claim alpha/login hand) == false ]] || die "resume: $out"
ev "$unten" UserPromptSubmit b3 "$S/alpha/.worktrees/farben" "Etwas bauen" alpha/login; passt "$unten" alpha/login
setz alpha/login zustand zu; neustart "$unten" -c "$S/beta-repo" claude
ev "$unten" SessionStart b4 "$S/beta-repo" resume; passt "$unten" beta-repo/login
tmux kill-session -t =beta-repo/login; a liste >/dev/null; a beta-repo >/dev/null; b=$(claim beta-repo pane); da "$b"
# not ours: the window of zeig, claude -p, a subagent, a job that only inherited TMUX_PANE
z=$(sitzung sicht "$S/alpha"); da "$z"
ev "$z" UserPromptSubmit z1 "$S/alpha" "irgendwas bauen"; [[ $(wo "$z") == sicht && ! -e $t/state/sitzungen/sicht.json ]] || die "sicht renamed"
nr=$(sitzung "" "$S/alpha"); da "$nr"; vor=$(wo "$nr")
j=$(jq -cn --arg c "$S/alpha" '{hook_event_name: "UserPromptSubmit", session_id: "n", cwd: $c, prompt: "Neues Thema"}')
im "$nr" 'CLAUDE_CODE_ENTRYPOINT=sdk-cli bash "$ARBEIT_TOOL" _haken' "$j"
im "$nr" 'bash "$ARBEIT_TOOL" _haken' "$(jq -c '.agent_id = "a1"' <<<"$j")"
TMUX_PANE=$nr bash "$tool" _haken <<<"$j"
[[ $(wo "$nr") == "$vor" ]] || die "renamed by a foreign process: $(wo "$nr")"
# a Claude on another tmux server has the pane number of a claim here: it is nobody and changes nothing
im "$w" 'ARBEIT_SOCKET=default ARBEIT_NAME=HEAD bash "$ARBEIT_TOOL" fertig x'; [[ $rc == 2 ]] || die "another server speaks: $out"
vor=$(cat "$t"/state/sitzungen/*.json)
im "$w" 'ARBEIT_SOCKET=default bash "$ARBEIT_TOOL" _haken' "$(jq -c '.session_id = "fremd"' <<<"$j")"
[[ -z $out && $(cat "$t"/state/sitzungen/*.json) == "$vor" ]] || die "another server changed a claim"
# a no-egress folder gives no topic
mkdir -p "$S/sec/live/eng"
g=$(sitzung "" "$S/sec/live/eng"); da "$g"
ev "$g" SessionStart g1 "$S/sec/live/eng" startup; ev "$g" UserPromptSubmit g1 "$S/sec/live/eng" "Kunde Mustermann testen" eng
passt "$g" eng; [[ -z $(claim eng auftrag) ]] || die "topic from a no-egress folder"

# ── sag types into a session that arbeit started (its pane shows bash), lies reads one ──
sidb=11111111-aaaa
neustart "$b" -- "$BASH" "$tool" _lauf beta-repo
warte '[[ $(tmux display -p -t "$b" "#{pane_current_command}") == bash ]]'
setz beta-repo zustand wartet sid "$sidb" pane "$b"
im "$k" 'bash "$ARBEIT_TOOL" sag beta-repo "Nimm Variante 2"'
[[ $out == "Getippt in beta-repo." ]] || die "sag into a _lauf session: $out"
warte 'tmux capture-pane -p -t "$b" | gq -F "[HEAD] Nimm Variante 2"'
{
  jq -cn '{type: "user", message: {content: "Bau das Menü"}}'
  jq -cn '{type: "user", message: {content: "<system-reminder>intern</system-reminder>"}}'
  jq -cn '{type: "assistant", isSidechain: true, message: {content: [{type: "text", text: "Helfertext"}]}}'
  jq -cn '{type: "assistant", message: {content: [{type: "text", text: "Fertig bis auf geheim42.\u001b[31m"}, {type: "tool_use", name: "Bash", input: {description: "Tests laufen", command: "x"}}]}}'
  jq -cn '{type: "assistant", message: {content: [{type: "tool_use", name: "AskUserQuestion", input: {questions: [{question: "Blau oder rot?", options: [{label: "Blau", description: "ruhig"}]}]}}]}}'
} >"$ARBEIT_PROJECTS/p/$sidb.jsonl"
im "$k" 'bash "$ARBEIT_TOOL" lies beta-repo'
[[ $rc == 0 && $out == "beta-repo · wartet · "*"» Bau das Menü"*"Fertig bis auf [REDACTED]."*"· Bash: Tests laufen"*"FRAGE: Blau oder rot?"*"  - Blau: ruhig" ]] || die "lies: $out"
[[ $out != *intern* && $out != *Helfertext* && $out != *$'\e'* ]] || die "lies shows too much: $out"
im "$k" 'bash "$ARBEIT_TOOL" lies beta-repo 1'; [[ $(wc -l <<<"$out") == 2 ]] || die "lies 1: $out"
grep -q $'\tHEAD\tlies beta-repo$' "$t/state/protokoll" && grep -q $'\tHEAD\tsag beta-repo$' "$t/state/protokoll" || die "protokoll"
# another session may not, also not with HEAD's name or pane in its environment; vino's own shell may
for x in '' 'ARBEIT_NAME=HEAD ' "TMUX_PANE=$k " "env -u CLAUDECODE TMUX_PANE=$k ARBEIT_NAME=HEAD "; do
  im "$w" "${x}bash \"\$ARBEIT_TOOL\" lies beta-repo"
  [[ $rc == 2 && $out == *"nur HEAD"* ]] || die "read by another session with '$x': $out"
done
a lies beta-repo | gq "Bau das Menü" || die "vino cannot read"
# claude -p speaks for the session it runs in, whatever ARBEIT_NAME says
im "$w" 'ARBEIT_NAME=HEAD claude -p "bash $ARBEIT_TOOL lies beta-repo"'; [[ $rc == 2 && $out == *"nur HEAD"* ]] || die "claude -p reads as HEAD: $out"
im "$k" 'claude -p "bash $ARBEIT_TOOL lies beta-repo"'; [[ $rc == 0 ]] || die "claude -p in HEAD: $out"
# a helper that touched a no-egress folder counts for its session
mkdir -p "$ARBEIT_PROJECTS/p/$sidb/subagents"
jq -cn '{type: "assistant", message: {content: [{type: "tool_use", name: "Read", input: {file_path: "/h/src/sec/live/x"}}]}}' >"$ARBEIT_PROJECTS/p/$sidb/subagents/agent-1.jsonl"
im "$k" 'bash "$ARBEIT_TOOL" lies beta-repo'; [[ $rc == 2 && $out != *Menü* ]] || die "lies through a helper: $out"
rm "$ARBEIT_PROJECTS/p/$sidb/subagents/agent-1.jsonl"
# nothing from a no-egress folder, nor from a session that touched one
setz eng sid 22222222-bbbb; echo '{"type":"user","message":{"content":"Kundendaten"}}' >"$ARBEIT_PROJECTS/p/22222222-bbbb.jsonl"
im "$k" 'bash "$ARBEIT_TOOL" lies eng'; [[ $rc == 2 && $out != *Kundendaten* ]] || die "lies no-egress: $out"
jq -cn '{type: "assistant", message: {content: [{type: "tool_use", name: "Read", input: {file_path: "/h/src/sec/live/x"}}]}}' >>"$ARBEIT_PROJECTS/p/$sidb.jsonl"
im "$k" 'bash "$ARBEIT_TOOL" lies beta-repo'; [[ $rc == 2 && $out != *Menü* ]] || die "lies touched no-egress: $out"

# ── the trust question: no hook has run, the menu says fragt, nothing is typed into it ──
a my.proj "Neues bauen" >/dev/null; v=$(claim my.proj pane); da "$v"
a liste | gq -E '^my.proj +arbeitet' || die "trust: $(a liste)"
tmux respawn-pane -k -t "$v" "echo ' Trust this folder?'; exec sleep 300"
warte 'a liste | gq -E "^my.proj +fragt"'
setz my.proj zustand wartet
out=$(a sag my.proj "Hallo"); [[ $out == *"nur vino"* ]] || die "sag at the trust question: $out"
tmux capture-pane -p -t "$v" | gq Hallo && die "typed into the trust question"
rc=0; out=$(a lies my.proj 2>&1) || rc=$?; [[ $rc == 2 && $out == *vertrauen* ]] || die "lies at the trust question: $out"

# ── wache: ends with the news, once each; own sessions only, unless "alle" ──
export ARBEIT_TAKT=0.2
alt=$(($(date +%s) - 60))
for x in my.proj eng plain; do setz "$x" sid "s-$x" zustand arbeitet zustand_seit "$alt" start "$(date +%s)" von vino; done
setz plain von HEAD; setz beta-repo von HEAD zustand wartet zustand_seit "$alt" sid "$sidb"
im "$k" 'bash "$ARBEIT_TOOL" wache'; [[ $out == "beta-repo: wartet" ]] || die "wache: $out"
rc=0; TMUX_PANE=$k timeout 2 bash "$tool" wache >"$t/w" || rc=$?; [[ $rc == 124 && ! -s $t/w ]] || die "wache repeats: $(<"$t/w")"
setz eng zustand fragt; setz plain zustand fertig ergebnis "Alles da."
im "$k" 'bash "$ARBEIT_TOOL" wache'; [[ $out == "plain: fertig (Alles da.)" ]] || die "wache between two runs: $out"
setz plain zustand wartet zustand_seit "$(($(date +%s) + 5))" # fresh: told only when it lasts
rc=0; TMUX_PANE=$k timeout 2 bash "$tool" wache >"$t/w" || rc=$?; [[ $rc == 124 && ! -s $t/w ]] || die "wache too early: $(<"$t/w")"
im "$k" 'bash "$ARBEIT_TOOL" wache alle'; [[ $out == *"eng: fragt"* ]] || die "wache alle: $out"
# an old result does not come with a new state, a no-egress result never
setz plain zustand_seit "$((alt + 1))" ; im "$k" 'bash "$ARBEIT_TOOL" wache'; [[ $out == "plain: wartet" ]] || die "wache old result: $out"
setz eng von HEAD zustand fertig ergebnis "Kunde Mustermann"; im "$k" 'bash "$ARBEIT_TOOL" wache'; [[ $out == "eng: fertig" ]] || die "wache no-egress: $out"
# vino's own wache takes nothing away from HEAD
setz my.proj zustand wartet zustand_seit "$alt"; out=$(a wache); [[ $out == *"my.proj: "* ]] || die "wache vino: $out"
rc=0; TMUX_PANE=$k timeout 2 bash "$tool" wache >"$t/w" || rc=$?; [[ $rc == 124 && ! -s $t/w ]] || die "wache of vino changed HEAD's: $(<"$t/w")"
# a session that worked and is killed: news, and its claim goes to alt/
setz plain zustand arbeitet; TMUX_PANE=$k timeout 2 bash "$tool" wache >/dev/null || true
tmux kill-session -t =plain; im "$k" 'bash "$ARBEIT_TOOL" wache'; [[ $out == "plain: weg" && ! -e $t/state/sitzungen/plain.json ]] || die "wache gone: $out"
# no news: only summed up, told by a message already, closed while it waited. News: a new answer, a message to somebody else
still() { rc=0; TMUX_PANE=$k timeout 2 bash "$tool" wache >"$t/w" || rc=$?; [[ $rc == 124 && ! -s $t/w ]] || die "wache, $1: $(<"$t/w")"; }
sagt() { im "$k" 'bash "$ARBEIT_TOOL" wache'; [[ $out == "$1" ]] || die "wache, $2: $out"; }
g=$ARBEIT_PROJECTS/p/$sidb.jsonl; mkdir -p "${g%/*}"; vor=$(date +%s)
zeit() { vor=$((vor - 1)); setz beta-repo zustand wartet zustand_seit "$((vor - ${1:-100}))"; } # another time each call
frage_an() { echo '{"type":"user","message":{"content":"mach weiter"}}' >>"$g"; }
sagt_was() { jq -cn --arg i "$1" '{type: "assistant", message: {id: $i, content: [{type: "text", text: "da"}]}}' >>"$g"; }
schickt() { # TO [is_error]
  jq -cn --arg to "$1" '{type: "assistant", message: {id: "m-\($to)", content: [{type: "tool_use", id: "tu", name: "SendMessage", input: {to: $to}}]}}' >>"$g"
  jq -cn --argjson e "${2:-false}" '{type: "user", message: {content: [{type: "tool_result", tool_use_id: "tu", is_error: $e, content: "x"}]}}' >>"$g"
}
frage_an; sagt_was m1; zeit; sagt "beta-repo: wartet" "first answer"
echo '{"type":"user","isCompactSummary":true,"message":{"content":"This session is being continued"}}' >>"$g"; zeit; still "summed up"
frage_an; sagt_was m2; zeit; sagt "beta-repo: wartet" "new answer"
frage_an; schickt HEAD; sagt_was m3; zeit; still "message to HEAD"
frage_an; schickt "HEAD [3fa9c1]"; sagt_was m4; zeit; still "message to HEAD with its ref"
setz beta-repo zustand fertig ergebnis "Schon gesagt" zustand_seit 7; still "message and fertig"
frage_an; schickt HEAD true; sagt_was m5; zeit; sagt "beta-repo: wartet" "message that failed"
tut() { jq -cn --arg c "$1" '{type: "assistant", message: {id: "m-w", content: [{type: "tool_use", id: "w", name: "Bash", input: {command: $c}}]}}' >>"$g"; }
frage_an; schickt HEAD; tut 'arbeit fertig "x"'; zeit; still "message, then arbeit fertig"
frage_an; schickt HEAD; tut 'make'; sagt_was m5b; zeit; sagt "beta-repo: wartet" "worked on after the message"
frage_an; schickt HEADER; sagt_was m6; zeit; sagt "beta-repo: wartet" "message to another one"
frage_an; schickt HEAD; setz beta-repo zustand fragt zustand_seit 8; sagt "beta-repo: fragt" "a question after a message"
# "wartet" is held for a minute and goes along with a question; nothing of it is lost when wache ends meanwhile
frage_an; sagt_was m7; zeit 20; still "held"
a plain >/dev/null; setz plain von HEAD zustand fragt zustand_seit 9; im "$k" 'bash "$ARBEIT_TOOL" wache | sort | paste -sd" "'; [[ $out == "beta-repo: wartet plain: fragt" ]] || die "wache, together: $out"
still "both told"; frage_an; sagt_was m8; zeit 20; still "held again"; setz beta-repo zustand zu; still "closed"
setz beta-repo zustand arbeitet; still "works"; zeit; setz beta-repo zustand zu; sagt "beta-repo: zu" "closed in the middle of its work"
# its Claude dies: wache ends, the next one can start
waechter=$(tmux new-window -d -P -F '#{pane_id}' -t =HEAD: claude); da "$waechter"
im "$waechter" 'setsid bash "$ARBEIT_TOOL" wache >/dev/null 2>&1 & sleep 1'
! (exec 8>"$t/state/wache-vino.lock"; flock -n 8) || die "wache did not start"
tmux kill-pane -t "$waechter"
warte '(exec 8>"$t/state/wache-vino.lock"; flock -n 8)'

# head_respawn_spares_a_running_claude: zustand zu, the pane shows bash, but Claude lives in it
frisch
a head >/dev/null; k=$(claim HEAD pane); da "$k"
warte '[[ $(tmux display -p -t "$k" "#{pane_current_command}") == bash ]]'
setz HEAD zustand zu; pid=$(tmux display -p -t "$k" '#{pane_pid}')
a head >/dev/null
[[ $(tmux display -p -t "$k" '#{pane_pid}') == "$pid" ]] || die "HEAD respawned over a running Claude"

echo "part 3 passed"
