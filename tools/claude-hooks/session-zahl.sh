#!/usr/bin/env bash
# Claude Code SessionStart hook: when more than MAX Claude sessions run on this
# device, tell Claude to name the ones the owner can close (owner rule 2026-12-10:
# 2-3 sessions for best focus). Never closes anything. Test: session-zahl.test.sh
set -uo pipefail
cat >/dev/null # hook JSON not needed
dir=${SESSION_DIR:-$HOME/.claude/sessions}
max=${SESSION_MAX:-3}
live=()
for f in "$dir"/*.json; do
  [ -e "$f" ] || continue
  pid=$(jq -r '.pid // empty' "$f" 2>/dev/null)
  [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null || continue
  live+=("$(jq -r '"\(.name // "ohne Namen") (\(.cwd // "?"))"' "$f")")
done
[ "${#live[@]}" -gt "$max" ] || exit 0
echo "Session-Zahl: Auf diesem Gerät laufen ${#live[@]} Claude-Sessions, Ziel sind höchstens $max. Sag dem Owner in deiner ersten Antwort in einem Satz, welche er schließen kann (fertige Themen zuerst; Verlauf bleibt mit claude --resume). Neue Idee statt neuer Session: im Terminal idee \"text\" parkt sie in der Notiz ideen. Laufende:"
printf -- '- %s\n' "${live[@]}"
