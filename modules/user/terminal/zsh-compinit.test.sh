#!/usr/bin/env bash
# Test for zsh-compinit.zsh: the dump is used while the completion folders stay the same, and rebuilt when they change.
# Run: modules/user/terminal/zsh-compinit.test.sh
set -euo pipefail
trap 'echo "FAIL at line $LINENO" >&2' ERR
here=$(cd "$(dirname "$0")" && pwd)
t=$(mktemp -d)
trap 'rm -rf "$t"' EXIT
export XDG_CACHE_HOME=$t/cache HERE=$here T=$t HOME=$t/home
dump=$XDG_CACHE_HOME/zsh/zcompdump
mkdir -p "$t"/{a,b,home}
printf '#compdef eins\n' >"$t/a/_eins"
printf '#compdef zwei\n' >"$t/b/_zwei"

# comps FOLDER: which of the two commands have a completion in a new shell with that folder
comps() {
  D=$1 zsh -f -c 'fpath=($T/$D $fpath); source $HERE/zsh-compinit.zsh; print -r -- "${_comps[eins]:--} ${_comps[zwei]:--} $(( ${#_comps} > 100 ))"'
}

[[ $(comps a) == "_eins - 1" ]]
[[ -s $dump && -s $dump.zwc && -s $dump.key ]]

# same folders: the dump is not written again
before=$(stat -c '%i %Y' "$dump")
[[ $(comps a) == "_eins - 1" ]]
[[ $(stat -c '%i %Y' "$dump") == "$before" ]]

# another folder with the same number of files, which compinit alone would not notice
[[ $(comps b) == "- _zwei 1" ]]
[[ $(comps a) == "_eins - 1" ]]

# a rebuild that was cut off before the key was written is not trusted
rm "$dump.key"
printf '_comps=()\n' >"$dump"
[[ $(comps a) == "_eins - 1" ]]
echo "zsh-compinit: ok"
