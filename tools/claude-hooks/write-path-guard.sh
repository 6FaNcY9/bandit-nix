#!/usr/bin/env bash
# PreToolUse guard for Write/Edit/MultiEdit/NotebookEdit: prevention BEFORE the write lands
# (a post-write hook cannot un-overwrite a secret). Enforced in every permission mode.
# deny: credential/key stores the agent never has a reason to write.
# ask:  broader secret-ish files (.env, *.key, *.pem, secrets dirs).
# Test: bash ~/.claude/hooks/write-path-guard.test.sh
in=$(cat)
f=$(jq -r '.tool_input.file_path // .tool_input.notebook_path // empty' <<<"$in")
[ -z "$f" ] && exit 0
. "$(dirname "$0")/lib-audit.sh"
out() { audit_log write-path-guard "$1" "$2"; jq -cn --arg d "$1" --arg r "$2" '{hookSpecificOutput:{hookEventName:"PreToolUse",permissionDecision:$d,permissionDecisionReason:$r}}'; exit 0; }

if printf '%s' "$f" | grep -qE '(^|/)[.]ssh/|(^|/)[.]config/sops/age/|(^|/)[.]config/gh/|(^|/)[.]claude/[.]credentials[.]json$|(^|/)[.]git-credentials$|(^|/)[.]netrc$|[.]age$'; then
  out deny "write-path-guard: $f ist ein Schluessel-/Credential-Store. Schreiben blockiert; Secrets legt vino selbst an (sops-nix)."
fi
if printf '%s' "$f" | grep -qE '(^|/)[.]env([.]|$)|[.](key|pem)$|(^|/)(secrets([.]nix)?|[.]secrets?)(/|$)'; then
  out ask "write-path-guard: $f koennte Secrets enthalten; vor dem Schreiben bestaetigen."
fi
exit 0
