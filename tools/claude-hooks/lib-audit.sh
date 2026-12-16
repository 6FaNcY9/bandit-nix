# Sourced by the guard hooks. audit_log <guard> <decision> <reason>
# Appends one JSONL line when a guard returns deny/ask, so "which guard fired, when, why"
# is a record and not guesswork. Override the path with GUARD_AUDIT_LOG (tests use /dev/null).
audit_log() {
  local log="${GUARD_AUDIT_LOG:-$HOME/.local/state/claude/guard-audit.jsonl}"
  [ "$log" = /dev/null ] || mkdir -p "$(dirname "$log")" 2>/dev/null
  jq -cn --arg t "$(date -Is)" --arg g "$1" --arg d "$2" --arg r "$3" \
    '{time:$t,guard:$g,decision:$d,reason:$r}' >>"$log" 2>/dev/null || true
}
