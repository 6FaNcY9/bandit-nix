#!/usr/bin/env bash
# Self-check for agent-model-guard.sh: bash ~/.claude/hooks/agent-model-guard.test.sh
set -eu
export GUARD_AUDIT_LOG=/dev/null
guard="$(dirname "$(readlink -f "$0")")/agent-model-guard.sh"
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
export HOME="$tmp"
mkdir -p "$HOME/.claude/agents"
printf -- '---\nname: pinned\nmodel: sonnet\n---\nbody\n' >"$HOME/.claude/agents/pinned.md"
printf -- '---\nname: loose\n---\nmodel: in the body does not count\n' >"$HOME/.claude/agents/loose.md"

call() { printf '{"tool_name":"Agent","tool_input":{"prompt":"x"%s}}' "$1" | bash "$guard"; }
deny() { call "$1" | grep -q '"permissionDecision":"deny"' || { echo "FAIL want deny: $1"; exit 1; }; }
pass() {
  out=$(call "$1")
  [ -z "$out" ] || { echo "FAIL want pass: $1 -> $out"; exit 1; }
}

deny ''
deny ',"subagent_type":"general-purpose"'
deny ',"subagent_type":"Explore"'
deny ',"subagent_type":"pentest:xss-tester"'
deny ',"subagent_type":"loose"'
pass ',"subagent_type":"general-purpose","model":"haiku"'
pass ',"subagent_type":"pentest:xss-tester","model":"sonnet"'
pass ',"subagent_type":"pinned"'
pass ',"subagent_type":"fork"'
pass ',"subagent_type":"web-fetch"'
echo "agent-model-guard: ok"
