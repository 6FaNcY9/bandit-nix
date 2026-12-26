#!/usr/bin/env bash
# Test for tools/los.py against the real tools/los.toml, with a fake HOME and stubs for fzf and bm. Run: tools/los.test.sh
set -euo pipefail
trap 'echo "FAIL at line $LINENO" >&2' ERR
here=$(cd "$(dirname "$0")" && pwd)
t=$(mktemp -d)
trap 'rm -rf "$t"' EXIT
export HOME=$t/home NO_COLOR=1 PYTHONDONTWRITEBYTECODE=1 PATH=$t/bin:$PATH
unset XDG_STATE_HOME XDG_CACHE_HOME LOS_LISTE
mkdir -p "$HOME" "$t/bin"
py=$(command -v python3)
los() { "$py" "$here/los.py" "$@"; }
stand=$HOME/.local/state/los/stand.json

# every row is complete: fields, an explanation for each part, a probe for each <...>, no command twice
"$py" - "$here/los.toml" <<'EOF'
import re
import sys
import tomllib
d = tomllib.load(open(sys.argv[1], "rb"))
assert d["zuerst"]["projekt"]
seen = set()
for b in d["befehl"]:
    assert b["gruppe"] and b["was"] and b["befehl"] and b["teile"], b
    assert b["befehl"] not in seen, b["befehl"]
    seen.add(b["befehl"])
    assert set(re.findall(r"<([^<>]+)>", b["befehl"])) == set(b.get("probe", {})), b["befehl"]
    assert all(len(x) == 2 and x[1] for x in b["teile"]), b["befehl"]
EOF

# help: the form checks.werkzeuge wants
h=$(los --hilfe)
[[ $(head -1 <<<"$h") == "los "* && $h == *"Beispiel:"* ]]
(($(wc -l <<<"$h") <= 15))

# list and preview
[[ $(los liste) == *"nh os rollback"* ]]
[[ $(los --zeig 1) == *"Was wartet insgesamt"* ]]

# the menu: the fzf stub saves what it gets and picks the row named in $t/pick once, then Esc
cat >"$t/bin/fzf" <<EOF
#!/usr/bin/env bash
cat >"$t/rows"; printf '%s\n' "\$@" >"$t/args"
[[ -s $t/pick ]] || exit 130
grep -F -- "\$(cat "$t/pick")" "$t/rows" | head -1; : >"$t/pick"
EOF
cat >"$t/bin/bm" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' '## Tasks' '- [x] alt (vino)' '- [ ] nur Claude (claude)' '- [ ] Anzeige aufgeben (vino, 2026-12-26)' '- [ ] danach (vino)'
EOF
cat >"$t/bin/wie" <<EOF
#!/usr/bin/env bash
printf '%s|' "\$@" >"$t/ran"
EOF
chmod +x "$t/bin/"*

# a value with spaces and shell signs reaches the command as one plain word
echo 'wie <Wort>' >"$t/pick"
printf '%s\n' 'a b; touch x' '' | los >"$t/out"
[[ $(cat "$t/ran") == 'a b; touch x|' && ! -e x ]]
[[ $(jq -r '."wie <Wort>".benutzt' "$stand") == 1 ]]
grep -qF "$ wie 'a b; touch x'" "$t/out"
grep -F 'wie <Wort>' "$t/rows" | grep -q '◐'

# an empty value goes back without running
rm "$t/ran"; echo 'wie <Wort>' >"$t/pick"
echo '' | los >/dev/null
[[ ! -e $t/ran && $(jq -r '."wie <Wort>".benutzt' "$stand") == 1 ]]

# a word on the command line is the first search
los platte </dev/null
grep -qx platte "$t/args"

# the next task: the first open one of the owner, shown on top
los --auffrischen
[[ $(cat "$HOME/.cache/los/zuerst.txt") == "Anzeige aufgeben (vino, 2026-12-26)" ]]
los </dev/null
grep -qF 'ZUERST: Anzeige aufgeben' "$t/args"
# not in stream mode, on by itself or by hand
mkdir "$t/rt"
for art in auto manual; do
  : >"$t/rt/bar-stream-$art"
  XDG_RUNTIME_DIR=$t/rt los </dev/null
  grep -q 'tippen = suchen' "$t/args"
  (($(grep -c 'ZUERST\|Anzeige' "$t/args") == 0))
  rm "$t/rt/bar-stream-$art"
done

# practice on a short list: right, alias, wrong; three right answers make it learned
cat >"$t/kurz.toml" <<'EOF'
[zuerst]
projekt = "x"
[[befehl]]
gruppe = "G"
was = "Suchen"
befehl = "nix search nixpkgs <Wort>"
probe = { Wort = "htop" }
auch = ["nsn <Wort>"]
teile = [["nix search", "sucht"]]
EOF
export LOS_LISTE=$t/kurz.toml
[[ $(los üben <<<'nix  search nixpkgs "htop"') == *"1 von 1 richtig."* ]]
[[ $(los ueben <<<'nsn htop') == *"1 von 1 richtig."* ]]
los üben <<<'nix search nixpkgs htop' >/dev/null
los </dev/null
grep -q '●' "$t/rows"
out=$(los üben <<<'falsch')
[[ $out == *"Merken:"* && $out == *"0 von 1 richtig."* ]]
[[ $(jq -r '.[].richtig' "$stand" | grep -v null) == 2 ]]

# practice accepts every working spelling of the real rows, and still tells wrong ones apart
"$py" - "$here" <<'EOF'
import os
import sys
sys.path.insert(0, sys.argv[1])
del os.environ["LOS_LISTE"]
import los
rows = {b["befehl"]: b for b in los.lade()["befehl"]}
gut = [("idee <Text>", "idee Flipper bauen"), ("idee <Text>", 'idee "Flipper bauen"'), ("journalctl -b -p err", "journalctl -p err -b"),
       ("sudo ss -tulpn", "sudo ss -tulnp"), ("nix path-info -Sh /run/current-system", "nix path-info -h -S /run/current-system"),
       ("systemctl status <Dienst>", "systemctl status sshd.service"), ("nh os switch", "ns")]
for row, text in gut:
    assert los.richtig(rows[row], text), text
for row, text in [("nh os test", "nh os switch"), ("journalctl -b -p err", "journalctl -b"), ("liefern -n", "liefern"), ("pult", "")]:
    assert not los.richtig(rows[row], text), text
EOF

# a skipped question does not count as used
: >"$stand"
los üben <<<'' >/dev/null
los </dev/null
grep -q '○' "$t/rows"

# in a real terminal: Ctrl+C lets the command finish its own cleanup, and the arrow keys edit the line
cat >"$t/kurz.toml" <<EOF
[zuerst]
projekt = "x"
[[befehl]]
gruppe = "G"
was = "Langsam"
befehl = "trap 'sleep 1; echo sauber >$t/sauber; exit' INT; echo bereit; while :; do sleep 0.1; done"
teile = [["trap", "x"]]
[[befehl]]
gruppe = "G"
was = "Pfeile"
befehl = "wie <Wort>"
probe = { Wort = "x" }
teile = [["wie", "x"]]
EOF
cat >"$t/terminal.py" <<'EOF'
import os
import pty
import sys
import time
los, *schritte = sys.argv[1:]
pid, fd = pty.fork()
if pid == 0:
    os.environ["TERM"] = "xterm"
    os.execv(sys.executable, [sys.executable, los])
out = b""
for warte, tippe in zip(schritte[::2], schritte[1::2]):
    ende = time.time() + 20
    while warte.encode() not in out:
        assert time.time() < ende, out
        out += os.read(fd, 4096)
    out = b""
    time.sleep(0.3)
    os.write(fd, tippe.encode())
try:
    while os.read(fd, 4096):
        pass
except OSError:
    pass
os.waitpid(pid, 0)
EOF
echo Langsam >"$t/pick"
"$py" "$t/terminal.py" "$here/los.py" $'\nbereit' $'\x03' 'Enter = ' $'\r'
[[ $(cat "$t/sauber") == sauber ]]
echo Pfeile >"$t/pick"
"$py" "$t/terminal.py" "$here/los.py" 'Wort: ' $'btp\x1b[Do\r' 'Enter = ' $'\r'
[[ $(cat "$t/ran") == 'btop|' ]]

# installed layout: the list only in ~/.config/los
unset LOS_LISTE
mkdir -p "$t/inst" "$HOME/.config/los"
cp "$here/los.py" "$t/inst/los"
cp "$here/los.toml" "$HOME/.config/los/"
[[ $("$py" "$t/inst/los" liste) == *"nh os rollback"* ]]

echo "los: ok"
