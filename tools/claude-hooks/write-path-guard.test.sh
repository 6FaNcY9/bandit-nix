#!/usr/bin/env bash
# Self-check for write-path-guard.sh: bash hooks/write-path-guard.test.sh
set -uo pipefail
export GUARD_AUDIT_LOG=/dev/null
g="$(dirname "$0")/write-path-guard.sh"; fail=0; n=0
dec() { jq -cn --arg f "$1" '{tool_input:{file_path:$f}}' | bash "$g" | jq -r '.hookSpecificOutput.permissionDecision // empty'; }
want() { got=$(dec "$2"); n=$((n+1)); [ "${got:-allow}" = "$1" ] || { echo "FAIL want '$1' got '${got:-allow}': $2"; fail=1; }; }

# deny: credential / key stores
for f in '/home/u/.ssh/id_rsa' '/home/u/.ssh/config' '/home/u/.config/sops/age/keys.txt' \
  '/home/u/.config/gh/hosts.yml' '/home/u/.claude/.credentials.json' '/home/u/.git-credentials' \
  '/home/u/.netrc' 'secrets/bandit.age' '/x/msg.age'; do want deny "$f"; done

# ask: broader secret-ish
for f in '/proj/.env' '/proj/.env.local' '/proj/tls.key' '/proj/cert.pem' \
  '/proj/secrets/db.yaml' '/proj/secrets.nix'; do want ask "$f"; done

# allow: normal files that only look similar
for f in '/proj/src/main.rs' '/proj/README.md' '/home/u/.claude/hooks/x.sh' \
  '/proj/.ssh_notes.md' '/proj/keyboard.ts' '/proj/notes.md'; do want allow "$f"; done

# notebook_path path is also checked
nb=$(jq -cn '{tool_input:{notebook_path:"/home/u/.ssh/evil.ipynb"}}' | bash "$g" | jq -r '.hookSpecificOutput.permissionDecision // empty')
n=$((n+1)); [ "$nb" = deny ] || { echo "FAIL want deny got '${nb:-allow}': notebook_path"; fail=1; }

[ $fail = 0 ] && echo "ok: write-path-guard, $n checks" || exit 1
