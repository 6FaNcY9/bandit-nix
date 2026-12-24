#!/usr/bin/env bash
# Test for hack-browser.sh: temporary HOME, throwaway certificates, a stub instead of LibreWolf.
# Needs certutil and openssl. Flake check: test-hack-browser.
set -euo pipefail
hier=$(cd "$(dirname "$0")" && pwd)
tmp=$(mktemp -d)
bpid=
trap '[ -z "$bpid" ] || kill "$bpid" 2>/dev/null || true; rm -rf "$tmp"' EXIT
export HOME="$tmp/home"
profil="$HOME/.librewolf/hack"
mkdir -p "$profil" "$tmp/bin" "$tmp/store"
# hack.nix sets $profil and strict mode the same way.
printf '#!/usr/bin/env bash\nset -euo pipefail\nprofil="%s"\n. "%s"\n' "$profil" "$hier/hack-browser.sh" >"$tmp/bin/hack-browser"
printf '#!/usr/bin/env bash\necho "librewolf $*"\n' >"$tmp/bin/librewolf"
printf '#!/usr/bin/env bash\n' >"$tmp/bin/notify-send"
# The scripts above are made here, so the sandbox has no /usr/bin/env for them.
sed -i "1s|.*|#!$(command -v bash)|" "$tmp"/bin/*
chmod +x "$tmp"/bin/*
export PATH="$tmp/bin:$PATH"

fehler=0
pruef() { # pruef <name> <command...>
  local name=$1
  shift
  if "$@"; then echo "ok   $name"; else echo "FAIL $name"; fehler=1; fi
}
# lauf <answer> <args...>: runs the tool, output in $aus, exit code in $rc
lauf() {
  local antwort=$1
  shift
  rc=0
  aus=$(hack-browser "$@" <<<"$antwort" 2>&1) || rc=$?
}
hat() { [[ $aus == *"$1"* ]]; }
namen() { certutil -L -d "sql:$profil" | sed '1,/SSL,S\/MIME/d' | sed '/^$/d'; }

for n in eins zwei; do
  openssl req -x509 -newkey rsa:2048 -nodes -days 5 -subj "/CN=Test $n" -keyout "$tmp/$n.key" -out "$tmp/$n.pem" 2>/dev/null
done
openssl req -x509 -newkey rsa:2048 -nodes -days 5 -subj "/CN=keine CA" -addext basicConstraints=critical,CA:FALSE \
  -keyout "$tmp/blatt.key" -out "$tmp/blatt.pem" 2>/dev/null
openssl x509 -in "$tmp/zwei.pem" -outform DER -out "$tmp/zwei.der"
finger() { openssl x509 -in "$1" -noout -fingerprint -sha256 | cut -d= -f2; }

# --- ca ---
lauf n ca "$tmp/eins.pem"
pruef "ca, answer n: refused" [ "$rc" = 1 ]
pruef "ca, answer n: no db made" [ ! -e "$profil/cert9.db" ]
pruef "ca shows the fingerprint before asking" hat "$(finger "$tmp/eins.pem")"
pruef "ca shows the subject" hat "CN=Test eins"
lauf j ca "$tmp/eins.pem"
pruef "ca PEM: imported" [ "$rc" = 0 ]
pruef "ca PEM: trusted for websites only" grep -qE '^hack-browser CA [0-9A-F]{16} +C,, *$' <(namen)
lauf j ca "$tmp/eins.pem"
pruef "ca twice: fine, one entry" [ "$rc $(namen | wc -l)" = "0 1" ]
lauf j ca "$tmp/zwei.der"
pruef "ca DER: second entry" [ "$rc $(namen | wc -l)" = "0 2" ]
for f in blatt.pem eins.key fehlt.pem; do
  lauf j ca "$tmp/$f"
  pruef "ca refuses $f" [ "$rc $(namen | wc -l)" = "1 2" ]
done
lauf "" ca
pruef "ca without a file: usage" hat "hack-browser ca <datei>"

# --- ca-weg ---
certutil -A -a -d "sql:$profil" -n "Von Hand" -t ,, <"$tmp/blatt.pem"
lauf "" ca-weg
pruef "ca-weg removes its own, keeps others" [ "$rc $(namen | sed -E 's/ +,, *$//')" = "0 Von Hand" ]
lauf "" ca-weg
pruef "ca-weg with nothing to do says so" [ "$rc" = 1 ]

# The same certificate under another name: certutil says 0 but keeps the old name.
certutil -A -a -d "sql:$profil" -n "Alter Name, 1" -t ,, <"$tmp/eins.pem"
lauf j ca "$tmp/eins.pem"
pruef "ca, already there under another name: no Fertig" [ "$rc" = 1 ]
pruef "ca, already there: names it" hat '"Alter Name, 1"'

# --- running check ---
cp "$(command -v bash)" "$tmp/librewolf-bin"
"$tmp/librewolf-bin" -c 'read -r _ < <(sleep 60)' &
bpid=$!
ln -s "127.0.0.2:+$bpid" "$profil/lock"
for a in "ca $tmp/zwei.pem" ca-weg ""; do
  # shellcheck disable=SC2086 # two words on purpose
  lauf j $a
  pruef "running: '${a%% *}' refused" [ "$rc" = 1 ]
  pruef "running: '${a%% *}' says why" hat "läuft"
done
kill "$bpid"
wait "$bpid" 2>/dev/null || true
bpid=
lauf "" http://ziel.test/
pruef "stale lock after a crash: starts" hat "librewolf -P hack --no-remote --name librewolf-hack http://ziel.test/"

# --- extension registry ---
ext="$profil/extensions"
register() { touch "$profil/extensions.json" "$profil/addonStartup.json.lz4"; }
da() { [ -e "$profil/extensions.json" ] && [ -e "$profil/addonStartup.json.lz4" ]; }
weg() { [ ! -e "$profil/extensions.json" ] && [ ! -e "$profil/addonStartup.json.lz4" ]; }
register
lauf ""
pruef "registry: no extensions folder, kept and started" da
mkdir "$ext"
touch "$tmp/store/v1.xpi" "$tmp/store/v2.xpi" "$tmp/store/b.xpi"
ln -s "$tmp/store/v1.xpi" "$ext/a@x.xpi"
lauf ""
pruef "registry: first start with links, dropped" weg
register
lauf ""
pruef "registry: nothing changed, kept" da
touch "$ext/von-hand@x.xpi"
lauf ""
pruef "registry: add-on installed by LibreWolf, kept" da
rm "$ext/von-hand@x.xpi"
lauf ""
pruef "registry: add-on removed by LibreWolf, kept" da
ln -sfn "$tmp/store/v2.xpi" "$ext/a@x.xpi"
lauf ""
pruef "registry: linked file changed, dropped" weg
register
ln -s "$tmp/store/b.xpi" "$ext/b@x.xpi"
lauf ""
pruef "registry: new link, dropped" weg

[ "$fehler" = 0 ] && echo "hack-browser: all tests passed"
exit "$fehler"
