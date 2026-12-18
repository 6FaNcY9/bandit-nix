#!/usr/bin/env bash
# Test for tools/mc against a throw-away repo (bare origin + clone), a fake lab (MC_SSH) and the real liefern.
# Run: tools/mc.test.sh
set -euo pipefail
trap 'echo "FAIL at line $LINENO" >&2' ERR
here=$(cd "$(dirname "$0")" && pwd)
t=$(realpath "$(mktemp -d)")
trap '[[ -n ${KEEP:-} ]] || rm -rf "$t"' EXIT
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t GIT_CONFIG_GLOBAL=/dev/null
export MC_REPO=$t/work MC_SKRIPTE=$t/skripte LIEFERN_DIR=$t/liefern MC_SSH=$t/bin/fake-ssh
mkdir -p "$t/bin"
# #!$BASH, not /usr/bin/env: the Nix build sandbox has no /usr/bin/env (flake check mc).
printf '#!%s\nexec %q %q "$@"\n' "$BASH" "$BASH" "$here/liefern" >"$t/bin/liefern"
chmod +x "$t/bin/liefern"
# Fake lab: one line per call in $t/ssh.log; `test -d /srv/minecraft` fails when $t/no-world exists.
cat >"$t/bin/fake-ssh" <<EOF
#!$BASH
shift
echo "\$*" >>"$t/ssh.log"
[[ "\$*" == "test -d /srv/minecraft" && -e "$t/no-world" ]] && exit 1
exit 0
EOF
chmod +x "$t/bin/fake-ssh"
export PATH=$t/bin:$PATH
mc() { bash "$here/mc" "$@" || return; }
has() { grep -Eq -- "$1" <<<"$out" || { echo "no line matches: $1" >&2 && return 1; }; }

git init -q --bare -b main "$t/origin.git"
git clone -q "$t/origin.git" "$MC_REPO" 2>/dev/null
mkdir -p "$MC_REPO/hosts/bandit-lab"
printf '{\n  x = 1;\n  minecraft = false;\n}\n' >"$MC_REPO/hosts/bandit-lab/default.nix"
git -C "$MC_REPO" add -A && git -C "$MC_REPO" commit -qm init && git -C "$MC_REPO" push -q origin main

# help: no args, --hilfe; unknown word exits 2
out=$(mc) && has '^  mc an '
out=$(mc --hilfe) && has 'Welt wird nie gelöscht'
rc=0 && mc kaputt 2>/dev/null || rc=$?
((rc == 2))

# status: off, nothing queued
out=$(mc status) && has '^Minecraft: AUS' && has '^Auf dem Lab läuft: nichts'

# aus while off: nothing to do, no branch
out=$(mc aus) && has 'schon aus'
no_branch() { ! git -C "$MC_REPO" rev-parse -q --verify "refs/heads/$1" >/dev/null; }
no_branch mc-aus

# an without the world on the lab: refused, no branch, nothing queued
touch "$t/no-world"
rc=0 && mc an 2>/dev/null || rc=$?
((rc == 1)) && no_branch mc-an
rm "$t/no-world"

# an: branch with exactly the switch flipped, script + liefern entry
out=$(mc an) && has 'tippen: liefern'
git -C "$MC_REPO" show mc-an:hosts/bandit-lab/default.nix | grep -q '^  minecraft = true;$'
[[ $(git -C "$MC_REPO" diff --numstat origin/main mc-an) == $'1\t1\thosts/bandit-lab/default.nix' ]]
grep -qF "cd \"$MC_REPO\"" "$MC_SKRIPTE/mc-an.sh"
grep -qF "ship-claude\" --deploy --repo \"$MC_REPO\" $(git -C "$MC_REPO" rev-parse --short mc-an)" "$MC_SKRIPTE/mc-an.sh"
out=$(liefern -n) && has 'Minecraft wieder an'
out=$(mc status) && has '^Vorbereitet: mc-an'

# a second an (or aus) while mc-an waits: refused
rc=0 && mc an 2>/dev/null || rc=$?
((rc == 1))

# after the ship (origin/main has true) status says AN and aus prepares mc-aus
git -C "$MC_REPO" push -q origin mc-an:main
git -C "$MC_REPO" worktree remove "$MC_REPO/.worktrees/mc-an" && git -C "$MC_REPO" branch -qD mc-an
out=$(mc status) && has '^Minecraft: AN'
out=$(mc aus) && has 'tippen: liefern'
git -C "$MC_REPO" show mc-aus:hosts/bandit-lab/default.nix | grep -q '^  minecraft = false;$'

echo "mc: all tests passed"
