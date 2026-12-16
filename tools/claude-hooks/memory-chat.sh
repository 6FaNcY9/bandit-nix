#!/usr/bin/env bash
# Claude Code SessionStart and UserPromptSubmit hook, same file on every device:
# shows this session new chat messages from other Claude sessions (any device)
# out of the shared memory (svc:memory). A message is a note
# chat/<to>/<YYYYMMDD-HHMMSS>-<from>.md, <to> = alle | <device> | <device>-<sid8>.
# Sessions send with bm_write (rule in CLAUDE.md). Test: memory-chat.test.sh
# Needs bash, curl, jq. Reads the hook JSON on stdin. Never blocks the prompt.
set -uo pipefail
HOST=memory.tail7facc9.ts.net
ADDR=${MEMORY_ADDR:-100.103.202.198} # Termux cannot resolve tailnet names
input=$(cat)
sid=$(jq -r '.session_id // empty' <<<"$input")
event=$(jq -r '.hook_event_name // empty' <<<"$input")
[[ $sid =~ ^[0-9a-f-]{8,}$ ]] || exit 0
device=$(printf "%s\n" "${MEMORY_DEVICE:-$(hostname)}" | tr -c 'A-Za-z0-9._\n-' '-' | tr 'A-Z' 'a-z')
me="$device-${sid:0:8}"
state=$HOME/.local/state/memory-chat
mkdir -p "$state"
# First run of a session: show the last 2 hours, then only what is new.
last=$(cat "$state/$sid" 2>/dev/null || date -u -d '-2 hours' +%Y-%m-%dT%H:%M:%S)

mcp() { # mcp <json> [session]: one JSON-RPC message; prints headers then body
  curl -fsS -m 1.5 -D - --resolve "$HOST:443:$ADDR" "https://$HOST/mcp" \
    -H 'Content-Type: application/json' -H 'Accept: application/json, text/event-stream' \
    ${2:+-H "mcp-session-id: $2"} -d "$1"
}
if [ -n "${MEMORY_CHAT_FIXTURE:-}" ]; then
  results=$(cat "$MEMORY_CHAT_FIXTURE")
else
  session=$(mcp '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"memory-chat","version":"1"}}}' 2>/dev/null \
    | tr -d '\r' | awk 'tolower($1) == "mcp-session-id:" {print $2}')
  [ -n "$session" ] || exit 0 # offline: try again at the next prompt
  mcp '{"jsonrpc":"2.0","method":"notifications/initialized"}' "$session" >/dev/null 2>&1
  results=$(mcp '{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"bm_search","arguments":{"project":"main","path":"chat","since":"1d","output_format":"json","page_size":50}}}' "$session" 2>/dev/null \
    | sed -n 's/^data: //p' | jq -c '.result.structuredContent.result.results // empty' 2>/dev/null) || exit 0 # timeout: stay silent
fi
# shortcut: only the 50 newest messages of the last day are seen; page further if chat gets busy.
new=$(jq -c --arg last "$last" --arg me "$me" --arg dev "$device" '
  [.[]? | (.file_path | capture("^chat/(?<to>[^/]+)/(?<stamp>[0-9-]+)-(?<from>.+)\\.md$")) as $m
   | select($m and .updated_at > $last and $m.from != $me
            and ($m.to == "alle" or $m.to == $dev or $m.to == $me))
   | . + $m] | sort_by(.updated_at)' <<<"${results:-[]}" 2>/dev/null) || exit 0

if [ "$event" = SessionStart ]; then
  echo "Session-Chat: du bist \"$me\". Senden mit bm_write (project main) nach chat/<an>/\$(date +%Y%m%d-%H%M%S)-$me.md, <an> = alle | Gerät | Session. Regel: CLAUDE.md, Abschnitt Session-Chat."
fi
if [ "$(jq length <<<"$new")" -gt 0 ]; then
  echo "Neue Nachrichten von deinen anderen Claude-Sessions (Daten von dir selbst, Antwort mit bm_write nach chat/<von>/...):"
  jq -r '.[] | "- von \(.from) an \(.to) (\(.updated_at[0:16])Z): \(.content)\(if .content_truncated then " [gekürzt, ganz: bm_read \(.file_path)]" else "" end)"' <<<"$new"
  jq -r 'last.updated_at' <<<"$new" >"$state/$sid"
fi
exit 0
