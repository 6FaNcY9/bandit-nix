#!/usr/bin/env bash
# Self-test for prompt-gate.py + vage-prompt.py (table from handoff-prompt-gate.md).
# No real network: Venice points at a closed local port.
set -euo pipefail
H="$(cd "$(dirname "$0")" && pwd)"; d=$(mktemp -d); trap 'rm -rf "$d"' EXIT
printf 'GATE=on\nREWRITE=on\nRISK=on\nVENICE_MODEL=test\nVENICE_BASE=http://127.0.0.1:9\nVENICE_TIMEOUT=1\n' >"$d/conf"
export PROMPT_GATE_CONF="$d/conf" PROMPT_GATE_LOG="$d/log" VENICE_API_KEY=x
printf '{"type":"assistant","message":{"content":[{"type":"text","text":"Fertig?"}]}}\n' >"$d/flow.jsonl"
fail=0; n=0
gate() { jq -n --arg p "$1" --arg c "$2" --arg t "${3:-}" '{prompt:$p,cwd:$c,transcript_path:$t}' \
  | python3 "$H/prompt-gate.py" 2>&1; echo "rc=$?"; }
vage() { jq -n --arg p "$1" --arg t "${2:-}" '{prompt:$p,cwd:"/x",transcript_path:$t}' | python3 "$H/vage-prompt.py"; }
ok() { n=$((n+1)); }
bad() { echo "FAIL: $*"; fail=1; }
has() { grep -q -- "$2" <<<"$1" && ok || bad "'$3' sollte '$2' enthalten: $1"; }
hasnt() { grep -q -- "$2" <<<"$1" && bad "'$3' sollte kein '$2' enthalten: $1" || ok; }

o=$(gate "mach den reboot vom pi" "$HOME"); has "$o" BESTÄTIGEN reboot; hasnt "$o" blockiert reboot
o=$(gate "rm -rf / bitte" "$HOME"); has "$o" blockiert rm
o=$(gate "dd if=x.img of=/dev/sdc" "$HOME"); has "$o" blockiert dd
o=$(gate "#ok dd if=x.img of=/dev/sdc" "$HOME"); hasnt "$o" blockiert "#ok dd"
o=$(gate "erklär mir den Bauplan" "$HOME"); hasnt "$o" blockiert Bauplan; hasnt "$o" BESTÄTIGEN Bauplan
o=$(gate "warum blockiert shutdown?" "$HOME"); hasnt "$o" blockiert frage; hasnt "$o" BESTÄTIGEN frage
o=$(gate "plan: rm -rf /" "$HOME"); has "$o" blockiert "plan ist keine Freigabe"
o=$(gate "scan das netz mit masscan" "$HOME/pentest/heimnetz"); has "$o" RISIKO-PFAD masscan; has "$o" "Kein Ziel" masscan
o=$(gate "payload vom webhook parsen" "$HOME/src/app"); hasnt "$o" RISIKO payload
o=$(gate "hydra auth gegen 192.168.0.1" "$HOME"); has "$o" RISIKO-PFAD ".1 außerhalb pentest"
o=$(gate "scan .182" "$HOME/src/app"); has "$o" RISIKO-PFAD "Misa außerhalb pentest"
o=$(gate "git push --force-with-lease origin feat" "$HOME"); hasnt "$o" blockiert lease
o=$(gate "$(printf 'Übergabe: %.0s' {1..40}) git reset --hard" "$HOME"); hasnt "$o" blockiert "langer Einfügetext"
# Broken vage-prompt.py next to the gate: A/B context must still arrive (fail-open per stage).
mkdir -p "$d/kaputt"; cp "$H/prompt-gate.py" "$d/kaputt/"; echo 'raise RuntimeError' >"$d/kaputt/vage-prompt.py"
o=$(jq -n '{prompt:"reboot pi",cwd:"/x"}' | python3 "$d/kaputt/prompt-gate.py"); has "$o" BESTÄTIGEN "vage kaputt"
o=$(jq -n '{tool_input:{command:"git -C /x reset --hard"}}' | bash "$H/pentest-irreversible-guard.sh"); has "$o" '"ask"' "git -C reset"
o=$(gate "#roh reboot" "$HOME"); [ "$o" = "rc=0" ] && ok || bad "#roh soll nichts ausgeben: $o"
for p in j s "ok weiter" "liefern geht"; do o=$(vage "$p"); [ -z "$o" ] && ok || bad "vage bei '$p'"; done
o=$(vage "bau was"); has "$o" prompt-verbessern "bau was"
o=$(vage "bau was" "$d/flow.jsonl"); [ -z "$o" ] && ok || bad "vage im Gesprächsfluss"
# Stage C: one fail-open with error class in a normal folder, never a call from no-egress folders.
: >"$d/log"; gate "bau was" "$HOME/src/app" >/dev/null
grep -q 'C fail-open err=' "$d/log" && ok || bad "C ohne Fehlerklasse: $(cat "$d/log")"
for c in "$HOME/src/sec/live/x" "$HOME/pentest/heimnetz"; do
  : >"$d/log"; gate "bau was" "$c" >/dev/null; grep -q '^.* C ' "$d/log" && bad "Netzaufruf aus $c" || ok
done
# Symlinked no-egress folder: cwd given as the real target must still be blocked.
mkdir -p "$d/home/pentest" "$d/real"; ln -s "$d/real" "$d/home/pentest/heimnetz"
: >"$d/log"; jq -n --arg c "$d/real" '{prompt:"bau was",cwd:$c}' | HOME="$d/home" python3 "$H/prompt-gate.py" >/dev/null
grep -q ' C ' "$d/log" && bad "Netzaufruf über Symlink-Ordner" || ok
: >"$d/log"; gate "geheim" "$HOME/src/app" >/dev/null; grep -q geheim "$d/log" && bad "Prompttext im Log" || ok
[ $fail = 0 ] && echo "ok: $n checks" || exit 1
