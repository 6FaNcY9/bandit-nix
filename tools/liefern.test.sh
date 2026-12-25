#!/usr/bin/env bash
# Test for tools/liefern with fake scripts in a temp dir. Run: tools/liefern.test.sh
set -euo pipefail
trap 'echo "FAIL at line $LINENO" >&2' ERR
here=$(cd "$(dirname "$0")" && pwd)
t=$(mktemp -d)
trap 'rm -rf "$t"' EXIT
export HOME=$t/home LIEFERN_DIR=$t/q
mkdir -p "$HOME" "$t/bin"
# fake gpg: logs the call, fails as often as $t/gpg-fehler says; the real key is never touched
cat >"$t/bin/gpg" <<'EOF'
#!/usr/bin/env bash
cat >/dev/null
echo gpg >>"$T/gpg.log"
n=$(cat "$T/gpg-fehler" 2>/dev/null || echo 0)
((n == 0)) || { echo $((n - 1)) >"$T/gpg-fehler"; echo "Timeout" >&2; exit 2; }
EOF
cp "$here/zeig" "$t/bin/zeig"
chmod +x "$t/bin/gpg" "$t/bin/zeig"
export T=$t PATH=$t/bin:$PATH GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null
l() { bash "$here/liefern" "$@"; }
mk() { printf '#!/usr/bin/env bash\necho "%s" >>"%s/log"\nexit %s\n' "$1" "$t" "${2:-0}" >"$HOME/$1.sh"; }

# empty queue: one sentence, exit 0, for both forms
[[ $(l -n) == "Nichts zu liefern." && $(l </dev/null) == "Nichts zu liefern." ]]

# add keeps the order of adding; a missing script, an empty sentence and a duplicate are refused
mk eins
mk zwei 1
mk drei
l add "$HOME/eins.sh" "Erstes Ding" >/dev/null
l add "$HOME/zwei.sh" "Zweites Ding" >/dev/null
out=$(l add "$HOME/drei.sh" "Drittes Ding")
[[ $out == "Eingestellt als Nr. 3: Drittes Ding" ]]
l add "$HOME/fehlt.sh" "x" 2>/dev/null && exit 1
l add "$HOME/eins.sh" "" 2>/dev/null && exit 1
l add "$HOME/eins.sh" "nochmal" 2>/dev/null && exit 1
[[ $(l -n) == $'1. Erstes Ding\n2. Zweites Ding\n3. Drittes Ding' ]]

# no: nothing runs
out=$(echo n | l)
[[ $out == *"Nichts geliefert."* && ! -e $t/log ]]

# yes: runs in order; a failure blocks only its own group (here: the first word of the name)
rc=0
out=$(echo j | l 2>&1) || rc=$?
[[ $rc == 1 && $(<"$t/log") == $'eins\nzwei\ndrei' ]]
[[ $out == *"Fertig: 2 von 3 geliefert."*"2. Zweites Ding (Fehler, Exit-Code 1)"*"liefern schau"* ]]
[[ $(l -n) == "1. Zweites Ding" ]]
# the done one moved with its date, its loose script in ~ too
compgen -G "$LIEFERN_DIR/fertig/????-??-??-????-eins.sh.eintrag" >/dev/null
compgen -G "$LIEFERN_DIR/fertig/????-??-??-????-eins.sh" >/dev/null
[[ ! -e $HOME/eins.sh && -e $HOME/zwei.sh ]]

# schau: the failed one with the masked end of its log, and it never runs the queue
printf '#!/usr/bin/env bash\necho "token=geheim123 kaputt"\nexit 7\n' >"$HOME/zwei.sh"
echo j | l >/dev/null 2>&1 && exit 1
: >"$t/log"
out=$(echo j | l schau)
[[ $out == *"1. fehler (Exit-Code 7, Gruppe zwei)"*"kaputt"*"Es wartet:"*"1. [zwei] Zweites Ding"* && $out != *geheim123* ]]
[[ ! -s $t/log && $(stat -c %a "$LIEFERN_DIR/laeufe/letzter/") == 700 ]]
# without the masking filter no log line is shown
printf '#!/bin/sh\nexit 9\n' >"$t/bin/zeig"
out=$(l schau); [[ $out != *kaputt* && $out == *"Filter für Geheimnisse"* ]]
cp "$here/zeig" "$t/bin/zeig"

# fixed: the rest runs, the queue is empty
mk zwei
echo j | l >/dev/null
[[ $(<"$t/log") == zwei && $(l -n | head -1) == "Nichts zu liefern." ]]
# empty again: the last three deliveries, newest first, with day and time
out=$(l -n); [[ $(sed -n 2p <<<"$out") == "Zuletzt geliefert:" && $(wc -l <<<"$out") == 5 ]]
[[ $(sed -n 3p <<<"$out") =~ ^\ \ [0-9]{2}\.[0-9]{2}\.\ [0-9]{2}:[0-9]{2}\ \ (Drittes|Zweites|Erstes)\ Ding$ ]]

leer() { rm -f "$LIEFERN_DIR"/warten/*.eintrag "$t/log" "$t/gpg.log" "$t/gpg-fehler"; }
# the same group waits (given, or the longest ~/src project in the name), another group runs on
leer
mkdir -p "$HOME/src/bandit" "$HOME/src/bandit-nix"
mk bandit-nix-a 1; mk bandit-nix-b; mk bandit-c; mk frei
l add "$HOME/bandit-nix-a.sh" "A" >/dev/null
l add "$HOME/bandit-nix-b.sh" "B" >/dev/null
l add "$HOME/bandit-c.sh" "C" >/dev/null
l add --gruppe bandit-nix "$HOME/frei.sh" "D" >/dev/null
rc=0; out=$(echo j | l 2>&1) || rc=$?
[[ $rc == 1 && $(<"$t/log") == $'bandit-nix-a\nbandit-c' && $out == *"2. B (wartet auf Nr. 1)"*"4. D (wartet auf Nr. 1)"* ]]
[[ $(l -n) == $'1. A\n2. B\n3. D' ]]

# exit 20: stays queued, blocks nothing, is no error; a note reaches the summary
leer
printf '#!/usr/bin/env bash\necho "Stick fehlt" >>"$LIEFERN_NOTIZ"\nexit 20\n' >"$HOME/x-stick.sh"
mk x-danach
l add "$HOME/x-stick.sh" "Stick" >/dev/null
l add "$HOME/x-danach.sh" "Danach" >/dev/null
out=$(echo j | l 2>&1)
[[ $(<"$t/log") == x-danach && $out == *"geht gerade nicht"*"Hinweis: Stick fehlt"* && $(l -n) == "1. Stick" ]]

# signing: unlocked once for all, asked again after a timeout; without a key nothing runs; no signature, no gpg
leer
for k in sa sb; do printf '#!/usr/bin/env bash\n: git commit -S\necho %s >>"%s/log"\n' "$k" "$t" >"$HOME/$k.sh"; done
l add "$HOME/sa.sh" "SA" >/dev/null 2>&1; l add "$HOME/sb.sh" "SB" >/dev/null 2>&1
echo 9 >"$t/gpg-fehler"; rc=0
out=$(printf 'j\n\n\n' | l 2>&1) || rc=$?
[[ $rc == 3 && ! -e $t/log && $(wc -l <"$t/gpg.log") == 3 && $(l -n) == $'1. SA\n2. SB' ]]
echo 1 >"$t/gpg-fehler"; rm "$t/gpg.log"
printf 'j\n\n' | l >/dev/null 2>&1
[[ $(<"$t/log") == $'sa\nsb' && $(wc -l <"$t/gpg.log") == 2 ]]
leer; mk ohne; l add "$HOME/ohne.sh" "Ohne" >/dev/null; echo j | l >/dev/null; [[ ! -e $t/gpg.log ]]

# the run is fixed at the yes: a script changed by an earlier one does not run, a later entry waits
leer; mk spaeter; mk neu
printf '#!/usr/bin/env bash\necho "# x" >>"$HOME/spaeter.sh"\nbash %q add "$HOME/neu.sh" Neu\n' "$here/liefern" >"$HOME/frueher.sh"
l add "$HOME/frueher.sh" "Früher" >/dev/null; l add "$HOME/spaeter.sh" "Später" >/dev/null
out=$(echo j | l 2>&1) && exit 1
[[ ! -e $t/log && $out == *"nach deinem Ja geändert"* && $(l -n) == $'1. Später\n2. Neu' ]]

# stdin reaches the script; something it leaves running does not hold up the queue; one run at a time
leer
printf '#!/usr/bin/env bash\nread -r x\necho "$x" >>"%s/log"\nsleep 20 &\necho $! >"%s/pid"\n' "$t" "$t" >"$HOME/fragt.sh"
l add "$HOME/fragt.sh" "Fragt" >/dev/null
start=$SECONDS; printf 'j\nantwort\n' | l >/dev/null
[[ $(<"$t/log") == antwort ]] && ((SECONDS - start < 10))
kill "$(<"$t/pid")" 2>/dev/null || true
(flock 9; out=$(echo j | l) && exit 1; [[ $out == *"läuft schon"* ]]) 9>"$LIEFERN_DIR/lock"

# add: a syntax error is refused, git work in a main checkout only warned about
leer; echo 'if' >"$HOME/kaputt.sh"
l add "$HOME/kaputt.sh" "x" >/dev/null 2>&1 && exit 1
printf 'git merge x\n' >"$HOME/direkt.sh"
[[ $(l add "$HOME/direkt.sh" "x" 2>&1) == *"Haupt-Ordner direkt"*"Eingestellt als Nr. 1"* ]]
leer

# a script that is gone is reported and stays queued
mk vier
l add "$HOME/vier.sh" "Viertes Ding" >/dev/null
rm "$HOME/vier.sh"
out=$(echo j | l 2>&1) && exit 1
[[ $out == *"1. Viertes Ding ("* && $out == *"gibt es nicht mehr"* ]]

# a script outside ~ is left where it is (it may be part of a repo)
mkdir -p "$t/repo"
printf '#!/usr/bin/env bash\ntrue\n' >"$t/repo/tool.sh"
rm "$LIEFERN_DIR"/warten/*
l add "$t/repo/tool.sh" "Repo-Ding" >/dev/null
echo j | l >/dev/null
[[ -e $t/repo/tool.sh && $(l -n | head -1) == "Nichts zu liefern." ]]

# help never runs the queue, even with "j" on stdin; it also creates no queue dir
mk fuenf
l add "$HOME/fuenf.sh" "Fünftes Ding" >/dev/null
rm -f "$t/log"
for h in --hilfe hilfe -h --help; do
  out=$(echo j | l "$h")
  [[ $(head -1 <<<"$out") == "liefern – "* && $out == *"Beispiel: liefern -n"* ]]
done
[[ ! -e $t/log && $(l -n) == "1. Fünftes Ding" ]]
[[ $(echo j | HOME=$t/leer LIEFERN_DIR= l --hilfe | head -1) == "liefern – "* && ! -e $t/leer ]]
echo ok
