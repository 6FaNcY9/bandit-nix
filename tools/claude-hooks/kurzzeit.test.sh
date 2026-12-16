#!/usr/bin/env bash
# Self-check for kurzzeit.sh: skips the current session, empty and live ones, shows at most two.
set -euo pipefail
t=$(mktemp -d); trap 'rm -rf "$t"' EXIT
msg() { jq -cn --arg c "$1" --arg cwd "${2:-/home/x}" '{type:"user",cwd:$cwd,message:{content:$c}}'; }
msg "alt"            >"$t/a.jsonl"; touch -d '-4 min' "$t/a.jsonl"
msg "mitte"          >"$t/b.jsonl"; touch -d '-3 min' "$t/b.jsonl"
msg "geheim" "$HOME/src/sec/live/x" >"$t/c.jsonl"; touch -d '-2 min' "$t/c.jsonl"
msg $'<command-name>/clear</command-name>\n  <command-message>clear</command-message>' >"$t/d.jsonl"; touch -d '-1 min' "$t/d.jsonl"
msg "jetzt"          >"$t/cur.jsonl"
out=$(jq -n --arg p "$t/cur.jsonl" '{session_id:"cur",transcript_path:$p}' | "$(dirname "$0")/kurzzeit.sh")
grep -q 'DU: mitte' <<<"$out"
grep -q 'DU: alt' <<<"$out"
! grep -q -E 'geheim|jetzt|clear' <<<"$out"
grep -q "=== Session $t/a.jsonl" <<<"$out"
echo ok
