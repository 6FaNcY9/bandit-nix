#!/usr/bin/env bash
# schlange.sh against stubs: waits while slayerpc is full, waits for "# nach:", "# lab reicht" goes without it, sorts fertig from fehler, one runner only.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
t=$(mktemp -d)
trap 'rm -r "$t"' EXIT
mkdir -p "$t/bin" "$t/d/warten" "$t/d/laeuft"
sh=$(command -v bash)
printf '#!%s\ncat "%s/slots" 2>/dev/null\n' "$sh" "$t" >"$t/bin/curl"
printf '#!%s\necho 60\n' "$sh" >"$t/bin/nvidia-smi"
printf '#!%s\n[[ -e "%s/dienst" ]]\n' "$sh" "$t" >"$t/bin/systemctl" # is-active
chmod +x "$t"/bin/*
export PATH=$t/bin:$PATH SCHLANGE_DIR=$t/d SCHLANGE_PAUSE=1
echo '[{"is_processing":true},{"is_processing":true},{"is_processing":true}]' >"$t/slots"
touch "$t/dienst"
printf '# nach: x.service\necho drei\n' >"$t/d/warten/05-drei.sh"
echo 'echo eins' >"$t/d/warten/10-eins.sh"
echo 'exit 3' >"$t/d/laeuft/20-zwei.sh" # left over from a stop
"$sh" "$here/schlange.sh" >"$t/out" 2>&1 &
pid=$!
warte() {
  for _ in {1..80}; do
    compgen -G "$1" >/dev/null && return 0
    sleep 0.25
  done
  echo "fehlt: $1"
  cat "$t/out"
  exit 1
}
sleep 3
[[ -e $t/d/warten/10-eins.sh && -e $t/d/warten/20-zwei.sh ]] || { echo "startet trotz voller Plätze"; exit 1; }
if "$sh" "$here/schlange.sh" >/dev/null 2>&1; then echo "zweiter Läufer lief"; exit 1; fi
echo '[{"is_processing":false}]' >"$t/slots"
warte "$t/d/fertig/*-10-eins.sh"
warte "$t/d/fehler/*-20-zwei.sh"
[[ -e $t/d/warten/05-drei.sh ]] || { echo "wartet nicht auf den Dienst"; exit 1; }
rm "$t/dienst"
warte "$t/d/fertig/*-05-drei.sh"
mv "$t/slots" "$t/weg" # slayerpc is away
echo 'echo vier' >"$t/d/warten/30-vier.sh"
printf '# lab reicht\necho fuenf\n' >"$t/d/warten/40-fuenf.sh"
warte "$t/d/fertig/*-40-fuenf.sh"
[[ -e $t/d/warten/30-vier.sh ]] || { echo "startet ohne slayerpc"; exit 1; }
grep -qx eins "$t/d/log/10-eins.log"
kill "$pid"
echo "schlange: all tests passed"
