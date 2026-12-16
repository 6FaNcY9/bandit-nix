#!/usr/bin/env bash
# Self-check for claude-hooks-liefern in dry-run mode (-n): drift detection and the commit's tests.
# Run: tools/claude-hooks-liefern.test.sh
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
t=$(mktemp -d)
trap 'rm -rf "$t"' EXIT
r=$t/repo live=$t/live
mkdir -p "$r/tools/claude-hooks" "$live"
printf '#!/usr/bin/env bash\necho hi\n' >"$r/tools/claude-hooks/a.sh"
printf 'x() { :; }\n' >"$r/tools/claude-hooks/lib-x.sh"
printf '#!/usr/bin/env bash\nexit 0\n' >"$r/tools/claude-hooks/a.test.sh"
g() { git -C "$r" -c user.name=t -c user.email=t@t -c commit.gpgsign=false "$@"; }
g init -q && g add . && g commit -qm green
run() { CLAUDE_HOOKS_REPO=$r CLAUDE_HOOKS_LIVE=$live bash "$here/claude-hooks-liefern" -n "$r" "$(g rev-parse HEAD)"; }
fail=0

cp "$r"/tools/claude-hooks/* "$live"/
run >/dev/null || { echo "FAIL: identical live must pass"; fail=1; }

rm "$live/lib-x.sh" # first install: a missing live file is fine
run >/dev/null || { echo "FAIL: missing live file must pass"; fail=1; }
cp "$r/tools/claude-hooks/lib-x.sh" "$live"/

echo edited >>"$live/a.sh"
out=$(run 2>&1) && { echo "FAIL: drift must abort"; fail=1; }
grep -q 'DRIFT: a.sh' <<<"$out" || { echo "FAIL: drift not named: $out"; fail=1; }
cp "$r/tools/claude-hooks/a.sh" "$live"/

printf '#!/usr/bin/env bash\nexit 1\n' >"$r/tools/claude-hooks/a.test.sh"
g commit -qam red
cp "$r"/tools/claude-hooks/* "$live"/
out=$(run 2>&1) && { echo "FAIL: red test must abort"; fail=1; }
grep -q 'Test rot: a.test.sh' <<<"$out" || { echo "FAIL: red test not named: $out"; fail=1; }

[ $fail = 0 ] && echo "ok: claude-hooks-liefern -n, 4 checks"
exit $fail
