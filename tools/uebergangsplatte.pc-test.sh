#!/usr/bin/env bash
# Root test for tools/uebergangsplatte on the PC: the real tools on image files in RAM, never on a disk.
# UEBERGANG_BILD is set for every call, so the script under test has no path to a real partition.
# Needs root, cryptsetup, e2fsprogs and about 2 GB in /tmp.
# usage: uebergangsplatte.pc-test.sh /tmp/gedaechtnis/uebergangsplatte
set -euo pipefail
export LC_ALL=C
export UEBERGANG_BILD= # set but empty: refused until a case names its image
skript=$(realpath -e "${1:?path to uebergangsplatte}")
P=/tmp/gedaechtnis/probe
INHALT=/run/uebergangsplatte-probe/inhalt
KEY=$(head -c 32 /dev/urandom | od -An -vtx1 | tr -d ' \n')
fail() {
  echo "FAIL: $*" >&2
  [ ! -e "$P/out" ] || cat "$P/out" >&2
  exit 1
}
[ "$(id -u)" = 0 ] || fail "needs root"
[[ $(stat -f -c %T /tmp) == tmpfs ]] || fail "/tmp is not in RAM"
[ ! -e "$P" ] || fail "$P exists already"
install -d -m 700 /tmp/gedaechtnis "$P"
u() { bash "$skript" "$@" >"$P/out" 2>&1 <<<"$KEY"; }
aufraeumen() {
  [ -z "$UEBERGANG_BILD" ] || u schliessen || cat "$P/out" >&2
  rm -f -- "$P"/*.img "$P/out"
  rmdir "$P" || true
}
trap aufraeumen EXIT
bild() { # NAME: 256 MiB of random old data, as our partition has after the old Windows
  [[ $1 =~ ^[a-z]+$ ]] || fail "bad name"
  export UEBERGANG_BILD=$P/$1.img
  dd if=/dev/urandom of="$UEBERGANG_BILD" bs=1M count=256 status=none
}
gut() { u "$@" || fail "$UEBERGANG_BILD: $* failed"; }
schlecht() { ! u "$@" || fail "$UEBERGANG_BILD: $* should have failed"; }
sagt() { grep -qF -- "$1" "$P/out" || fail "missing in the output: $1"; }
zu() {
  ! mountpoint -q "$INHALT" || fail "still mounted"
  [ ! -e /dev/mapper/uebergang-probe ] || fail "a mapper device is left"
  [ -z "$(losetup -j "$UEBERGANG_BILD")" ] || fail "a loop device is left"
}
unberuehrt() { # the refused image is byte for byte the same
  local vorher
  vorher=$(sha256sum <"$UEBERGANG_BILD")
  schlecht pruefen
  sagt "liegt schon etwas"
  schlecht anlegen eins
  schlecht oeffnen eins
  schlecht entfernen eins
  sagt "Das Kennzeichen passt nicht"
  zu
  [[ $(sha256sum <"$UEBERGANG_BILD") == "$vorher" ]] || fail "the refused image changed"
  echo "ok: refused, $1"
}

# a block device or a link to one is no image
ln -s /dev/null "$P/link.img"
for b in /dev/null "$P/link.img"; do UEBERGANG_BILD=$b schlecht pruefen; sagt "Test-Bild"; done
UEBERGANG_BILD='' schlecht pruefen
echo "ok: no way to a device"

bild fremd
mkfs.ext4 -q -F "$UEBERGANG_BILD"
unberuehrt "a foreign file system"
bild luks
printf %s "$KEY" | cryptsetup luksFormat -q --type luks2 --pbkdf pbkdf2 --pbkdf-force-iterations 1000 --key-file - "$UEBERGANG_BILD"
unberuehrt "a foreign LUKS store with the same key"

# the whole life of a store
bild gut
gut pruefen
gut anlegen eins
[ -d "$INHALT/lost+found" ] || fail "no ext4 in the store"
[[ $(stat -c %a /run/uebergangsplatte-probe) == 700 ]] || fail "others can enter the mount point"
echo eins >"$INHALT/notiz"
# power cut right after the creation: a real `hin` goes on without closing first
sync "$INHALT/notiz"
gutes=$UEBERGANG_BILD
cp "$gutes" "$P/frisch.img"
gut schliessen
zu
export UEBERGANG_BILD=$P/frisch.img
gut oeffnen eins
[[ $(<"$INHALT/notiz") == eins ]] || fail "the synced file is gone after a power cut right after the creation"
gut schliessen
export UEBERGANG_BILD=$gutes
echo "ok: power cut after the creation"
gut oeffnen eins
[[ $(<"$INHALT/notiz") == eins ]] || fail "the data is gone"
(cd "$INHALT" && exec sleep 30) &
schlaf=$!
sleep 0.5
schlecht schliessen
sagt "wird noch benutzt"
kill "$schlaf"
wait "$schlaf" 2>/dev/null || true
gut oeffnen eins
echo "ok: create, close, open"

# kill -9 in the middle of opening, at different moments; opening again always works
for ms in 05 15 30 60 90 150 250 400; do
  bash "$skript" oeffnen eins >/dev/null 2>&1 <<<"$KEY" &
  p=$!
  sleep "0.$ms"
  kill -9 "$p" 2>/dev/null || true
  wait "$p" 2>/dev/null || true
  sleep 0.5 # a child of the killed run may still be at work
  gut oeffnen eins
  [[ $(<"$INHALT/notiz") == eins ]] || fail "the data is gone after kill -9"
done
echo "ok: kill -9 while opening"

# power cut: a copy of the image while everything is open and a file was just synced
echo zwei >"$INHALT/notiz"
sync "$INHALT/notiz"
cp "$gutes" "$P/strom.img"
gut schliessen
export UEBERGANG_BILD=$P/strom.img
gut oeffnen eins
[[ $(<"$INHALT/notiz") == zwei ]] || fail "the synced file is gone after a power cut"
gut schliessen
export UEBERGANG_BILD=$gutes
echo "ok: power cut"

# removal: another run is refused; an aborted one goes on; afterwards the key opens nothing
schlecht entfernen zwei
sagt "anderen Lauf"
gut oeffnen eins
[[ $(<"$INHALT/notiz") == zwei ]] || fail "a refused removal changed something"
gut schliessen
cp "$gutes" "$P/halb.img"
export UEBERGANG_BILD=$P/halb.img
kopf_weg() { # nothing of a LUKS header is left, for either tool
  if cryptsetup luksDump "$UEBERGANG_BILD" >/dev/null 2>&1; then fail "a LUKS header is left"; fi
  [ -z "$(blkid -p -s TYPE -o value "$UEBERGANG_BILD")" ] || fail "blkid still sees something"
  gut pruefen
}
# power cuts during removal and creation: the first header is gone and the second is left; then only 4 KiB are written
cryptsetup luksErase -q "$UEBERGANG_BILD"
dd if=/dev/zero of="$UEBERGANG_BILD" bs=4096 count=3 conv=notrunc status=none
schlecht pruefen
schlecht entfernen zwei
gut entfernen eins
kopf_weg
bild kopf
gut anlegen eins
gut schliessen
dd if=/dev/urandom of="$UEBERGANG_BILD" bs=4096 seek=1 count=4095 conv=notrunc status=none
if cryptsetup luksDump "$UEBERGANG_BILD" >/dev/null 2>&1; then fail "the header should be broken here"; fi
schlecht pruefen
schlecht entfernen zwei
gut entfernen eins
kopf_weg
echo "ok: half written headers"
export UEBERGANG_BILD=$gutes
gut entfernen eins
zu
gut pruefen
schlecht oeffnen eins
kopf_weg
gut anlegen zwei
gut entfernen zwei
echo "ok: removed"

# kill -9 while the store is being made, at different moments; removal cleans up
for ms in 05 10 20 40 80 150 300; do
  bild abbruch
  bash "$skript" anlegen eins >/dev/null 2>&1 <<<"$KEY" &
  p=$!
  sleep "0.$ms"
  kill -9 "$p" 2>/dev/null || true
  wait "$p" 2>/dev/null || true
  sleep 1
  gut entfernen eins
  zu
  gut pruefen
done
echo "ok: kill -9 while creating"
echo OK
