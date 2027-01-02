#!/usr/bin/env bash
# Test for tools/liefern with fake scripts in a temp dir. Run: tools/liefern.test.sh
set -euo pipefail
trap 'echo "FAIL at line $LINENO" >&2' ERR
here=$(cd "$(dirname "$0")" && pwd)
t=$(mktemp -d)
trap 'rm -rf "$t"' EXIT
export HOME=$t/home LIEFERN_DIR=$t/q
unset HYPRLAND_INSTANCE_SIGNATURE WAYLAND_DISPLAY LIEFERN_FENSTER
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

# twice in the same minute: both scripts and both entries stay
printf '#!/bin/sh\n[ "$1" = +%%F-%%H%%M ] && { echo 2030-01-01-1200; exit; }\nexec %s "$@"\n' "$(command -v date)" >"$t/bin/date"; chmod +x "$t/bin/date"
for k in 1 2 3; do mk doppelt; echo "# $k" >>"$HOME/doppelt.sh"; l add "$HOME/doppelt.sh" "Doppelt" >/dev/null; echo j | l >/dev/null; done
rm "$t/bin/date"
[[ $(cat "$LIEFERN_DIR"/fertig/2030-01-01-1200-*doppelt.sh | grep -c '^# [123]$') == 3 ]]
[[ $(compgen -G "$LIEFERN_DIR/fertig/2030-01-01-1200-*doppelt.sh.eintrag" | wc -l) == 3 ]]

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

# many sessions add at once: nothing gets lost
leer; pids=()
for k in {1..20}; do mk "p$k"; l add "$HOME/p$k.sh" "P$k" >/dev/null & pids+=($!); done
for k in "${pids[@]}"; do wait "$k"; done
[[ $(l -n | wc -l) == 20 ]]

# a git command that signs by config (no -S) unlocks too, also in a big script
leer
{ printf '#!/usr/bin/env bash\n: git -C x cherry-pick y\n'; for k in {1..4000}; do echo ": Zeile $k ............................................"; done; } >"$HOME/gross.sh"
l add "$HOME/gross.sh" "Gross" >/dev/null; echo j | l >/dev/null; [[ -s $t/gpg.log ]]

# a line added to a script while it runs does not run
leer
printf '#!/usr/bin/env bash\necho "echo NEU >>%s/log" >>"$HOME/waechst.sh"\nsleep 0.2\necho alt >>"%s/log"\n' "$t" "$t" >"$HOME/waechst.sh"
l add "$HOME/waechst.sh" "Waechst" >/dev/null; echo j | l >/dev/null; [[ $(<"$t/log") == alt ]]

# schau: a key longer than the shown end and a secret in a note stay hidden
leer
cat >"$HOME/leck.sh" <<'EOF'
#!/usr/bin/env bash
echo "-----BEGIN TEST PRIVATE KEY-----"
for k in {1..50}; do echo "SCHLUESSELZEILE$k"; done
echo "-----END TEST PRIVATE KEY-----"
for k in {1..20}; do echo "danach $k"; done
echo "token=geheim456" >>"$LIEFERN_NOTIZ"
exit 1
EOF
l add "$HOME/leck.sh" "Leck" >/dev/null; echo j | l >/dev/null 2>&1 && exit 1
out=$(l schau); [[ $out == *"danach 20"*"Hinweis: token="* && $out != *SCHLUESSELZEILE* && $out != *geheim456* ]]

# an entry file that vanishes meanwhile does not stop the rest
leer; mk ybleibt
printf '#!/usr/bin/env bash\nrm "$LIEFERN_DIR"/warten/*\n' >"$HOME/xweg.sh"
l add "$HOME/xweg.sh" "Weg" >/dev/null; l add "$HOME/ybleibt.sh" "Bleibt" >/dev/null
out=$(echo j | l 2>&1); [[ $(<"$t/log") == ybleibt && $out == *"Alles geliefert (2)"*"nicht wegräumen"* ]]

# Ctrl-C in a real terminal ends the run, even when the program turns it into exit 1; schau names it.
# A password typed at the terminal reaches the script and not the log.
for ende in 'exit 1' 'true'; do
leer; mk zdanach
cat >"$HOME/faengt.sh" <<'EOF'
#!/usr/bin/env bash
read -r -s -p "Passwort: " p </dev/tty
echo "Laenge ${#p}"
python3 -c 'import signal, sys, time
signal.signal(signal.SIGINT, lambda *a: sys.exit(1))
print("BEREIT", flush=True); time.sleep(20)'
EOF
echo "$ende" >>"$HOME/faengt.sh"
l add "$HOME/faengt.sh" "Faengt" >/dev/null; l add "$HOME/zdanach.sh" "Danach" >/dev/null
cat >"$t/terminal.py" <<'EOF'
import os, pty, select, signal, sys, time
pid, fd = pty.fork()
if pid == 0:
    signal.signal(signal.SIGINT, signal.SIG_DFL)  # started with & the shell has switched Ctrl-C off
    os.execvp("bash", ["bash", sys.argv[1]])
out = b""
schritte = [(b"[j/N]", b"j\n"), (b"Passwort:", b"geheim789\n"), (b"BEREIT", b"\x03"), (b"Enter schlie", b"\n")]
ende = time.time() + 15
while time.time() < ende:
    if select.select([fd], [], [], 0.2)[0]:
        try:
            neu = os.read(fd, 4096)
        except OSError:
            break
        if not neu:
            break
        out += neu
    if schritte and schritte[0][0] in out:
        os.write(fd, schritte.pop(0)[1])
sys.stdout.buffer.write(out)
sys.exit(0 if not schritte and os.waitstatus_to_exitcode(os.waitpid(pid, 0)[1]) == 1 else 1)
EOF
out=$(python3 "$t/terminal.py" "$here/liefern")
[[ $out == *"Laenge 9"*"von dir abgebrochen"*"Abgebrochen."* && ! -e $t/log && $(l -n | wc -l) == 2 ]]
out=$(l schau); [[ $out == *"1. abgebrochen"*"BEREIT"* && $out != *geheim789* ]]
done

# Ctrl-C after the script is through (something it left running still holds the output): it counts, the next one waits
leer
printf '#!/usr/bin/env bash\nread -r -p "Passwort: " _\n(sleep 0.5; echo BEREIT; sleep 5) &\n' >"$HOME/faengt.sh"
l add "$HOME/faengt.sh" "Faengt" >/dev/null; l add "$HOME/zdanach.sh" "Danach" >/dev/null
out=$(python3 "$t/terminal.py" "$here/liefern")
[[ $out == *"Abgebrochen."*"1 von 2"* && ! -e $t/log && $(l -n) == "1. Danach" ]]

# in a terminal: asks before every next one; exit 20 can be tried again at once; n leaves the rest in the queue
cat >"$t/dialog.py" <<'EOF'
import os, pty, select, sys, time
pid, fd = pty.fork()
if pid == 0:
    os.execvp("bash", ["bash", sys.argv[1]])
out, ab, ende = b"", 0, time.time() + float(os.environ.get("DAUER", 15))
schritte = [(a.encode(), b"\x03" if b == "STRG-C" else b.encode() + b"\n") for a, b in (x.rsplit("=", 1) for x in sys.argv[2:])]
while time.time() < ende:
    if select.select([fd], [], [], 0.2)[0]:
        try:
            neu = os.read(fd, 4096)
        except OSError:
            break
        out += neu
    if schritte and (k := out.find(schritte[0][0], ab)) >= 0:
        ab = k + len(schritte[0][0])
        os.write(fd, schritte.pop(0)[1])
sys.stdout.buffer.write(out)
sys.exit(1 if schritte else os.waitstatus_to_exitcode(os.waitpid(pid, 0)[1]))
EOF
d() { python3 "$t/dialog.py" "$here/liefern" "$@"; }
leer; mk eins; mk drei
printf '#!/usr/bin/env bash\necho "Browser ist offen"; echo Notiz >>"$LIEFERN_NOTIZ"\n[[ -e %q ]] || { : >%q; exit 20; }\necho zwei >>%q\n' "$t/zu" "$t/zu" "$t/log" >"$HOME/zwei.sh"
for x in eins zwei drei; do l add "$HOME/$x.sh" "Ding $x. Mehr dazu" >/dev/null; done
out=$(d 'Nr. 1 anfangen?=j' 'Weiter mit Nr. 2 von 3: Ding zwei?=' 'nochmal versuchen=' 'Weiter mit Nr. 3 von 3: Ding drei?=n' 'Enter schlie=')
[[ $(<"$t/log") == $'eins\nzwei' && $out == *"Angehalten."*"2 von 3"* && $(grep -c Hinweis <<<"$out") == 1 && $(l -n) == "1. Ding drei. Mehr dazu" ]]
# not now: stays queued, the next one is asked for
leer; mk eins; printf '#!/usr/bin/env bash\nexit 20\n' >"$HOME/zwei.sh"
for x in zwei eins; do l add "$HOME/$x.sh" "Ding $x" >/dev/null; done
out=$(d 'anfangen?=j' 'nochmal versuchen=n' 'Weiter mit Nr. 2=' 'Enter schlie=')
[[ $(<"$t/log") == eins && $(l -n) == "1. Ding zwei" ]]

# Ctrl-C at these two questions stops, the rest stays queued
for erste in 0 20; do
  leer; printf '#!/usr/bin/env bash\nexit %s\n' "$erste" >"$HOME/eins.sh"; mk zwei
  for x in eins zwei; do l add "$HOME/$x.sh" "Ding $x" >/dev/null; done
  out=$(d 'anfangen?=j' 'Enter ==STRG-C' 'Enter schlie=')
  [[ ! -e $t/log && $out == *"Angehalten."* && $(l -n | wc -l) == $((erste ? 2 : 1)) ]]
done

# an Enter pressed while a script still runs answers no later question
leer; mk zwei; printf '#!/usr/bin/env bash\necho laeuft; sleep 0.7\n' >"$HOME/eins.sh"
for x in eins zwei; do l add "$HOME/$x.sh" "Ding $x" >/dev/null; done
out=$(d 'anfangen?=j' 'laeuft=' 'Weiter mit Nr. 2=n' 'Enter schlie=')
[[ ! -e $t/log && $out == *"Angehalten."* && $(l -n) == "1. Ding zwei" ]]
# trying again starts only what the owner said yes to: this script runs from its own path and has changed
leer; printf '#!/usr/bin/env bash\necho lauf >>%q\necho "# neu" >>"$0"\nexit 20\n' "$t/log" >"$HOME/eins.sh"
l add "$HOME/eins.sh" "Ding eins" >/dev/null
out=$(d 'Liefern?=j' 'nochmal versuchen=' 'Enter schlie=') && exit 1
[[ $(<"$t/log") == lauf && $out == *"nach deinem Ja geändert"* && $(l -n) == "1. Ding eins" ]]
# the window that only shows the result holds no lock
leer; mk eins; l add "$HOME/eins.sh" "Ding eins" >/dev/null
DAUER=3 LIEFERN_FENSTER=1 d 'Liefern?=j' 'kommt nie=' >"$t/fenster" & fenster=$!
for _ in {1..25}; do [[ ! -e $t/log ]] || break; sleep 0.1; done
sleep 0.8
kill -0 "$fenster" && flock -n "$LIEFERN_DIR/lock" true
wait "$fenster" && exit 1
grep -q 'Enter schlie' "$t/fenster"
# the window is closed at the question after "not now": that is no broken-off run
leer; printf '#!/usr/bin/env bash\nexit 20\n' >"$HOME/eins.sh"; l add "$HOME/eins.sh" "Ding eins" >/dev/null
DAUER=1.5 d 'Liefern?=j' 'kommt nie=' >/dev/null && exit 1
[[ $(tail -n 1 "$LIEFERN_DIR/laeufe/letzter/stand.tsv" | cut -f2) == verschoben ]]

# on the desktop: a window of its own, once; an empty queue opens none
leer; mk zwei; l add "$HOME/zwei.sh" "Ding zwei" >/dev/null
printf '#!/usr/bin/env bash\necho "$LIEFERN_FENSTER $*" >>"$T/kitty.log"\n' >"$t/bin/kitty"; chmod +x "$t/bin/kitty"
python3 -c 'import socket, sys; socket.socket(socket.AF_UNIX).bind(sys.argv[1])' "$t/wl"
w() { HYPRLAND_INSTANCE_SIGNATURE=x XDG_RUNTIME_DIR=$t WAYLAND_DISPLAY=wl d "$@"; }
out=$(w); for _ in {1..30}; do [[ ! -e $t/kitty.log ]] || break; sleep 0.1; done
[[ $out == *"im kleinen Fenster"* && $(<"$t/kitty.log") == "1 --class liefern --title liefern "*"/liefern" && $(l -n) == "1. Ding zwei" ]]
rm "$t/kitty.log"; out=$(LIEFERN_FENSTER=1 w 'Liefern?=n'); [[ $out == *"Nichts geliefert."* && ! -e $t/kitty.log ]]
leer; out=$(w); [[ $out == *"Nichts zu liefern."* && ! -e $t/kitty.log ]]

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
