#!/usr/bin/env bash
# Tests memory-aktiv.sh against a fixture instead of the server.
# MSYS_NO_PATHCONV: Git Bash would turn the cwd strings into Windows paths.
set -euo pipefail
dir=$(mktemp -d); trap 'rm -rf "$dir"' EXIT
hook="$(cd "$(dirname "$0")" && pwd)/memory-aktiv.sh"
export HOME=$dir MEMORY_DEVICE=bandit MEMORY_AKTIV_FIXTURE=$dir/f.json
sid=aaaaaaaa-1111-2222-3333-444444444444
run() { MSYS_NO_PATHCONV=1 jq -n --arg s "$sid" --arg e "$1" --arg c "$2" --arg p "${3:-}" --arg t "$dir/t.jsonl" \
  '{session_id:$s, hook_event_name:$e, cwd:$c, prompt:$p, transcript_path:$t}' | bash "$hook" "${@:4}"; }
fail() { echo "FAIL $1"; exit 1; }
now=$(date -u +%Y-%m-%dT%H:%M:%S)
cat >"$dir/f.json" <<J
{"bm_search":{"results":[
  {"file_path":"aktiv/pong-cccccccc.md","updated_at":"${now}.1Z","content":"Status: aktiv | pong | /data/x | seit 10:00 | zuletzt 10:05\nStart: a\nJetzt: baut den Router\nDateien: -"},
  {"file_path":"aktiv/pong-dddddddd.md","updated_at":"${now}.2Z","content":"Status: fertig | pong | /data/y | seit 9:00 | zuletzt 9:30\nStart: b\nJetzt: fertig\nDateien: -"},
  {"file_path":"aktiv/bandit-eeeeeeee.md","updated_at":"2020-01-01T00:00:00Z","content":"Status: aktiv | bandit | /old | seit 1:00 | zuletzt 1:00\nStart: c\nJetzt: uralt\nDateien: -"},
  {"file_path":"aktiv/bandit-aaaaaaaa.md","updated_at":"${now}.3Z","content":"Status: aktiv | bandit | /me | seit 1:00 | zuletzt 1:00\nStart: d\nJetzt: ich selbst\nDateien: -"}]},
 "bm_find":{"nodes":[{"name":"bandit-nix.md"},{"name":"bandit.md"},{"name":"factorio.md"}]},
 "bm_read":{"content":"## Waiting for a human\n1. mrija (vino): postmaster\n2. musik (vino): grist\nText\n"}}
J
out=$(run SessionStart "$dir/src/bandit-nix/.worktrees/foo")
grep -q 'pong-cccccccc: pong | /data/x .*Jetzt: baut den Router' <<<"$out" || fail "others: $out"
! grep -qE 'fertig|uralt|ich selbst' <<<"$out" || fail "filter: $out"
grep -q 'Projektnotiz: projects/bandit-nix ' <<<"$out" || fail "project (longest match): $out"
grep -q '^2. musik' <<<"$out" && ! grep -q '^Text' <<<"$out" || fail "lagebild: $out"
out=$(run SessionStart 'C:\Projekte\vino-Konto\Gaming\Factorio')
grep -q 'projects/factorio ' <<<"$out" || fail "windows path: $out"

# Prompt: writes aktiv/<me> with first and last prompt and the last edited files, newest first, no repeats.
printf '%s\n' '{"type":"assistant","message":{"content":[{"type":"tool_use","name":"Edit","input":{"file_path":"/a/old.sh"}}]}}' \
  '{"type":"assistant","message":{"content":[{"type":"tool_use","name":"Write","input":{"file_path":"C:\\x\\new.md"}}]}}' \
  '{"type":"assistant","message":{"content":[{"type":"tool_use","name":"Edit","input":{"file_path":"/a/old.sh"}}]}}' >"$dir/t.jsonl"
rm -f "$dir/f.json.calls"
run UserPromptSubmit /w "erster
Prompt" --fg
run UserPromptSubmit /w "zweiter" --fg
w=$(tail -1 "$dir/f.json.calls")
c=$(jq -r '.content' <<<"${w#bm_write }")
grep -q '"identifier":"aktiv/bandit-aaaaaaaa.md"' <<<"$w" && grep -q '"overwrite":true' <<<"$w" || fail "write target: $w"
grep -q '^Status: aktiv | bandit | /w ' <<<"$c" && grep -qx 'Start: erster Prompt' <<<"$c" \
  && grep -qx 'Jetzt: zweiter' <<<"$c" && grep -qx 'Dateien: old.sh, new.md' <<<"$c" || fail "body: $c"
run SessionEnd /w "" --fg
c=$(jq -r '.content' <<<"$(tail -1 "$dir/f.json.calls" | cut -d' ' -f2-)")
grep -q '^Status: fertig' <<<"$c" && grep -qx 'Jetzt: zweiter' <<<"$c" || fail "end: $c"

# Live engagement folder: nothing is written or read.
rm -f "$dir/f.json.calls"
run UserPromptSubmit "$dir/src/sec/live/x" "geheim" --fg; run SessionStart "$dir/src/sec/live"
[ ! -e "$dir/f.json.calls" ] || fail "live"
# Unreachable server (TEST-NET address): silent, exit 0, quick.
start=$SECONDS
out=$(MEMORY_AKTIV_FIXTURE= MEMORY_ADDR=192.0.2.1 run SessionStart /x) || fail "timeout exit"
[ -z "$out" ] && [ $((SECONDS - start)) -le 3 ] || fail "timeout: $out ($((SECONDS - start))s)"
echo "ok: 10 checks"
