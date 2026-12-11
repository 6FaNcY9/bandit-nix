#!/usr/bin/env bash
# Test for lage-zeile: fake HOME with a lage board, stub liefern.
# Run: tools/lage-zeile.test.sh <built lage-zeile script>
set -euo pipefail
trap 'echo "FAIL at line $LINENO" >&2' ERR
script=$(realpath "${1:?usage: lage-zeile.test.sh <built lage-zeile script>}")
t=$(mktemp -d); trap 'rm -rf "$t"' EXIT
mkdir -p "$t/bin" "$t/sys"
for c in bash ls head tail sed grep; do ln -s "$(command -v $c)" "$t/sys/$c"; done
export HOME=$t/home

# test_no_board_no_liefern: nothing there, still one line, exit 0
out=$(PATH=$t/sys "$script" --once)
[[ $out == *"Fund: –"* && $out == *"liefern: –"* ]] || { echo "FAIL: $out" >&2; exit 1; }

# test_board_and_queue: newest finding, two open entries
mkdir -p "$HOME/.local/state/lage"
printf '# x\n## Funde\n- 2026-12-11 10:00 a\n- 2026-12-11 11:00 !b\n## Ungeprüft\n- 2026-12-11 12:00 c\n' >"$HOME/.local/state/lage/s.md"
printf '#!/bin/sh\n[ "$1" = -n ] && printf "1. eins\\n2. zwei\\nZuletzt geliefert:\\n  11.12. 11:52  alt\\n"\n' >"$t/bin/liefern"
chmod +x "$t/bin/liefern"
out=$(PATH=$t/bin:$t/sys "$script" --once)
[[ $out == *"Fund: !b"* && $out == *"liefern: 2 offen"* ]] || { echo "FAIL: $out" >&2; exit 1; }

echo ok
