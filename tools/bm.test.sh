#!/usr/bin/env bash
# Test for bm: empty text must not overwrite a note or a section.
# BM_URL points at a closed port, so a test that reaches the network fails too.
# Run: bash tools/bm.test.sh
set -euo pipefail
trap 'echo "FAIL at line $LINENO" >&2' ERR
cd "$(dirname "$0")"
export BM_URL=http://127.0.0.1:1/mcp

# test_empty_write_refused: "failing-cmd | bm write x" must not empty the note
out=$(printf ' \n' | python3 -I bm.py write projects/x 2>&1) && { echo "FAIL: exit 0" >&2; exit 1; }
[[ $out == "bm: empty text, nothing written" ]] || { echo "FAIL: $out" >&2; exit 1; }

# test_empty_replace_section_refused
out=$(python3 -I bm.py edit projects/x replace_section --section Stand </dev/null 2>&1) && { echo "FAIL: exit 0" >&2; exit 1; }
[[ $out == "bm: empty text, nothing written" ]] || { echo "FAIL: $out" >&2; exit 1; }

# test_hilfe: German help, no network (BM_URL is closed); bm help stays the English one
out=$(python3 -I bm.py --hilfe)
[[ $out == "bm – "* && $out == *"Beispiel: bm read lagebild"* ]] || { echo "FAIL: $out" >&2; exit 1; }
[[ $(python3 -I bm.py help) == "bm - small stdio"* ]] || { echo "FAIL: bm help" >&2; exit 1; }

echo ok
