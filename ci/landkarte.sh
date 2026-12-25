#!/usr/bin/env bash
# The map in README.md must not lie: every path in backticks exists. Run from the repo root: bash ci/landkarte.sh
# A path is a word with a slash or a known file ending; commands and host names are neither.
set -euo pipefail
fehlt=0 n=0
while IFS= read -r p; do
  n=$((n + 1))
  [[ -e $p ]] || { echo "README.md: $p gibt es nicht" >&2; fehlt=1; }
done < <(sed '/^```/,/^```/d' README.md | grep -o '`[^` ]*`' | tr -d '`' | grep -E '/|\.(nix|md|sh|txt)$' | grep -v '^X\.' | sort -u)
((n > 20)) || { echo "README.md: nur $n Pfade gefunden, die Prüfung liest falsch" >&2; exit 1; }
exit "$fehlt"
