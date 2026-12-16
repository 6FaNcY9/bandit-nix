#!/usr/bin/env bash
# PreToolUse Bash: the hard stop for destructive commands (prompt-gate.py only gives context).
# deny: rm -rf in any flag form, mkfs, wipefs, shred, dd of=/dev, > /dev/disk, chmod -R 777 /..., forkbomb, git clean -f
# ask:  git push --force / +refspec / to main|master
# Matches after any non-word char too: quotes, (, xargs, -exec, ssh '...', bash -c "...".
cmd=$(jq -r '.tool_input.command // empty' 2>/dev/null) || exit 0
[ -z "$cmd" ] && exit 0
D='(^|[^[:alnum:]_.-])'
. "$(dirname "$0")/lib-audit.sh"
out() { audit_log bash-guard "$1" "$2"; jq -cn --arg d "$1" --arg r "$2" '{hookSpecificOutput:{hookEventName:"PreToolUse",permissionDecision:$d,permissionDecisionReason:$r}}'; exit 0; }

rmflags=$(printf '%s' "$cmd" | grep -oE "${D}rm([[:space:]]+-[[:alnum:]-]+)+" | tr '\n' ' ')
if grep -qE -- '(-[[:alnum:]]*[rR]|--recursive)' <<<"$rmflags" && grep -qE -- '(-[[:alnum:]]*f|--force)' <<<"$rmflags"; then
  out deny "Potentially destructive command blocked by safety hook (rm -rf)"
fi
if printf '%s' "$cmd" | grep -qE "${D}(mkfs([.[:space:]]|$)|wipefs([[:space:]]|$)|shred([[:space:]]|$)|dd[[:space:]][^;&|]*of=/dev/)|>[[:space:]]*/dev/(sd|nvme|mmcblk|vd|hd)|chmod[[:space:]]+(-[[:alnum:]]*R[[:alnum:]]*[[:space:]]+)(0?777|a\+rwx)[[:space:]]+/|:\(\)[[:space:]]*\{|${D}git([[:space:]]+-C[[:space:]]+[^[:space:]]+)?[[:space:]]+clean[[:space:]][^;&|]*-[[:alnum:]]*f"; then
  out deny "Potentially destructive command blocked by safety hook"
fi
if printf '%s' "$cmd" | grep -qE "git([[:space:]]+-C[[:space:]]+[^[:space:]]+)?[[:space:]]+push[^;&|]*([[:space:]](--force|-f)([[:space:]]|$)|[[:space:]]\+[^[:space:]]|[[:space:]](origin[[:space:]]+)?(main|master)([[:space:]]|$))"; then
  out ask "Confirm force-push or direct push to main/master"
fi
exit 0
