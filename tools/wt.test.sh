#!/usr/bin/env bash
# Test for tools/wt against throw-away repos: a bare origin with main and a work clone. Run: tools/wt.test.sh
set -euo pipefail
trap 'echo "FAIL at line $LINENO" >&2' ERR
here=$(cd "$(dirname "$0")" && pwd)
t=$(realpath "$(mktemp -d)")
pid=
trap '[[ -z $pid ]] || kill "$pid" 2>/dev/null; rm -rf "$t"' EXIT
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t GIT_CONFIG_GLOBAL=/dev/null
# The helpers return their failure instead of dying inside, so the ERR trap names the line of the check.
wt() { bash "$here/wt" "$@" || return; }
commit() { { echo "$2" >"$1/$2" && git -C "$1" add "$2" && git -C "$1" commit -qm "$2"; } || return; } # commit DIR NAME
has() { grep -Eq -- "$1" <<<"$out" || { echo "no line matches: $1" >&2 && return 1; }; }                # a line of $out
branch() { git -C "$w" rev-parse -q --verify "refs/heads/$1" >/dev/null || return; }
no() { if "$@"; then return 1; fi; } # errexit skips "! cmd" and all but the last of "a && b": one check per line
archived() { git -C "$w" for-each-ref --format='%(objectname)' "refs/archive/*/$1"; }

w=$t/work
git init -q --bare -b main "$t/origin.git"
git clone -q "$t/origin.git" "$w" 2>/dev/null
commit "$w" base
git -C "$w" push -q origin main
cd "$w"

# new: path (/ becomes -), branch from origin/main, last line of stdout is the path, .worktrees/ gets ignored
p=$(wt new feat/one 2>/dev/null)
[[ $p == "$w/.worktrees/feat-one" && $(git -C "$p" symbolic-ref --short HEAD) == feat/one ]]
[[ $(git -C "$p" rev-parse HEAD) == "$(git rev-parse origin/main)" ]]
[[ $(grep -cx '.worktrees/' "$w/.git/info/exclude") == 1 && -z $(git status --porcelain) ]]
# from inside a worktree: still under the main checkout, and the rule is neither doubled nor written elsewhere
p2=$(cd "$p" && wt new two 2>/dev/null)
[[ $p2 == "$w/.worktrees/two" && -f $p/.git && $(grep -cx '.worktrees/' "$w/.git/info/exclude") == 1 ]]
[[ -z $(git -C "$p" status --porcelain) ]]
# a repo that ignores .worktrees/ itself keeps its exclude file; without origin the base is HEAD; BASE can be given
git init -q -b main "$t/other"
commit "$t/other" first
echo .worktrees/ >"$t/other/.gitignore"
git -C "$t/other" add .gitignore
git -C "$t/other" commit -qm ignore
p3=$(cd "$t/other" && wt new x 2>/dev/null)
[[ $(git -C "$p3" rev-parse HEAD) == "$(git -C "$t/other" rev-parse HEAD)" ]]
no grep -q worktrees "$t/other/.git/info/exclude"
p4=$(cd "$t/other" && wt new y HEAD~1 2>/dev/null)
[[ $(git -C "$p4" rev-parse HEAD) == "$(git -C "$t/other" rev-parse HEAD~1)" ]]
no wt bogus 2>/dev/null
(cd "$t" && no wt list 2>/dev/null) # not a repository

# One branch per state. feat/one: an own commit. two: never committed to. merged, dirty, inuse: on origin/main
# by fast-forward. picked: on origin/main only as a cherry-pick (another sha). Two detached worktrees.
commit "$p" one
for b in merged dirty inuse; do
  d=$(wt new $b 2>/dev/null)
  commit "$d" $b
  git push -q origin $b:main
done
echo x >"$w/.worktrees/dirty/untracked"
(cd "$w/.worktrees/inuse" && exec sleep 300) &
pid=$!
until [[ $(readlink "/proc/$pid/cwd") == "$w/.worktrees/inuse" ]]; do sleep 0.05; done
d=$(wt new picked 2>/dev/null)
commit "$d" picked
picked=$(git rev-parse picked)
git merge -q --ff-only origin/main
commit "$w" other
git cherry-pick picked >/dev/null
git push -q origin main
[[ $(git rev-parse origin/main) != "$picked" ]]
no git merge-base --is-ancestor picked origin/main
# squashed: two commits, on origin/main only as one squash commit (git cherry sees neither)
d=$(wt new squashed 2>/dev/null)
commit "$d" sq1
commit "$d" sq2
git merge -q --squash squashed >/dev/null
git commit -qm squash
git push -q origin main
[[ $(git cherry origin/main squashed | grep -c '^+') == 2 ]]
git worktree add -q --detach "$t/det" origin/main
git worktree add -q --detach "$t/detopen" origin/main
commit "$t/detopen" detopen

# list: state, date, branch, worktree
out=$(wt list)
has "^open 1 +[0-9-]{10}  feat/one +$w/.worktrees/feat-one$"
has "^new +[0-9-]{10}  two +$w/.worktrees/two$"
has "^done +[0-9-]{10}  merged +$w/.worktrees/merged$"
has "^done +[0-9-]{10}  picked +$w/.worktrees/picked$"
has "^done +[0-9-]{10}  squashed +$w/.worktrees/squashed$"
has "^done dirty +[0-9-]{10}  dirty +$w/.worktrees/dirty$"
has "^base +[0-9-]{10}  main +$w$"
has "^done +[0-9-]{10}  \(detached\) +$t/det$"
has "^open 1 +[0-9-]{10}  \(detached\) +$t/detopen$"
[[ $(wc -l <<<"$out") == 10 ]]

# sweep without --apply: says what would go and why the rest stays, changes nothing
refs=$(git for-each-ref)
out=$(wt sweep)
has "^would remove  merged  $w/.worktrees/merged$"
has "^would remove  picked  $w/.worktrees/picked$"
has "^would remove  squashed  $w/.worktrees/squashed$"
has "^would remove  detached/det  $t/det$"
has "^open  feat/one  $p$"
has "^skip \(dirty\)  dirty  "
has "^skip \(in use\)  inuse  "
has "^skip \(own commits\)  detached/detopen  "
has "^keep \(base branch\)  main$"
[[ $(tail -n 1 <<<"$out") == "== work: would remove 4, skipped 3, open 1, new 1" ]]
[[ $(git for-each-ref) == "$refs" && $(git worktree list | wc -l) == 10 && -d $t/det ]]

# sweep --apply: done branches and their clean worktrees go, each tip stays as an archive ref
out=$(wt sweep --apply --base origin/main)
[[ $(tail -n 1 <<<"$out") == "== work: removed 4, skipped 3, open 1, new 1" ]]
has "^removed  picked  "
no branch merged
no branch picked
no branch squashed
[[ ! -e $w/.worktrees/merged && ! -e $w/.worktrees/picked && ! -e $t/det ]]
[[ $(archived picked) == "$picked" && -n $(archived merged) && -n $(archived squashed) && -n $(archived detached/det) ]]
# kept: dirty (with its file), in use, open, new, the detached one with a commit, the main checkout
for b in dirty inuse feat/one two main; do branch "$b"; done
[[ $(<"$w/.worktrees/dirty/untracked") == x && -d $w/.worktrees/inuse && -d $p && -d $p2 && -d $t/detopen ]]
[[ -z $(archived dirty) && -z $(archived inuse) && $(git worktree list | wc -l) == 6 ]]

# once clean and left alone, they go with the next sweep; a failed removal would give exit 1
rm "$w/.worktrees/dirty/untracked"
kill "$pid"
wait "$pid" 2>/dev/null || true
pid=
out=$(wt sweep --apply)
[[ $(tail -n 1 <<<"$out") == "== work: removed 2, skipped 1, open 1, new 1" ]]
no branch dirty
no branch inuse
[[ ! -e $w/.worktrees/dirty && ! -e $w/.worktrees/inuse ]]

# restore: the branch is back at its old tip; an unknown name fails
git update-ref refs/archive/2000-01-01/picked origin/main # an older archive of the same name: the newest wins
out=$(wt restore picked)
[[ $(git rev-parse picked) == "$picked" && $out == "restored picked from refs/archive/"*"/picked;"* ]]
no wt restore nope 2>/dev/null

# the same branch name shipped twice on one day: both tips stay, restore takes the newer one
git worktree add -q "$w/.worktrees/picked" picked
commit "$w/.worktrees/picked" again
again=$(git rev-parse picked)
git merge -q --no-edit picked
git push -q origin main
sleep 1.1
wt sweep --apply >/dev/null
no branch picked
[[ $(archived picked | grep -cxe "$picked" -e "$again") == 2 ]]
wt restore picked >/dev/null
[[ $(git rev-parse picked) == "$again" ]]

# help works outside any git repo and changes nothing
out=$(cd / && wt --hilfe)
[[ $(head -1 <<<"$out") == "wt – "* && $out == *"Beispiel: wt new"* ]]
echo ok
