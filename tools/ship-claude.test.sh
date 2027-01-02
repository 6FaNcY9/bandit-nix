#!/usr/bin/env bash
# Test for tools/ship-claude against throw-away repos: bare origin with main,
# a work clone with a dirty file and a feature commit. Run: tools/ship-claude.test.sh
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
t=$(mktemp -d); trap 'rm -rf "$t"' EXIT
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t GIT_CONFIG_GLOBAL=/dev/null
unset SHIP_SKIP
unset SHIP_AGAIN # set when ship-claude itself runs this test in its second try
git init -q --bare -b main "$t/origin.git"
git clone -q "$t/origin.git" "$t/work" 2>/dev/null
cd "$t/work"
echo a >f; git add f; git commit -qm base; git push -q origin main
git checkout -qb feat; echo b >g; git add g; git commit -qm feature; sha=$(git rev-parse HEAD)
git checkout -q main; echo dirty >f   # uncommitted work that must not leak
before=$(git -C "$t/origin.git" rev-parse main)

out=$("$here/ship-claude" --dry-run --repo "$t/work" "$sha")
wt=$(sed -n 's/^ready: .* in //p' <<<"$out")
grep -q "git -C .* push origin $(git -C "$wt" rev-parse HEAD):refs/heads/main" <<<"$out"
[[ $(git -C "$wt" show HEAD:g) == b ]]                  # feature landed
[[ $(git -C "$wt" show HEAD:f) == a ]]                  # dirty file did not
[[ $(git -C "$t/origin.git" rev-parse main) == "$before" ]]  # nothing pushed
[[ $(cat "$t/work/f") == dirty ]]                       # work tree untouched
git -C "$t/work" worktree remove --force "$wt"

# fake gpg: signs and verifies without a key; while $t/no-key exists it fails like a passphrase window that timed out
mkdir "$t/bin"
cat >"$t/bin/gpg" <<EOF
#!/usr/bin/env bash
cat >/dev/null
[[ ! -e $t/no-key ]] || { echo "Timeout" >&2; exit 2; }
if [[ " \$* " == *" --verify "* ]]; then
  echo "[GNUPG:] NEWSIG"; echo "[GNUPG:] GOODSIG 0000000000000000 t"; echo 'gpg: Good signature from "t"' >&2
else
  printf '%s\n' "-----BEGIN PGP SIGNATURE-----" "" "x" "-----END PGP SIGNATURE-----"; echo "[GNUPG:] SIG_CREATED " >&2
fi
EOF
# the builds before a deploy run on the lab: a fake ssh writes down what it is asked and fails for the word in $t/red;
# the fake nix here only copies the source and fails for anything else;
# stand-ins for the steps after the push, so that no test ever reaches the real sudo or lab-apply
cat >"$t/bin/nix" <<EOF
#!/usr/bin/env bash
[[ "\$*" == "flake archive --json --to ssh-ng://bandit-lab "* && ! -e $t/no-lab ]] || { echo "nix on the laptop: \$*" >&2; exit 1; }
echo '{"inputs":{},"path":"/nix/store/x-source"}'
EOF
cat >"$t/bin/ssh" <<EOF
#!/usr/bin/env bash
[[ "\$*" == *" bandit-lab nix "*" 'path:/nix/store/x-source#"* ]] || { echo "unexpected ssh: \$*" >&2; exit 1; }
cmd=\${!#}; echo "\${cmd#nix }" >>"$t/nix.log"
[[ ! -s $t/red || "\$*" != *"\$(cat "$t/red")"* ]]
EOF
for x in sudo lab-apply notify-send makoctl pw-play; do printf '#!/bin/sh\nexit 0\n' >"$t/bin/$x"; done
chmod +x "$t"/bin/*; PATH=$t/bin:$PATH

# --dry-run --deploy pushes nothing, sweeps nothing and leaves no worktree
out=$("$here/ship-claude" --dry-run --deploy --repo "$t/work" "$sha")
grep -qx "dry run: not pushed" <<<"$out"
[[ $(git -C "$t/origin.git" rev-parse main) == "$before" && $(git worktree list | wc -l) -eq 1 && ! -e $t/nix.log ]]
git rev-parse -q --verify refs/heads/feat >/dev/null

# --deploy: pushes once everything passed and removes its worktree,
# then sweeps: the shipped branch and its clean worktree go, its tip stays as an archive ref
git worktree add -q "$t/work/.worktrees/feat" feat
out=$("$here/ship-claude" --deploy --repo "$t/work" "$sha")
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
out=$("$t/alone/ship-claude" --deploy --repo "$t/work" "$sha2" 2>&1)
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

# ── --push: any other repository ──
git init -q --bare -b main "$t/o2.git"; git clone -q "$t/o2.git" "$t/w2" 2>/dev/null; cd "$t/w2"
echo a >f; git add f; git commit -qm base; git push -q origin HEAD
new() { git checkout -qb "$1" main; echo "$1" >"$1"; git add "$1"; git commit -qm "$1"; git rev-parse HEAD; git checkout -q main; }
remote_main() { git -C "$t/o2.git" rev-parse main; }
s() { "$here/ship-claude" --push --repo "$t/w2" "$@"; }
clean() { [[ $(git worktree list | wc -l) -eq 1 ]]; }
fail() { echo "$1" >&2; exit 1; }
export LIEFERN_NOTIZ=$t/notiz

# a merge commit, checked in the worktree; the checkout follows; a second run ships nothing
a=$(new a)
out=$(s --merge "Merge a" --check "[[ \$(cat a) == a && \$PWD != $t/w2 ]]" "$a")
grep -q "^pushed: " <<<"$out"
[[ $(git log -1 --format=%s origin/main) == "Merge a" && $(git rev-parse HEAD) == $(remote_main) && ! -e $LIEFERN_NOTIZ ]]; clean
before=$(remote_main); out=$(s --merge "Merge a" "$a")
grep -q "^already on main" <<<"$out"; [[ $(remote_main) == "$before" ]]; clean

# a red check pushes nothing
b=$(new b); if s --check false "$b" >/dev/null 2>&1; then fail "red check pushed"; fi
[[ $(remote_main) == "$before" ]]; clean

# a leftover half merge of what ships now goes, untracked files stay
echo mine >loose; git merge -q --no-ff --no-commit b >/dev/null
out=$(s --merge "Merge b" "$b")
grep -q "^removed a leftover merge" <<<"$out"
[[ ! -e .git/MERGE_HEAD && $(git rev-parse HEAD) == $(remote_main) && $(cat loose) == mine ]]; clean

# with one more change in it, unstaged or staged, the half merge stays; the ship counts, a note says so
c=$(new c); git merge -q --no-ff --no-commit c >/dev/null; echo own >>f
s --merge "Merge c" "$c" >/dev/null 2>&1
[[ -e .git/MERGE_HEAD && $(tail -1 f) == own && $(git log -1 --format=%s origin/main) == "Merge c" ]]; clean
grep -q "nicht nachgezogen" "$LIEFERN_NOTIZ"
git add f; s --merge "Merge c" "$c" >/dev/null 2>&1; [[ -e .git/MERGE_HEAD && $(tail -1 f) == own ]]
git show HEAD:f >f; git add f; s --merge "Merge c" "$c" >/dev/null # the change is gone: the next run tidies up
[[ ! -e .git/MERGE_HEAD && $(git rev-parse HEAD) == $(remote_main) ]]

# a leftover merge of something that is not on main stays
d=$(new d); e=$(new e); git merge -q --no-ff --no-commit d >/dev/null
s "$e" >/dev/null 2>&1; [[ $(cat .git/MERGE_HEAD) == "$d" ]]; git merge --abort

# someone else pushes in between: once more on the new main, both land; refused again: stop, never forced
git clone -q "$t/o2.git" "$t/w3" 2>/dev/null
cat >"$t/faster" <<EOF
cd $t/w3 && git pull -q --ff-only && date +%N >>other && git add other && git commit -qm other && git push -q origin HEAD
EOF
g=$(new g); out=$(s --check "[[ -n \${SHIP_AGAIN:-} ]] || bash $t/faster" "$g" 2>&1)
grep -q "^main moved meanwhile" <<<"$out"
git show origin/main:other >/dev/null; [[ $(git show origin/main:g) == g ]]; clean
h=$(new h); if s --check "bash $t/faster" "$h" >/dev/null 2>&1; then fail "refused push accepted"; fi
[[ $(git -C "$t/o2.git" log -1 --format=%s main) == other ]]; clean

# no signature, no push, for a merge and for a pick; a dry run pushes nothing either
i=$(new i); before=$(remote_main); touch "$t/no-key"
if s "$i" >/dev/null 2>&1; then fail "unsigned pick pushed"; fi
if s --merge "Merge i" "$i" >/dev/null 2>&1; then fail "unsigned merge pushed"; fi
git config commit.gpgsign true # as on the laptop: a dry run asks for no signature anyway
s --dry-run "$i" >/dev/null; s --dry-run --merge "Merge i" "$i" >/dev/null
git config --unset commit.gpgsign; rm "$t/no-key"
[[ $(remote_main) == "$before" ]]; clean

# a failing step in the middle of the check counts, a commit made by the check is not pushed
if s --check $'false\ntrue' "$i" >/dev/null 2>&1; then fail "half red check pushed"; fi
s --check 'git commit -q --allow-empty -m sneaked' "$i" >/dev/null 2>&1
[[ $(git log -1 --format=%s origin/main) == i ]]; clean

# HEAD means the caller's commit
git merge -q --ff-only origin/main; new j >/dev/null; git checkout -q j
s HEAD >/dev/null 2>&1; [[ $(git show origin/main:j) == j ]]; git checkout -q main

# an ignored file that main now brings along is not overwritten; the ship counts, a note says so
git merge -q --ff-only origin/main; k=$(new k); echo k >>.git/info/exclude; echo mywork >k; : >"$LIEFERN_NOTIZ"
s "$k" >/dev/null 2>&1; [[ $(cat k) == mywork && $(git show origin/main:k) == k ]]; grep -q "nicht nachgezogen" "$LIEFERN_NOTIZ"
rm k; git merge -q --ff-only origin/main

# shipped, then reverted or changed on main: a rerun leaves that alone
l=$(new l); s "$l" >/dev/null 2>&1; git revert --no-edit HEAD >/dev/null; git push -q origin HEAD; before=$(remote_main)
out=$(s "$l"); grep -q "^was on main before" <<<"$out"; [[ $(remote_main) == "$before" ]]
echo changed >j; git commit -qam "j changed"; git push -q origin HEAD; before=$(remote_main)
s j >/dev/null; [[ $(remote_main) == "$before" ]]; clean

# a conflicting merge says why it failed
git checkout -qb m HEAD~1; echo other >j; git commit -qam m; git checkout -q main
if out=$(s --merge "Merge m" m 2>&1); then fail "conflict pushed"; fi
grep -q "CONFLICT" <<<"$out"; [[ $(remote_main) == "$before" ]]; clean

# own unpushed commit on main: a leftover merge stays, because the checkout cannot follow anyway
n=$(new n); git commit -q --allow-empty -m own; git merge -q --no-ff --no-commit n >/dev/null
s "$n" >/dev/null 2>&1; [[ -e .git/MERGE_HEAD ]]
cd "$t/work"

# bad sha: fails and leaves no worktree behind
if "$here/ship-claude" --dry-run --repo "$t/work" deadbeef 2>/dev/null; then echo "bad sha accepted" >&2; exit 1; fi
[[ $(git -C "$t/work" worktree list | wc -l) -eq 1 ]]

# the builds before a deploy
git checkout -qb feat3; echo d >i; git add i; git commit -qm feature3; sha3=$(git rev-parse HEAD); git checkout -q main
before=$(git -C "$t/origin.git" rev-parse main)
# one red build, check or evaluation, early or late in the list: nothing is pushed and no worktree stays
for red in bandit-lab.config.system.build.toplevel checks.x86_64-linux.lab-vm checks.x86_64-linux.sops-isolation bandit-ci.config.system.build.toplevel; do
  echo "$red" >"$t/red"
  if "$here/ship-claude" --deploy --repo "$t/work" "$sha3" >/dev/null 2>&1; then fail "pushed with red $red"; fi
  [[ $(git -C "$t/origin.git" rev-parse main) == "$before" && $(git worktree list | wc -l) -eq 1 ]]
done
: >"$t/red"
# the lab cannot be reached: nothing is pushed
touch "$t/no-lab"
if "$here/ship-claude" --deploy --repo "$t/work" "$sha3" >/dev/null 2>&1; then fail "pushed without the lab"; fi
[[ $(git -C "$t/origin.git" rev-parse main) == "$before" && $(git worktree list | wc -l) -eq 1 ]]; rm "$t/no-lab"
# a skipped check is not run and is named again at the end; the others run
: >"$t/nix.log"; out=$(SHIP_SKIP="lab-vm" "$here/ship-claude" --repo "$t/work" "$sha3" 2>/dev/null)
grep -A1 "^ready: " <<<"$out" | grep -qx "NOT CHECKED (SHIP_SKIP): lab-vm"
if grep -q "lab-vm" "$t/nix.log"; then fail "skipped check ran"; fi
grep -q "checks.x86_64-linux.lab-update' " "$t/nix.log"
git worktree remove --force "$(sed -n 's/^ready: .* in //p' <<<"$out")"
# all green: 1 build and 13 checks, 6 evaluations, then the push; nothing about skipping
: >"$t/nix.log"; out=$("$here/ship-claude" --deploy --repo "$t/work" "$sha3" 2>/dev/null)
grep -q "^pushed: " <<<"$out"; if grep -q "NOT CHECKED" <<<"$out"; then fail "nothing was skipped"; fi
[[ $(grep -c "^build " "$t/nix.log") -eq 14 && $(grep -c "^eval " "$t/nix.log") -eq 6 ]]
[[ $(git -C "$t/origin.git" show main:i) == d ]]
# a commit made by --check is not what was verified: it is not pushed
git checkout -qb feat4; echo e >k; git add k; git commit -qm feature4; sha4=$(git rev-parse HEAD); git checkout -q main
"$here/ship-claude" --deploy --check 'git commit -q --allow-empty -m sneaked' --repo "$t/work" "$sha4" >/dev/null 2>&1
[[ $(git -C "$t/origin.git" log -1 --format=%s main) == feature4 ]]

# the lab checks here are exactly the ones the CI workflow leaves out
ci=$(sed -n '/removeAttrs cs \[/,/\]/p' "${CI_WORKFLOW:-$here/../.github/workflows/test-nixos-config.yml}" | grep -o '"[a-z-]*"' | tr -d '"' | sort)
ours=$(sed -n '/lab_checks=(/,/)$/p' "$here/ship-claude" | grep -oE '[a-z]+(-[a-z]+)+' | sort)
[[ -n $ci ]]; diff <(echo "$ci") <(echo "$ours")
# and the systems evaluated one by one are the ones the check output-evaluation names
soll=$(sed -n '/ output-evaluation = let/,/});/p' "${FLAKE_NIX:-$here/../flake.nix}" | sed -n 's/.*self\.nixosConfigurations\.\(.*\)\.drvPath;/\1/p' |
  sed 's/\${repoConfig\.workstation\.username}/vino/' | sort)
ist=$(sed -n '/ outputs=(/,/)$/p' "$here/ship-claude" | grep -oE 'bandit[a-zA-Z.-]+' | sort)
[[ $(wc -l <<<"$soll") -eq 6 ]]; diff <(echo "$soll") <(echo "$ist")
echo ok
