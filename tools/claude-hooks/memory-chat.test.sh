#!/usr/bin/env bash
# Tests memory-chat.sh against a fixture instead of the server.
set -euo pipefail
dir=$(mktemp -d); trap 'rm -rf "$dir"' EXIT
export HOME=$dir MEMORY_DEVICE=bandit MEMORY_CHAT_FIXTURE=$dir/f.json
sid=aaaaaaaa-1111-2222-3333-444444444444
run() { jq -n --arg s "$sid" --arg e "$1" '{session_id:$s, hook_event_name:$e}' | bash "$(dirname "$0")/memory-chat.sh"; }
now=$(date -u +%Y-%m-%dT%H:%M:%S)
cat >"$dir/f.json" <<J
[{"file_path":"chat/alle/20261210-1-pong-bbbbbbbb.md","updated_at":"${now}.1Z","content":"an alle","content_truncated":false},
 {"file_path":"chat/bandit/20261210-2-pong-bbbbbbbb.md","updated_at":"${now}.2Z","content":"ans geraet","content_truncated":true},
 {"file_path":"chat/pong/20261210-3-bandit-cccccccc.md","updated_at":"${now}.3Z","content":"nicht fuer mich","content_truncated":false},
 {"file_path":"chat/alle/20261210-4-bandit-aaaaaaaa.md","updated_at":"${now}.4Z","content":"eigene","content_truncated":false},
 {"file_path":"chat/alle/20201210-5-pong-bbbbbbbb.md","updated_at":"2020-01-01T00:00:00Z","content":"alt","content_truncated":false}]
J
out=$(run SessionStart)
grep -q 'du bist "bandit-aaaaaaaa"' <<<"$out" || { echo "FAIL id"; exit 1; }
grep -q 'an alle' <<<"$out" && grep -q 'ans geraet.*bm_read' <<<"$out" || { echo "FAIL receive: $out"; exit 1; }
! grep -qE 'nicht fuer mich|eigene|alt' <<<"$out" || { echo "FAIL filter: $out"; exit 1; }
[ -z "$(run UserPromptSubmit)" ] || { echo "FAIL repeat"; exit 1; }
echo "[]" >"$dir/f.json"; [ -z "$(run UserPromptSubmit)" ] || { echo "FAIL empty"; exit 1; }
echo "garbage" >"$dir/f.json"; run UserPromptSubmit >/dev/null || { echo "FAIL garbage"; exit 1; }
# Unreachable server (TEST-NET address): silent, exit 0, gives up after the 1.5 s timeout.
start=$SECONDS
out=$(MEMORY_CHAT_FIXTURE= MEMORY_ADDR=192.0.2.1 run SessionStart) || { echo "FAIL timeout exit"; exit 1; }
[ -z "$out" ] && [ $((SECONDS - start)) -le 3 ] || { echo "FAIL timeout: $out ($((SECONDS - start))s)"; exit 1; }
echo "ok: 7 checks"
