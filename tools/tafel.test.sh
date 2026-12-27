#!/usr/bin/env bash
# Test for tools/tafel.py: the rows of the three menus from invented data, what stream mode hides, and the keys in a real fzf in a
# real tmux on a private socket. ss, ip, docker, podman, systemctl and journalctl are stubs. Run: tools/tafel.test.sh
# Its folder stays in the temp folder: nothing is deleted here.
set -euo pipefail
trap 'echo "FAIL at line $LINENO" >&2' ERR
here=$(cd "$(dirname "$0")" && pwd)
t=$(realpath "$(mktemp -d)")
unset TMUX TMUX_PANE FZF_DEFAULT_OPTS FZF_COLUMNS
export HOME=$t/heim XDG_RUNTIME_DIR=$t/lauf XDG_STATE_HOME='' LIEFERN_DIR=$t/schlange TMUX_TMPDIR=$t PATH=$t/stub:$PATH
export GIT_AUTHOR_NAME=x GIT_AUTHOR_EMAIL=x@x GIT_COMMITTER_NAME=x GIT_COMMITTER_EMAIL=x@x GIT_CONFIG_NOSYSTEM=1
kinder=()
ende() { tmux -L innen kill-server 2>/dev/null || true; tmux -L aussen kill-server 2>/dev/null || true; tmux -L zweiter kill-server 2>/dev/null || true; tmux -L niedrig kill-server 2>/dev/null || true; ((${#kinder[@]} == 0)) || kill "${kinder[@]}" 2>/dev/null || true; }
trap ende EXIT
mkdir -p "$HOME/.local/bin" "$HOME/src/sec/live/geheim" "$XDG_RUNTIME_DIR" "$t/stub" "$t/schlange/warten"
tafel() { python3 "$here/tafel.py" "$@"; }
rein() { cut -f2 | sed 's/\x1b\[[0-9;]*m//g'; }
zeig() { tafel _zeilen "$1" "${2:-130}" | rein; }
hat() { grep -E -- "$2" <<<"$1" >/dev/null || { echo "FAIL (line ${BASH_LINENO[0]}): no '$2' in:"; echo "$1"; exit 1; }; }
ohne() { ! grep -E -- "$2" <<<"$1" || { echo "FAIL (line ${BASH_LINENO[0]}): '$2' is there"; exit 1; }; }
stream() { if [[ $1 == an ]]; then : >"$XDG_RUNTIME_DIR/bar-stream-auto"; else rm -f "$XDG_RUNTIME_DIR/bar-stream-auto"; fi; }
stub() { printf '#!/usr/bin/env bash\n%s\n' "$2" >"$t/stub/$1"; chmod +x "$t/stub/$1"; }
v() { tafel _vorschau "$1" "$(tafel _zeilen "$1" 130 | cut -f1 | grep -m1 -- "$2")" | sed 's/\x1b\[[0-9;]*m//g; s/^ //'; }
breit_ok() { # no row wider than asked for
  local m b
  for m in git einsatz rechner; do for b in 42 69 70 130; do
    zeig "$m" "$b" | python3 -c "import sys
for z in sys.stdin:
    assert len(z.rstrip('\n')) <= $b, ('$m', $b, z)"
    # the keys in the footer too: \1 and \2 are colours, \036 a new line
    tafel _zeilen "$m" "$b" | cut -f3 | tr '\036' '\n' | tr -d '\001\002' | python3 -c "import sys
for z in sys.stdin:
    assert $b == 69 or len(z.rstrip('\n')) <= $b, ('$m', $b, z)"
  done; done
}
stub ss 'cat "$HOME/ss" 2>/dev/null'
stub ip 'cat "$HOME/ip" 2>/dev/null || echo "[]"'
stub docker 'exit 1'
stub podman ':'
stub systemctl 'case "$*" in *--user*--failed*) echo "kaputt.service loaded failed failed Test" ;; *show*) echo "Sun 2026-12-27 02:14:07 CET" ;; esac'
stub journalctl 'echo "protokoll: $*"'
: >"$HOME/ss"

# ── git ──
r=$HOME/src/projekt
git init -q -b main "$r"
g() { git -C "$r" "$@"; }
printf 'eins\nzwei\n' >"$r/alt.txt"; mkdir "$r/ein ordner"; echo a >"$r/ein ordner/datei mit leer.txt"; echo b >"$r/weg.txt"
echo .worktrees >"$r/.gitignore"
g add -A; g commit -qm 'Erster (Commit) $(touch boese)'
g update-ref refs/remotes/origin/main HEAD
g worktree add -q -b neben "$r/.worktrees/neben"
export TAFEL_ORDNER=$r
z=$(zeig git); hat "$z" '^DATEI +nichts geändert'; hat "$z" '^REPO +projekt · Zweig main · ↑0 ↓0 gegen origin/main · 0 geändert · 0 neu'
hat "$z" '^LIEFERN nichts wartet'
hat "$z" '^ZWEIG +● main .*sauber.*hier'; hat "$z" '^ZWEIG +○ neben +\.worktrees/neben +sauber'
printf 'eins\nZWEI\ndrei\n' >"$r/alt.txt"; echo c >>"$r/ein ordner/datei mit leer.txt"; rm "$r/weg.txt"; echo neu >"$r/neu.txt"; g add neu.txt
echo x >"$r/"$'b\033[31mse\nzeile;$(x)'
printf '/x/bandit-nix-eins.sh\nSatz\n' >"$t/schlange/warten/1.eintrag"
z=$(zeig git)
hat "$z" '^DATEI +M +alt\.txt +\+2 +−1 +gerade eben'; hat "$z" '^DATEI +M +ein ordner/datei mit leer\.txt +\+1'; hat "$z" '^DATEI +D +weg\.txt +−1 +weg'
hat "$z" '^DATEI +A +neu\.txt +\+1'; hat "$z" '^DATEI +\?\? +b\?\[31mse\?zeile;\$\(x\)'; hat "$z" 'main · ↑0 ↓0 .*3 geändert · 2 neu'
hat "$z" '^ZWEIG +● main +.*5 geändert'; hat "$z" '^LIEFERN 1 wartet auf dich: +bandit-nix-eins'; hat "$z" '^LOG +[0-9a-f]{7,}  Erster \(Commit\)'
z=$(zeig git 42); hat "$z" '^DATEI +M +…?.*leer\.txt +\+1'; hat "$z" '^ +G Git +E +R'
hat "$(v git datei:alt | sed -n 1p)" '^@@ '; hat "$(v git datei:alt)" '^\+ZWEI'; hat "$(v git datei:ein)" '^\+c'; hat "$(v git datei:neu)" '^\+neu'; hat "$(v git datei:b)" '^\+x'
hat "$(v git log:)" 'alt\.txt'; hat "$(v git zweig:)" '^## '; z=$(v git repo); hat "$z" 'alt\.txt'; hat "$z" 'Datei(en)? · [0-9]+ (Zeilen neu|weg)'; ohne "$z" 'changed'
[[ ! -e $r/boese && ! -e boese ]]
# a new commit is "ahead"; the same one, only signed again for the delivery, no longer is
echo d >"$r/.worktrees/neben/d"; git -C "$r/.worktrees/neben" add d; git -C "$r/.worktrees/neben" commit -qm Zwei
hat "$(zeig git)" '^ZWEIG +○ neben .*↑1'
c=$(GIT_COMMITTER_NAME=andere g commit-tree -p origin/main -m Zwei "$(g rev-parse 'neben^{tree}')"); g update-ref refs/remotes/origin/main "$c"
z=$(zeig git); ohne "$(grep neben <<<"$z")" '↑'; hat "$z" '^REPO .*↑0 ↓1'
# more than twelve files
for i in {10..30}; do echo x >"$r/viele$i"; done
hat "$(zeig git)" '^DATEI +… und [0-9]+ weitere'
rm "$r"/viele*
[[ $(zeig git | grep -c '^DATEI') == 5 ]]
# no commit yet, no git folder
git init -q "$t/leer"; hat "$(TAFEL_ORDNER=$t/leer zeig git)" 'noch kein Commit'
z=$(TAFEL_ORDNER=$t zeig git); hat "$z" 'Hier ist kein Git-Ordner'; hat "$z" '^LIEFERN 1 wartet'
# stream: a folder of an engagement is one row, also through a link; any other stays as it is
mkdir -p "$HOME/pentest/acme-labor" "$HOME/pentestfoo"; git init -q -b ziel-acme "$HOME/pentest/acme-labor"; ln -s "$HOME/pentest/acme-labor" "$HOME/link"
git init -q -b offen "$HOME/pentestfoo"
hat "$(TAFEL_ORDNER=$HOME/pentest/acme-labor zeig git)" 'ziel-acme'
stream an
for o in "$HOME/pentest/acme-labor" "$HOME/link" "$HOME/src/sec"; do
  z=$(TAFEL_ORDNER=$o tafel _zeilen git 130; TAFEL_ORDNER=$o tafel _vorschau git repo); hat "$z" 'Im Stream verborgen \(Ordner unter ~/(pentest|src/sec)\)'; hat "$z" STREAM; ohne "$z" 'acme|ziel'
done
hat "$(TAFEL_ORDNER=$HOME/pentestfoo zeig git)" offen; hat "$(zeig git)" 'alt\.txt'
g worktree add -q -b acme-zweig "$HOME/pentest/baum"; ohne "$(tafel _zeilen git 130; tafel _vorschau git zweige)" acme-zweig; stream aus; hat "$(zeig git)" acme-zweig
g worktree remove "$HOME/pentest/baum"

# ── einsatz ──
s=$HOME/src/sec/.pentest-session; e=$HOME/pentest/acme-labor
export TAFEL_ORDNER=$e
mkdir -p "$e"/{discovery,enum,loot,hosts/web01,hosts/db01}; touch "$e"/{STATE.md,scope.md,enum/a,enum/b}; echo 'geheimnis-im-loot' >"$e/loot/hash"
echo geheim >"$HOME/src/sec/live/geheim/datei"
echo '[{"ifname":"lo","addr_info":[{"local":"127.0.0.1"}]},{"ifname":"wlp1s0","addr_info":[{"local":"203.0.113.135"}]},{"ifname":"docker0","addr_info":[{"local":"172.17.0.1"}]},{"ifname":"tun0","addr_info":[{"local":"198.51.100.7"}]}]' >"$HOME/ip"
ziel() { printf 'version=1\nengagement=acme-labor\ntarget=%s\nlport=9001\r\n' "$1" >"$s"; }
cat >"$HOME/src/scope.md" <<'X'
# Scope
## Freigegeben
| Name | Host / IP | Grund | Zeitraum | Erlaubte Tests |
| ---- | --------- | ----- | -------- | -------------- |
| acme-labor | 192.0.2.40, web01.acme.test, `10.9.0.0/24` | eigenes Labor (acme-labor, web01.acme.test, Kundin Muster) | unbefristet | Scan, Web auf 192.0.2.40 Port 8443, acme-labor, Ansprechpartner Kundin Muster |
| router | 192.0.2.1 | eigen | unbefristet | Scan |
## Automatisch aufgenommen
| Name | IP | MAC | Quelle | Datum | Stufe |
| ---- | --- | --- | ------ | ----- | ----- |
| ? | 192.0.2.60 | | auto | 2026-12-20 | A |
| ? | 192.0.2.61 | | auto | 2026-12-20 | MISA |
## Tabu
| Ziel | Warum |
| ---- | ----- |
| Router 192.0.2.1 | eng |
| Fremd 192.0.2.99 | fremd |
| Jeder Host in 192.0.2.0/24, der oben nicht steht | fremd |
## Kritische Infrastruktur
- `*krankenhaus*`
## Misa
- ? 192.0.2.45 # aa Hinweis
- 192.0.2.46 # bb Gerät
X
while IFS='|' read -r wer soll; do
  ziel "$wer"; hat "$(zeig einsatz)" "^SCOPE +$soll"
done <<'X'
192.0.2.40|✓ steht in scope.md erlaubt: Scan, Web
10.9.0.77|✓ steht in scope.md
web01.acme.test|✓ steht in scope.md
192.0.2.4|✗ der Name steht in scope.md, diese Adresse nicht: nichts senden
192.0.2.60|✓ automatisch aufgenommen · Stufe A
192.0.2.61|✗ Tabu: nichts senden
192.0.2.99|✗ Tabu: nichts senden
192.0.2.1|▲ steht bei Freigegeben und bei Tabu
192.0.2.45|▲ Besitzer offen
192.0.2.46|✗ Tabu: nichts senden
www.krankenhaus-x.test|✗ Tabu: nichts senden
X
printf 'target=192.0.2.77\n' >"$s"; hat "$(zeig einsatz)" '^SCOPE +✗ steht nicht in scope.md: nichts senden'
ziel 192.0.2.40
# a listener and a file server of the owner, in the folder of the engagement; their data comes from the real /proc
(cd "$e" && exec -a nc python3 -c 'import time; time.sleep(300)') & p1=$!
(cd "$e" && exec python3 -c 'import time; time.sleep(300)' http.server) & p2=$!
(cd / && exec -a andere python3 -c 'import time; time.sleep(300)') & p3=$!
(cd "$r" && exec -a /x/nix python3 -c 'import time; time.sleep(300)' build .#x) & p4=$!
(cd "$r" && exec -a andere python3 -c 'import time; time.sleep(300)' -L 8081:192.0.2.77:80) & p5=$!
kinder+=("$p1" "$p2" "$p3" "$p4" "$p5")
sleep 1
cat >"$HOME/ss" <<X
LISTEN 0 1 0.0.0.0:4455 0.0.0.0:* users:(("nc",pid=$p1,fd=3))
LISTEN 0 1 0.0.0.0:1080 0.0.0.0:* users:(("python3",pid=$p2,fd=3))
LISTEN 0 1 127.0.0.1:3000 0.0.0.0:* users:(("andere",pid=$p3,fd=3))
LISTEN 0 1 [::1]:3000 [::]:* users:(("andere",pid=$p3,fd=4))
LISTEN 0 1 127.0.0.1:8081 0.0.0.0:* users:(("andere",pid=$p5,fd=3))
LISTEN 0 1 127.0.0.53%lo:53 0.0.0.0:*
X
z=$(zeig einsatz)
hat "$z" '^ZIEL +acme-labor +192\.0\.2\.40 +gesetzt gerade eben'; hat "$z" '^VPN +● tun0 +198\.51\.100\.7'
[[ $(grep '^LHOST' <<<"$z" | awk '{print $2}' | paste -sd' ') == 'tun0 wlp1s0' ]]
[[ $(grep '^HORCHT' <<<"$z" | awk '{print $2}' | paste -sd' ') == ':4455 :1080' ]]
hat "$z" '^ORDNER +~/pentest/acme-labor +STATE\.md da · scope\.md da'; hat "$z" '^INHALT +discovery 0 · enum 2 · loot 1 '; hat "$z" '^HOSTS +2 Ordner: db01 · web01'
hat "$z" '^VAR +export RHOST=192\.0\.2\.40 LHOST=198\.51\.100\.7 LPORT=4455'; ohne "$z" 'geheim'
hat "$(v einsatz lhost)" 'LHOST = deine eigene Adresse'; hat "$(v einsatz ziel)" '^\| acme-labor \|'
# stream: nothing of it in the whole output, neither rows nor keys, footers, previews
stream an
geheim='192\.0\.2|198\.51|203\.0\.113|10\.9\.0|acme|web01|db01|4455|1080|8443|9001|geheim|Muster'
for b in 42 69 70 130 200; do
  z=$(tafel _zeilen einsatz "$b"); ohne "$z" "$geheim"; hat "$z" STREAM
done
for k in $(cut -f1 <<<"$z"); do ohne "$(tafel _vorschau einsatz "$k"; tafel _enter einsatz "$k")" "$geheim|execute|become"; done
z=$(zeig einsatz); hat "$z" '^HORCHT +2 Ports offen, im Stream verborgen'; hat "$z" '^SCOPE +✓ steht in scope.md erlaubt: Scan, Web$'; hat "$z" '^HOSTS +2 Ordner'
stream aus
# folder: the pane's, the target's, never sec/live; without a target the rest stays useful; without scope.md nothing is allowed
mkdir -p "$HOME/src/sec/engagements/acme-labor"
hat "$(TAFEL_ORDNER=$r zeig einsatz)" '^ORDNER +~/src/sec/engagements/acme-labor'
z=$(TAFEL_ORDNER=$HOME/src/sec/live/geheim zeig einsatz); ohne "$z" '^(ORDNER|INHALT|HOSTS|STATE)|geheim'
rm "$s"; z=$(zeig einsatz); hat "$z" '^ZIEL +keins gesetzt · setzen mit: pt target'; hat "$z" '^VPN +● tun0'
ziel 192.0.2.40; mv "$HOME/src/scope.md" "$t/scope.weg"; hat "$(zeig einsatz)" '^SCOPE +✗ scope.md nicht gefunden: nichts senden'; mv "$t/scope.weg" "$HOME/src/scope.md"

# a file name that is not UTF-8
o=$HOME/src/alt; git init -q -b main "$o"; n=$(printf 'f\xfc.txt'); echo eins >"$o/$n"; git -C "$o" add -A; git -C "$o" commit -qm x; printf 'gr\xfcn\n' >"$o/$n"
z=$(TAFEL_ORDNER=$o tafel _zeilen git 130); k=$(cut -f1 <<<"$z" | grep -m1 ^datei:); hat "$(rein <<<"$z")" '^DATEI +M +f\?\.txt'
TAFEL_ORDNER=$o tafel _vorschau git "$k" | grep -a -- '-eins' >/dev/null || { echo "FAIL: no change shown for a name that is not UTF-8"; exit 1; }
stub wl-copy 'cat >"$HOME/kopie"'; TAFEL_ORDNER=$o tafel _kopieren git "$k" >/dev/null; [[ $(<"$HOME/kopie") == "$o/$n" ]] || { echo "FAIL: y copies another name"; exit 1; }

# ── rechner ──
stub docker 'printf "suche\tUp 3 hours\t127.0.0.1:8888->8080/tcp\tsearxng:1\t%s\nlabor\tUp 1 hour\t0.0.0.0:7777->80/tcp\tvuln:1\t%s\n" "$HOME/src/projekt" "$HOME/pentest/acme-labor"'
printf 'LISTEN 0 1 %s 0.0.0.0:*\n' 127.0.0.1:8888 0.0.0.0:7777 >>"$HOME/ss"
z=$(zeig rechner)
hat "$z" "^PORT +:4455 +0\.0\.0\.0 +nc \($p1\) +~/pentest/acme-labor +seit"; hat "$z" "^PORT +:3000 +127\.0\.0\.1 +andere"; [[ $(grep -c ':3000' <<<"$z") == 1 ]]
hat "$z" '^PORT +:8888 +127\.0\.0\.1 +Container +→ suche'; hat "$z" '^PORT +:53 .*gehört dem System'
hat "$z" '^BAU +● nix .*build \.#x.*läuft unter 1 min · pid'
hat "$z" '^DOCKER +● suche +Up 3 hours +127\.0\.0\.1:8888 → 8080'; hat "$z" '^PODMAN +○ kein Container läuft'
hat "$z" '^DIENST +✗ kaputt\.service +deine Dienste +fehlgeschlagen seit 2026-12-27 02:14'; hat "$z" '^DIENST +✓ System +0 fehlgeschlagen'; hat "$z" '^LAST +CPU: .* RAM: '
hat "$(v rechner dienst:eigen:)" 'protokoll: --user -u kaputt\.service -n 8'; hat "$(v rechner port:4455)" "pid $p1"
hat "$(tafel _vorschau rechner "port:8081:$p5")" '192\.0\.2\.77'
stream an
z=$(tafel _zeilen rechner 130; tafel _vorschau rechner "port:8081:$p5"; tafel _vorschau rechner "bau:$p4"); ohne "$z" '192\.0\.2\.77|build|\.#x'; hat "$z" ':8081'; hat "$z" 'BAU.*nix'
z=$(tafel _zeilen rechner 130); ohne "$z" '4455|1080|7777|acme|labor|pentest/'; hat "$z" 'STREAM'; hat "$z" ':3000'; hat "$z" ':8888'; hat "$z" '4 weitere verborgen'; hat "$z" 'DOCKER.*1 verborgen'
ohne "$(tafel _vorschau rechner "port:4455:$p1"; tafel _vorschau rechner docker:labor)" 'sleep|acme|vuln'
stream aus
# a window of half the screen: nothing is cut in the middle, what does not fit goes as a whole
for b in 72 85 95 110 122; do for m in git einsatz rechner; do
  z=$(zeig $m $b); ohne "$z" '^(Einsatz|PORT =|REPO|ZWEIG|ZIEL|LHOST|HORCHT|INHALT|LAST|BAU|DIENST|~/src/projekt).*…$'
done; done
hat "$(zeig git 85)" '^ZWEIG .*hier$'
stub docker 'exit 1'; hat "$(zeig rechner)" '^DOCKER +nicht erreichbar'
breit_ok

# ── the keys, in a popup of a real tmux ──
{ echo "#!$(command -v python3)"; cat "$here/tafel.py"; } >"$HOME/.local/bin/tafel"; chmod +x "$HOME/.local/bin/tafel"
printf '#!/usr/bin/env bash\necho "arbeit $*" >>"$HOME/log"\n' >"$HOME/.local/bin/arbeit"; chmod +x "$HOME/.local/bin/arbeit"
unset TAFEL_ORDNER
i_() { tmux -L innen "$@"; }
a_() { tmux -L aussen "$@"; }
sieht() { local i; for ((i = 0; i < 100; i++)); do ! a_ capture-pane -p | grep -E -- "$1" >/dev/null || return 0; sleep 0.1; done; echo "FAIL (line ${BASH_LINENO[0]}): '$1' not on screen:"; a_ capture-pane -p; exit 1; }
wartet() { local i; for ((i = 0; i < 60; i++)); do ! eval "$1" || return 0; sleep 0.1; done; echo "FAIL (line ${BASH_LINENO[0]}): $1"; a_ capture-pane -p; exit 1; }
taste() { sleep 0.3; a_ send-keys "$@"; }
printf 'set -g set-clipboard on\nset -as terminal-features ",*:clipboard"\n' >"$t/conf"
for m in g:git e:einsatz r:rechner; do echo "bind -n M-${m%%:*} display-popup -E -w 90% -h 80% '~/.local/bin/tafel ${m#*:}'" >>"$t/innen.conf"; done
cat "$t/conf" >>"$t/innen.conf"
i_ -f "$t/innen.conf" new-session -d -s eins -c "$r" 'exec sleep 300'
a_ -f "$t/conf" new-session -d -x 150 -y 45 "env -u TMUX tmux -L innen attach -t eins"
wartet '[[ -n $(i_ list-clients) ]]'
# a second terminal on another session, used after the menu was opened: the menu stays with its own
git init -q -b main "$HOME/src/anderes"
i_ new-session -d -s zwei -c "$HOME/src/anderes" 'exec cat'
tmux -L zweiter -f "$t/conf" new-session -d -x 100 -y 30 "env -u TMUX tmux -L innen attach -t zwei"
wartet '[[ $(i_ list-clients | wc -l) == 2 ]]'
taste M-g; sieht 'REPO +projekt'; sleep 1.1; tmux -L zweiter send-keys -l x; sleep 0.3; [[ $(i_ display-message -p '#{session_name}') == zwei ]]
echo neu >"$r/nachher.txt"; sieht 'nachher\.txt'; sieht 'REPO +projekt'; mv "$r/nachher.txt" "$t/nachher.txt"; taste Escape; wartet '! a_ capture-pane -p | grep REPO >/dev/null'
# a folder whose name looks like a tmux format
mkdir -p "$HOME/src/C#Demo" "$HOME/src/x#{b}"
i_ new-window -d -t eins: "$HOME/.local/bin/tafel _los git 'zweig:$HOME/src/C%23Demo'; $HOME/.local/bin/tafel _los git 'zweig:$HOME/src/x%23%7Bb%7D'"
wartet '[[ $(i_ list-windows -t eins -F "#{pane_current_path}" | grep -cE "src/(C#Demo|x#\{b\})$") == 2 ]]'
i_ select-window -t eins:0; i_ kill-window -a -t eins:0; tmux -L zweiter kill-server
taste M-g; sieht 'S Sitzungen +A Claude +G Git +E Einsatz +R Rechner .*Alt\+Buchstabe'; sieht 'REPO +projekt'; sieht 'Enter alles Geänderte zeigen · y Zweig-Name kopieren'
# y: the terminal around it gets the value, and the footer says so
taste y; sieht 'Kopiert: main'; wartet '[[ $(a_ show-buffer 2>/dev/null) == main ]]'
taste Down; sieht 'Enter Änderung zeigen · y Pfad kopieren'
# search: letters are text there, Esc goes back to the list
taste /; sieht 'Suche>'; taste -l alty; sieht 'Suche> alty'; taste Escape; sieht 'd alles Geänderte zeigen'; sieht LIEFERN
taste /; taste -l alt.txt; sieht '@@ -1,2'; taste Enter; sieht 'diff --git a/alt.txt'; taste q; sieht 'Suche> alt'; taste Escape; sieht LIEFERN
# the list follows what happens in the folder
echo spaet >"$r/spaeter.txt"; sieht 'spaeter\.txt'; rm "$r/spaeter.txt"; wartet '! a_ capture-pane -p | grep spaeter >/dev/null'
# Alt and a letter changes the menu, S and A go to arbeit
taste M-e; sieht 'ZIEL +acme-labor'; taste M-r; sieht 'PORT +:'; taste M-g; sieht 'REPO +projekt'
taste M-a; wartet 'grep -qx "arbeit wahl --claude" "$HOME/log" 2>/dev/null'; taste M-g; sieht 'REPO +projekt'; taste M-s; wartet 'grep -qx "arbeit wahl" "$HOME/log"'
# stream begins while the menu is open: the values go within seconds, y still copies and does not show it
taste M-e; sieht '192\.0\.2\.40'; stream an; wartet '! a_ capture-pane -p | grep -E "192\.0\.2|acme" >/dev/null'; sieht STREAM
taste y; sieht 'Kopiert, ohne den Wert zu zeigen'; wartet '[[ $(a_ show-buffer) == 192.0.2.40 ]]'; ohne "$(a_ capture-pane -p)" "$geheim"
stream aus; sieht 'ZIEL +acme-labor'
taste /; sieht 'Suche>'; taste -l 192; sieht '192\.0\.2\.40'; stream an; wartet '! a_ capture-pane -p | grep -E "192\.0\.2|acme" >/dev/null'; stream aus; taste Escape; sieht 'ZIEL +acme-labor'
taste Escape; wartet '! a_ capture-pane -p | grep ZIEL >/dev/null'
# Enter on a branch opens a window in its folder and closes the menu
taste M-g; sieht 'REPO +projekt'; taste /; taste -l .worktrees/neben; sieht 'Suche> .worktrees/neben'; sleep 0.5; taste Enter
wartet '[[ $(i_ list-windows -t eins -F "#{pane_current_path}" | paste -sd" ") == *"$r/.worktrees/neben"* ]]'
taste M-r; sieht 'DIENST +✗ kaputt'; taste /; taste -l kaputt; sieht 'Suche> kaputt'; sleep 0.5; taste Enter; sieht 'protokoll: --user -u kaputt\.service -n 60'; taste q; taste Escape; taste Escape
# a low window shows rows, not a preview
for m in git einsatz rechner; do tmux -L niedrig -f "$t/conf" new-session -d -s $m -c "$r" -x 90 -y 11 "$HOME/.local/bin/tafel $m"; done
for m in "git REPO|DATEI|ZWEIG" "einsatz ZIEL|HORCHT" "rechner PORT|DIENST"; do
  for z in "${m#* }" 'Esc zu'; do
    for ((i = 0; i < 100; i++)); do ! tmux -L niedrig capture-pane -p -t "${m%% *}" | grep -E "$z" >/dev/null || break; sleep 0.1; done
    ((i < 100)) || { echo "FAIL: no '$z' in the low window:"; tmux -L niedrig capture-pane -p -t "${m%% *}"; exit 1; }
  done
done
tmux -L niedrig kill-server
# nothing left behind
wartet '! ls "$XDG_RUNTIME_DIR"/tafel.* >/dev/null 2>&1'
[[ $(tafel --hilfe) == 'tafel – '*Beispiel:* ]]
if tafel quatsch 2>/dev/null; then echo "FAIL: an unknown word is accepted"; exit 1; fi
echo "tafel: all tests passed"
