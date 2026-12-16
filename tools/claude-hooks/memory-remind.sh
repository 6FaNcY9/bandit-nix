#!/usr/bin/env bash
# Claude Code Stop hook: when the session committed after its last
# basic-memory write, block once and remind Claude to update projects/<project>
# before the final report. Skips sessions that ever worked in ~/src/sec/live
# (nothing from there leaves the machine). Test: memory-remind.test.sh
# Needs bash and jq. Reads the hook JSON on stdin.
set -euo pipefail
input=$(cat)
# Second stop right after our reminder: let Claude finish.
[ "$(jq -r '.stop_hook_active // false' <<<"$input")" = true ] && exit 0
transcript=$(jq -r '.transcript_path // empty' <<<"$input")
[ -r "$transcript" ] || exit 0
# Same live test as memory-save.sh, per line so a corrupt line cannot hide one.
if jq -Ren --arg l "$HOME/src/sec/live" 'any(inputs; fromjson? | .cwd? | strings | . == $l or startswith($l + "/"))' "$transcript" >/dev/null; then
  exit 0
fi
# M = basic-memory write (either store), W = git commit; remind when W came last.
# Plain file edits do not count: they fire mid-task (owner 2026-12-07), a commit marks finished work.
last=$(jq -Rrn '[inputs | fromjson? | select(.type == "assistant") | .message.content[]? | select(.type == "tool_use")
  | if (.name | test("__bm_(edit|write)$")) then "M"
    elif .name == "Bash" and ((.input.command // "") | test("git( +-C +[^ ]+)? +commit")) then "W"
    else empty end] | if last == "W" then "W\(map(select(. == "W")) | length)" else "" end' "$transcript")
[ -n "$last" ] || exit 0
# Remind once per change: remember the W count already reminded for this session.
# shortcut: one small state file per session, never cleaned; add cleanup if the folder grows.
state=$HOME/.local/state/memory-remind
key=$(jq -r '.session_id // .transcript_path' <<<"$input" | tr '/' '_')
[ "$(cat "$state/$key" 2>/dev/null)" = "$last" ] && exit 0
mkdir -p "$state" && printf '%s' "$last" >"$state/$key"
jq -n '{decision: "block", reason: "Memory check: a git commit came after the last basic-memory update. If the task is finished, update projects/<project> (## Stand, ## Tasks) in its store now (CLAUDE.md, Shared memory), then give the final report. If the task is not finished or has no project note, just finish your reply."}'
