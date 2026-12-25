#!/usr/bin/env bash
# Test for tools/gleich with a stub nix and an own repo. Run: tools/gleich.test.sh
set -euo pipefail
trap 'echo "FAIL at line $LINENO" >&2' ERR
here=$(cd "$(dirname "$0")" && pwd)
t=$(mktemp -d)
trap 'rm -rf "$t"' EXIT
export T=$t HOME=$t/home XDG_CACHE_HOME=$t/cache GIT_CONFIG_GLOBAL=/dev/null
mkdir -p "$HOME" "$t/stub" "$t/repo"
# the "system" of a commit is the content of its file `nix`; KAPUTT=<host> fails like an evaluation error
cat >"$t/stub/nix" <<'EOF'
#!/usr/bin/env bash
[[ $1 == eval && ! -e $T/laeuft ]] || { echo "two at once or not eval" >&2; exit 9; }
touch "$T/laeuft"; trap 'rm "$T/laeuft"' EXIT
ziel=${*: -1}; echo "$ziel" >>"$T/log"
rev=${ziel#*rev=}; rev=${rev%%&*}
if [[ -n ${KAPUTT:-} && $ziel == *"$KAPUTT"* ]]; then printf 'error: kaputt hier\n' >&2; exit 1; fi
[[ -z ${LEER:-} ]] || exit 0
printf '/nix/store/%s-%s.drv' "$(git -C "$T/repo" show "$rev:nix")" "$(cksum <<<"${ziel#*#}" | cut -d' ' -f1)"
EOF
chmod +x "$t/stub/nix"
export PATH=$t/stub:$PATH
cd "$t/repo"
g() { git -c user.name=t -c user.email=t@example.org -c commit.gpgsign=false "$@"; }
g init -q -b main; echo eins >nix; g add .; g commit -qm eins
echo doku >README; g add .; g commit -qm doku
echo zwei >nix; g commit -qam zwei
gleich() { bash "$here/gleich" "$@"; }
rc() { local r=0; "$@" >"$t/aus" 2>"$t/err" || r=$?; echo "$r"; }

[[ $(gleich --hilfe | head -n 1) == "gleich – "* ]]
# only docs differ: all five the same; the second run evaluates nothing
[[ $(rc gleich HEAD~2 HEAD~1) == 0 && $(grep -c '^gleich' "$t/aus") == 5 && $(wc -l <"$t/log") == 10 ]]
grep -q 'homeConfigurations."vino@pong"' "$t/log"
: >"$t/log"; [[ $(rc gleich HEAD~2 HEAD~1) == 0 && ! -s $t/log ]]
# a real change, HEAD as default, one host only
[[ $(rc gleich HEAD~1) == 1 && $(grep -c '^ANDERS' "$t/aus") == 5 ]]; grep -q 'nix-diff -- /nix/store/eins-.*drv /nix/store/zwei-.*drv' "$t/aus"
[[ $(rc gleich HEAD~1 HEAD bandit) == 1 && $(grep -c '^ANDERS' "$t/aus") == 1 ]]
# a failed or empty evaluation is never "the same", is not kept, and the other hosts still get their answer
rm -r "$t/cache"
[[ $(KAPUTT=bandit-pi rc gleich HEAD HEAD) == 2 && $(grep -c '^gleich' "$t/aus") == 4 ]]; grep -q 'bandit-pi .*nicht auswerten' "$t/err"; grep -q 'kaputt hier' "$t/err"
[[ ! -e $(echo "$t"/cache/gleich/*-bandit-pi) ]]
rm -r "$t/cache"; [[ $(LEER=1 rc gleich HEAD HEAD) == 2 && ! -s $t/aus ]]
# wrong words
[[ $(rc gleich gibtsnicht) == 2 && $(rc gleich HEAD HEAD toaster) == 2 ]]; grep -q 'toaster kenne ich nicht' "$t/err"
# open changes are named
echo drei >nix; rc gleich HEAD~1 >/dev/null; grep -q 'Offene Änderungen' "$t/err"
echo "gleich: ok"
