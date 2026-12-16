#!/usr/bin/env bash
set -euo pipefail
d=$(mktemp -d); trap 'rm -rf "$d"' EXIT
h="$(dirname "$0")/session-zahl.sh"
mk() { jq -n --argjson p "$1" --arg n "$2" '{pid:$p,name:$n,cwd:"/x"}' >"$d/$1.json"; }
sleep 30 & mk $! drei; mk $$ eins; mk $PPID zwei
[ -z "$(echo '{}' | SESSION_DIR=$d bash "$h")" ] || { echo "FAIL 3 ok"; exit 1; }
sleep 0 & t=$!; mk $t tot; wait $t
sleep 30 & mk $! vier
out=$(echo '{}' | SESSION_DIR=$d bash "$h")
grep -q 'laufen 4' <<<"$out" && grep -q -- '- vier (/x)' <<<"$out" && ! grep -q tot <<<"$out" || { echo "FAIL: $out"; exit 1; }
kill $(jobs -p) 2>/dev/null || true; echo "ok: 2 checks"
