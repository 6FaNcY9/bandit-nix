#!/usr/bin/env bash
# Test for tools/wie.py against the real tools/werkzeuge.txt and a fake HOME. Run: tools/wie.test.sh
set -euo pipefail
trap 'echo "FAIL at line $LINENO" >&2' ERR
here=$(cd "$(dirname "$0")" && pwd)
t=$(mktemp -d)
trap 'rm -rf "$t"' EXIT
export HOME=$t/home WIE_LISTE=$here/werkzeuge.txt WIE_AUSNAHMEN=$here/werkzeuge.ausnahmen
mkdir -p "$HOME"
py=$(command -v python3)
wie() { "$py" "$here/wie.py" "$@"; }

# the real list loads without a broken line
wie >/dev/null 2>"$t/err"
[[ ! -s $t/err ]] || { cat "$t/err" >&2 && false; }

# a word finds its tool first, with example and help line
out=$(wie minecraft)
[[ $(head -1 <<<"$out") == "mc – "* && $(sed -n 2p <<<"$out") == "  Beispiel: mc status" && $(sed -n 3p <<<"$out") == "  Mehr: "* ]]
[[ $(wie vergessen) == *"Mehr: wie --hilfe"* ]]
out=$(wie MINECRAFT bots)
[[ $(head -1 <<<"$out") == "botchef – "* && $out == *"Mehr: noch keine --hilfe"* ]]
[[ $(wie backup) == *"mc – "* ]]
# at most 5 hits of 3 lines, plus one line saying how many more
out=$(wie e)
(($(wc -l <<<"$out") == 16)) && [[ $(tail -1 <<<"$out") == "… und "* ]]

# no words: every tool, one line each
(($(wie | wc -l) == $(grep -cvE '^\s*(#|$)' "$WIE_LISTE")))

# no hit: exit 1 and a close word
rc=0
out=$(wie minecraf liefrn) || rc=$?
((rc == 1)) && [[ $out == "Nichts gefunden. Meintest du: "*minecraft*liefern* ]]

# help in every form; first line starts with the name, one example
for h in --hilfe hilfe -h --help; do
  out=$(wie $h)
  [[ $(head -1 <<<"$out") == "wie – "* && $out == *"Beispiel: wie"* ]]
done

# a broken line warns but does not stop the search
printf 'kaputt | nur zwei\n' >"$t/liste"
cat "$WIE_LISTE" >>"$t/liste"
out=$(WIE_LISTE=$t/liste wie minecraft 2>"$t/err")
[[ $out == "mc – "* && $(<"$t/err") == "wie: Zeile 1: 2 Felder statt 6:"* ]]

# --pruefen: every hm/paket tool on PATH, loose files in ~/.local/bin without a line are reported, junk ignored
mkdir -p "$t/path" "$HOME/.local/bin/__pycache__"
for n in $(grep -vE '^\s*(#|$)' "$WIE_LISTE" | awk -F'|' '$5 ~ /hm|paket/ {gsub(/ /, "", $1); print $1}'); do
  printf '#!/bin/sh\necho RAN >>%s/ran\n' "$t" >"$t/path/$n"
  chmod +x "$t/path/$n"
done
touch "$HOME/.local/bin/idee" "$HOME/.local/bin/qwen-ask" "$HOME/.local/bin/sieb.bak-x" "$HOME/.local/bin/x.hm-backup" "$HOME/.local/bin/.muse-version"
ln -s /nix/store/x-home-manager-files/.local/bin/mc "$HOME/.local/bin/mc"
out=$(PATH=$t/path wie --pruefen)
[[ $out == "Alles gut"* && ! -e $t/ran ]]
touch "$HOME/.local/bin/geheimtool"
rm "$t/path/zeig"
rc=0
out=$(PATH=$t/path wie --pruefen) || rc=$?
((rc == 1)) && [[ $out == *"PROBLEM: geheimtool: liegt lose"* && $out == *"PROBLEM: zeig: nicht auf dem PATH"* && $out == *"2 Probleme." && ! -e $t/ran ]]

echo "wie: all tests passed"
