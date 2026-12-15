#!/usr/bin/env bash
# Test for ki: stub claude and freecode log their names; PATH holds nothing else but bash.
# Run: tools/ki.test.sh <built ki script>
set -euo pipefail
trap 'echo "FAIL at line $LINENO" >&2' ERR
script=$(realpath "${1:?usage: ki.test.sh <built ki script>}")
t=$(mktemp -d); trap 'rm -rf "$t"' EXIT
mkdir -p "$t/bin" "$t/sys"
ln -s "$(command -v bash)" "$t/sys/bash"
export LOG=$t/log
printf '#!/bin/sh\necho "claude${CLAUDECODE:-}" >>"$LOG"\nexit "${CLAUDE_RC:-0}"\n' >"$t/claude"
printf '#!/bin/sh\necho freecode >>"$LOG"\n' >"$t/bin/freecode"
chmod +x "$t/claude" "$t/bin/freecode"
mkdir -p "$t/state"
run() { rm -f "$LOG"; XDG_STATE_HOME=$t/state CLAUDECODE=1 PATH=$t/bin:$t/sys "$script" <<<"$1" >/dev/null; } # run <stdin>

# test_claude_ok: claude works, no freecode
cp "$t/claude" "$t/bin/claude"
CLAUDE_RC=0 run ""
[[ $(<"$LOG") == claude ]]

# test_claude_fails_enter: claude fails, Enter starts freecode
CLAUDE_RC=1 run ""
[[ $(<"$LOG") == $'claude\nfreecode' ]]

# test_fail_logged: the exit code lands in ki.log (CLAUDECODE=1 above also shows it is dropped)
grep -q 'claude rc=1$' "$t/state/ki.log"

# test_claude_fails_no: claude fails, n ends without freecode, exit 0
CLAUDE_RC=1 run "n"
[[ $(<"$LOG") == claude ]]

# test_no_claude: claude missing, Enter starts freecode at once
rm "$t/bin/claude"
run ""
[[ $(<"$LOG") == freecode ]]

echo ok
