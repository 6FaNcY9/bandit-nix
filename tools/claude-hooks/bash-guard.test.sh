#!/usr/bin/env bash
set -uo pipefail
export GUARD_AUDIT_LOG=/dev/null
h="$(dirname "$0")/bash-guard.sh"; fail=0; n=0
dec() { jq -n --arg c "$1" '{tool_input:{command:$c}}' | bash "$h" | jq -r '.hookSpecificOutput.permissionDecision // empty'; }
want() { got=$(dec "$2"); n=$((n+1)); [ "$got" = "$1" ] || { echo "FAIL want '${1:-allow}' got '${got:-allow}': $2"; fail=1; }; }
for c in 'rm -rf /tmp/x' 'sudo rm -fr x' 'rm -r -f x' 'rm --recursive --force x' 'bash -c "rm -rf x"' \
  'ls | xargs rm -rf' 'find . -exec rm -rf {} +' "ssh pi 'mkfs.ext4 /dev/sda1'" 'dd of=/dev/sdc if=x.img' \
  'echo x > /dev/sda' 'chmod -R 777 /' 'chmod -R 777 /etc' ':(){ :|:& };:' 'git clean -fd' 'git -C /x clean -xfd' \
  'wipefs -a /dev/sdb' 'shred -u f'; do want deny "$c"; done
for c in 'rm -r build' 'rm -f x' 'rm x' 'git status' 'dd if=x of=out.img' 'chmod -R 755 ./x' 'ls -rf' \
  'grep -rf pats .' 'git push origin feat' 'git push --force-with-lease origin feat' 'git clean -n'; do want "" "$c"; done
for c in 'git push --force' 'git push -f origin feat' 'git push origin main' 'git push origin +feat' 'git -C /x push origin master'; do
  want ask "$c"; done
[ $fail = 0 ] && echo "ok: $n checks" || exit 1
