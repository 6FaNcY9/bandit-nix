#!/usr/bin/env bash
# Test for tools/ship-claude against throw-away repos: bare origin with main,
# a work clone with a dirty file and a feature commit. Run: tools/ship-claude.test.sh
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
t=$(mktemp -d); trap 'rm -rf "$t"' EXIT
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t GIT_CONFIG_GLOBAL=/dev/null
git init -q --bare -b main "$t/origin.git"
git clone -q "$t/origin.git" "$t/work" 2>/dev/null
cd "$t/work"
echo a >f; git add f; git commit -qm base; git push -q origin main
git checkout -qb feat; echo b >g; git add g; git commit -qm feature; sha=$(git rev-parse HEAD)
git checkout -q main; echo dirty >f   # uncommitted work that must not leak
before=$(git -C "$t/origin.git" rev-parse main)

out=$("$here/ship-claude" --dry-run --repo "$t/work" "$sha")
grep -q "git -C .* push origin HEAD:main" <<<"$out"
wt=$(sed -n 's/^ready: .* in //p' <<<"$out")
[[ $(git -C "$wt" show HEAD:g) == b ]]                  # feature landed
[[ $(git -C "$wt" show HEAD:f) == a ]]                  # dirty file did not
[[ $(git -C "$t/origin.git" rev-parse main) == "$before" ]]  # nothing pushed
[[ $(cat "$t/work/f") == dirty ]]                       # work tree untouched
git -C "$t/work" worktree remove --force "$wt"

# --deploy: pushes once everything passed and removes its worktree (lab-apply is skipped in a dry run),
# then sweeps: the shipped branch and its clean worktree go, its tip stays as an archive ref
git worktree add -q "$t/work/.worktrees/feat" feat
out=$("$here/ship-claude" --dry-run --deploy --repo "$t/work" "$sha")
grep -q "^pushed: " <<<"$out"
[[ $(git -C "$t/origin.git" show main:g) == b ]]         # the feature is on origin/main now
[[ $(git -C "$t/work" worktree list | wc -l) -eq 1 ]]   # and no worktree is left, neither its own nor the branch's
[[ $(cat "$t/work/f") == dirty ]]                       # work tree untouched
grep -q "^removed  feat  " <<<"$out"
if git rev-parse -q --verify refs/heads/feat >/dev/null; then echo "shipped branch not swept" >&2; exit 1; fi
[[ $(git for-each-ref --format='%(objectname)' 'refs/archive/*/feat') == "$sha" ]]

# a failing sweep (here: no wt next to the script) warns and does not fail the ship
git checkout -qb feat2; echo c >h; git add h; git commit -qm feature2; sha2=$(git rev-parse HEAD); git checkout -q main
mkdir "$t/alone"; cp "$here/ship-claude" "$t/alone/"
out=$("$t/alone/ship-claude" --dry-run --deploy --repo "$t/work" "$sha2" 2>&1)
grep -q "^pushed: " <<<"$out"
grep -q "^warning: wt sweep failed" <<<"$out"
[[ $(git -C "$t/origin.git" show main:h) == c ]]
git rev-parse -q --verify refs/heads/feat2 >/dev/null

# already on main (the shipped copy has another sha): success, nothing pushed, no worktree left
before=$(git -C "$t/origin.git" rev-parse main)
out=$("$here/ship-claude" --dry-run --deploy --repo "$t/work" "$sha")
grep -q "^already on main" <<<"$out"
[[ $(git -C "$t/origin.git" rev-parse main) == "$before" ]]
[[ $(git -C "$t/work" worktree list | wc -l) -eq 1 ]]

# bad sha: fails and leaves no worktree behind
if "$here/ship-claude" --dry-run --repo "$t/work" deadbeef 2>/dev/null; then echo "bad sha accepted" >&2; exit 1; fi
[[ $(git -C "$t/work" worktree list | wc -l) -eq 1 ]]
echo ok
