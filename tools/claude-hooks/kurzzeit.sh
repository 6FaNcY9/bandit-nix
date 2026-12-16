#!/usr/bin/env bash
# SessionStart hook (startup, clear): short-term memory. Prints the last prompts
# and replies of the two previous sessions in the same project folder, so a new
# session knows what just happened. Stdout becomes session context.
# Test: kurzzeit.test.sh
set -euo pipefail
input=$(cat)
sid=$(jq -r '.session_id // empty' <<<"$input")
tp=$(jq -r '.transcript_path // empty' <<<"$input")
dir=${tp%/*}
[ -d "$dir" ] || exit 0
# Live engagements (~/src/sec/live) stay out, like in memory-save.sh.
live="$HOME/src/sec/live"
n=0
for f in $(ls -t "$dir"/*.jsonl 2>/dev/null); do
  [ "$(basename "$f" .jsonl)" = "$sid" ] && continue
  jq -Ren --arg l "$live" 'any(inputs; fromjson? | .cwd? | strings | . == $l or startswith($l + "/"))' "$f" >/dev/null && continue
  text=$(jq -r '
    if .type == "user" and (.message.content | type) == "string" then (.message.content | select(startswith("<") | not) | "DU: " + .)
    elif .type == "assistant" then (.message.content[]? | select(.type == "text") | "CLAUDE: " + .text)
    else empty end' "$f" 2>/dev/null || true)
  # Sessions with no real prompt (only /clear) carry nothing.
  grep -q '^DU: ' <<<"$text" || continue
  [ $n -eq 0 ] && echo "Kurzzeitgedächtnis: Ende der letzten Sessions (ganze Datei lesbar mit jq, Pfad steht dabei)."
  echo "=== Session $f (zuletzt $(date -r "$f" '+%F %H:%M'))"
  # Start at a whole line when the text is cut.
  if [ ${#text} -gt 3000 ]; then tail -c 3000 <<<"$text" | tail -n +2; else echo "$text"; fi
  echo
  n=$((n + 1))
  [ $n -ge 2 ] && break
done
exit 0
