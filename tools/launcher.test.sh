#!/usr/bin/env bash
# Test for tools/launcher.sh (script-mode half) with stub commands; never opens rofi or a real program.
# Run: tools/launcher.test.sh
set -euo pipefail
trap 'echo "FAIL at line $LINENO" >&2' ERR
here=$(cd "$(dirname "$0")" && pwd)
t=$(mktemp -d); trap 'rm -rf "$t"' EXIT
mkdir -p "$t/stub" "$t/home"
for b in nmap hydra; do printf '#!/usr/bin/env bash\n' >"$t/stub/$b"; chmod +x "$t/stub/$b"; done
printf '#!/usr/bin/env bash\necho "$*" >>"%s/log"\n' "$t" >"$t/stub/setsid"; chmod +x "$t/stub/setsid"
# only stubs plus bash and env: the host's real tools must not leak into the list
ln -s "$(command -v bash)" "$(command -v env)" "$t/stub/"
P="$t/stub"
L() { "$t/stub/env" -i PATH="$P" HOME="$t/home" LC_ALL=C.UTF-8 L_RECON='#00ff00' "$@" bash "$here/launcher.sh"; }

out=$(L ROFI_RETV=0 | tr '\0\037' '|~')
grep -q '^|markup-rows~true$' <<<"$out"
grep -q '^RECON   nmap  Ports und Dienste|display~<span color="#00ff00"><b>RECON  </b></span> nmap.*~info~help nmap$' <<<"$out"
grep -q 'info~help hydra$' <<<"$out"
if grep -q 'wireshark\|objdump\|seclists' <<<"$out"; then echo "FAIL: uninstalled tool listed" >&2; exit 1; fi
grep -q "info~edit $t/home/src/scope.md$" <<<"$out"
grep -q 'info~term lage --full$' <<<"$out"

L ROFI_RETV=1 ROFI_INFO='help nmap'
L ROFI_RETV=1 ROFI_INFO="dir $t/home/pentest/heimnetz/loot"
L ROFI_RETV=1 ROFI_INFO='term pult'
diff - "$t/log" <<OUT
-f kitty --title nmap --hold nmap --help
-f pcmanfm $t/home/pentest/heimnetz/loot
-f kitty --title pult --hold pult
OUT
echo "launcher: ok"
