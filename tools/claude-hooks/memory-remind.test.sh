#!/usr/bin/env bash
# Test for memory-remind.sh with fake transcripts and a fake HOME.
# Run: ~/.claude/hooks/memory-remind.test.sh
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
t=$(mktemp -d); trap 'rm -rf "$t"' EXIT
export HOME=$t/home; mkdir -p "$HOME"
tool() { jq -cn --arg n "$1" --arg c "${2:-}" '{type: "assistant", cwd: "/x", message: {content: [{type: "tool_use", name: $n, input: {command: $c}}]}}'; }
run() { jq -cn --arg p "$1" --argjson a "${2:-false}" '{transcript_path: $p, stop_hook_active: $a}' | "$here/memory-remind.sh"; }
fail=0
check() { # check <name> <want block|pass> <output>
  got=pass; grep -q '"decision": "block"' <<<"$3" && got=block
  if [ "$got" = "$2" ]; then echo "ok - $1"; else echo "not ok - $1 (got $got)"; fail=1; fi
}
c() { tool Bash "git -C /r commit --no-gpg-sign -m x"; }
{ tool Read; tool Edit; tool Write; } >"$t/edit.jsonl"
check "edits without commit pass" pass "$(run "$t/edit.jsonl")"
{ tool Edit; c; } >"$t/commit.jsonl"
check "commit without memory update blocks" block "$(run "$t/commit.jsonl")"
check "same commit reminds only once" pass "$(run "$t/commit.jsonl")"
{ tool Edit; c; } >>"$t/commit.jsonl"
check "new commit reminds again" block "$(run "$t/commit.jsonl")"
{ c; tool mcp__basic-memory__bm_edit; tool Edit; } >"$t/commit-mem.jsonl"
check "memory update after commit passes, later edit too" pass "$(run "$t/commit-mem.jsonl")"
{ tool mcp__firma__bm_write; c; } >"$t/mem-commit.jsonl"
check "commit after memory update blocks" block "$(run "$t/mem-commit.jsonl")"
{ tool Bash "git status"; tool Read; } >"$t/read.jsonl"
check "no changes passes" pass "$(run "$t/read.jsonl")"
{ tool Edit; c; } >"$t/active.jsonl"
check "stop_hook_active passes" pass "$(run "$t/active.jsonl" true)"
{ jq -cn --arg c "$HOME/src/sec/live/x" '{type: "user", cwd: $c}'; c; } >"$t/live.jsonl"
check "sec/live session passes" pass "$(run "$t/live.jsonl")"
{ echo 'not json'; c; } >"$t/bad.jsonl"
check "corrupt line still blocks" block "$(run "$t/bad.jsonl")"
check "missing transcript passes" pass "$(run "$t/none.jsonl")"
exit $fail
