#!/usr/bin/env bash
# Self-check for .githooks/pre-commit: bad nix fails, good nix and non-nix pass.
set -euo pipefail
hook=$(realpath "$(dirname "$0")/pre-commit")
cfg=$(realpath "$(dirname "$0")/../statix.toml")
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
cd "$tmp"; git init -q; cp "$cfg" .

printf '{a=1;}\n' > bad.nix; git add bad.nix
if "$hook" >/dev/null 2>&1; then echo "FAIL: badly formatted file passed"; exit 1; fi
git rm -q --cached bad.nix

printf '{\n  a = 1;\n}\n' > good.nix; git add good.nix
"$hook" || { echo "FAIL: well formatted file failed"; exit 1; }

git rm -q --cached good.nix; printf 'x' > n.txt; git add n.txt
"$hook" || { echo "FAIL: non-nix commit failed"; exit 1; }
echo ok
