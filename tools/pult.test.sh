#!/usr/bin/env bash
# Test for tools/pult.py with fake bm/idee/mc/liefern/wt on PATH (no memory, no lab). Run: tools/pult.test.sh
set -euo pipefail
trap 'echo "FAIL at line $LINENO" >&2' ERR
here=$(cd "$(dirname "$0")" && pwd)
t=$(realpath "$(mktemp -d)")
trap 'rm -rf "$t"' EXIT
mkdir -p "$t/bin"
# Every fake logs its name + args to $t/log. bm serves $t/lagebild.md, $t/note.md; exits 1 when $t/bm-down exists.
for f in idee mc liefern wt; do
  printf '#!%s\necho "%s $*" >>%q\n' "$BASH" "$f" "$t/log" >"$t/bin/$f"
done
cat >"$t/bin/bm" <<EOF
#!$BASH
echo "bm \$*" >>"$t/log"
[[ \$1 == --store ]] && shift 2
[[ \$1 == read && \$2 == projects/* && -e "$t/no-note" ]] && { echo "NOT_FOUND: No note"; exit 1; }
[[ -e "$t/bm-down" ]] && { echo "connection refused" >&2; exit 1; }
case "\$1 \$2" in
  "read lagebild") cat "$t/lagebild.md" ;;
  "read projects/"*) cat "$t/note.md" ;;
  "call bm_edit") echo "Edited" ;;
esac
EOF
chmod +x "$t"/bin/*
export PATH=$t/bin:$PATH NO_COLOR=1
pult() { python3 "$here/pult.py" "$@" || return; }
has() { grep -Fq -- "$1" <<<"$out" || { echo "no line has: $1" >&2 && return 1; }; }
hasnt() { ! grep -Fq -- "$1" <<<"$out" || { echo "line should be absent: $1" >&2 && return 1; }; }
try() { r=0; out=$("$@" 2>&1) || r=$?; } # sets $r and $out (no subshell, unlike $(...))

cat >"$t/lagebild.md" <<'EOF'
---
title: Lagebild
---
## Waiting for a human
1. alpha (vino): Router anrufen… (vino) LATE 2026-12-04
2. beta (vino): Plan lesen (vino) 2026-12-19
3. gamma (firma): ohne Datum

## Projects
| project | store | status | open | doing | late | human next | claude next | repo | changed |
|---|---|---|---|---|---|---|---|---|---|
| alpha | vino | active | 5 | 0 | 2 | Router anrufen | - | - | 2026-12-10 |
| beta | vino | active | 3 | 0 | 1 | Plan lesen | Code bauen | - | 2026-12-18 |
| delta | vino | active | 1 | 0 | 0 | - | Test schreiben | - | 2026-12-17 |
| eps | vino | paused | 1 | 0 | 1 | - | - | - | 2026-12-01 |
EOF
cat >"$t/note.md" <<'EOF'
---
status: active
---
## Stand
- alles gut
## Tasks
- [ ] Router anrufen (vino)
- [ ] Router tauschen (claude)
- [x] Plan lesen (vino)
- [ ] Doku schreiben (claude)
## Relations
- [ ] not a task here
EOF

# errexit skips all but the last of "a && b": one check per line.
# overview: late waiting step red, date as dd.mm., newest active first, paused only counted
out=$(pult)
has "ROT   alpha: Router anrufen… – ZU SPÄT seit 04.12."
has "GELB  beta: Plan lesen – bis 19.12."
has "GELB  gamma: ohne Datum"
grep -A1 "^AKTIV (3)" <<<"$out" | grep -q "GELB  beta .* du: Plan lesen"
has " GRÜN  delta                  KI: Test schreiben"
has " ROT   alpha "
has "Pausiert: 1 Projekte"
hasnt "eps"
out=$(pult alle)
has "GELB  gamma: ohne Datum"
has "PAUSIERT (1)"
has "eps"

# renamed column or memory down: loud error, exit 1, never an empty screen
sed -i 's/| human next |/| next |/' "$t/lagebild.md"
try pult
((r == 1))
has "neues Format"
has "human next"
sed -i 's/| next |/| human next |/' "$t/lagebild.md"
touch "$t/bm-down"
try pult
((r == 1))
has "Memory nicht erreichbar"
rm "$t/bm-down"

# werkbank: the sessions block (arbeit liste --kurz) and the Eingang line (aufraeumen --zahl)
printf '#!%s\n[[ "$*" == "liste --kurz" ]] && printf "alpha · wartet · 5 min\\nbeta/x · arbeitet · jetzt\\n"\n' "$BASH" >"$t/bin/arbeit"
printf '#!%s\n[[ "$*" == "--zahl" ]] && echo "Eingang: 3 · lose in ~: 1"\n' "$BASH" >"$t/bin/aufraeumen"
chmod +x "$t/bin/arbeit" "$t/bin/aufraeumen"
out=$(pult)
has "SITZUNGEN (2)"
has "alpha · wartet · 5 min"
has "Eingang: 3 · lose in ~: 1"
# tools missing: no crash, no block
rm "$t/bin/arbeit" "$t/bin/aufraeumen"
PATH="$t/bin:$(dirname "$(command -v python3)"):$(dirname "$(command -v cat)")" try pult # never the installed ones
((r == 0))
hasnt "SITZUNGEN"
hasnt "Eingang:"

# projekt: Stand + open tasks of ## Tasks only
out=$(pult projekt x)
has "alles gut"
has "OFFEN (3)"
has " - Doku schreiben (claude)"
hasnt "not a task"
hasnt "Plan lesen"
touch "$t/no-note"
: >"$t/log"
try pult projekt gibtsnicht
((r == 1))
has "Projekt gibtsnicht gibt es nicht"
grep -q "bm --store firma read projects/gibtsnicht" "$t/log"
rm "$t/no-note"

# fertig: two matches change nothing; none changes nothing; one match ticks exactly that line
: >"$t/log"
try pult fertig x router
((r == 1))
has "2 offene Aufgaben"
try pult fertig x nichtda
((r == 1))
no_edit() { ! grep -q bm_edit "$t/log"; }
no_edit
out=$(pult fertig x tauschen)
has "Abgehakt: Router tauschen (claude)"
grep -F '"find_text": "- [ ] Router tauschen (claude)"' "$t/log" | grep -qF '"content": "- [x] Router tauschen (claude)"'

# wrappers: liefern only ever looks (-n); the others pass their args on
: >"$t/log"
out=$(pult liefern)
has "Ausführen tust du selbst: liefern"
[[ $(cat "$t/log") == "liefern -n" ]]
: >"$t/log"
pult idee "Handy als" Fernbedienung
pult mc
pult mc an
pult branches
[[ $(cat "$t/log") == $'idee Handy als Fernbedienung\nmc status\nmc an\nwt list' ]]

# help: every form exits 0 and is German; unknown word exits 2 with the main help
for h in hilfe --hilfe -h "fertig --hilfe" "projekt -h"; do
  # shellcheck disable=SC2086 # split on purpose: "fertig --hilfe" is two words
  out=$(pult $h)
  has "pult"
done
out=$(pult fertig --hilfe)
has "ändert es nichts"
try pult kaputt
((r == 2))
has "dein Steuerpult"

# the one-page guide names every subcommand
for c in alle projekt fertig idee mc liefern branches hilfe; do
  grep -q "pult $c" "$here/../docs/steuerpult.md" || { echo "docs/steuerpult.md misses: pult $c" >&2 && false; }
done

echo "pult: all tests passed"
