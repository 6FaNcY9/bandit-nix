#!/usr/bin/env bash
# PreToolUse guard for the Agent tool: deny a spawn that would silently inherit the
# main session's model. Passes calls with `model`, forks, built-ins with a fixed model,
# and agents in ~/.claude/agents whose frontmatter pins `model:`.
# Test: bash ~/.claude/hooks/agent-model-guard.test.sh
in=$(cat)
model=$(jq -r '.tool_input.model // empty' <<<"$in")
[ -n "$model" ] && exit 0
type=$(jq -r '.tool_input.subagent_type // "general-purpose"' <<<"$in")
case "$type" in fork | claude-code-guide | statusline-setup | web-fetch) exit 0 ;; esac
f="$HOME/.claude/agents/$type.md"
[ -f "$f" ] || f="${CLAUDE_PROJECT_DIR:-$PWD}/.claude/agents/$type.md"
if [ -f "$f" ] && awk 'NR==1 && $0!="---"{exit} NR>1 && $0=="---"{exit} NR>1' "$f" | grep -q '^model:'; then
  exit 0
fi
. "$(dirname "$0")/lib-audit.sh"
audit_log agent-model-guard deny "no pinned model: $type"
jq -cn --arg t "$type" '{hookSpecificOutput: {hookEventName: "PreToolUse", permissionDecision: "deny",
  permissionDecisionReason: "Agent \"\($t)\" has no pinned model and would inherit the main session model. Pass model: haiku (mechanical), sonnet (search, recon, tool runs, pentest testers, debugging) or opus (implementation, exploit reasoning, logic bugs, reports). Delegation table: ~/.claude/CLAUDE.md"}}'
