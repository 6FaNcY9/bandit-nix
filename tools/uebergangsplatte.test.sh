#!/usr/bin/env bash
# Test for tools/uebergangsplatte without root and without a disk: a file plays the partition, a directory the open
# store, every tool that touches a device is a fake. The real thing: tools/uebergangsplatte.pc-test.sh
# shellcheck disable=SC2016 # the stubs expand their variables themselves
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
t=$(mktemp -d)
trap 'rm -rf "$t"' EXIT
fail() {
  echo "FAIL: $*" >&2
  [ ! -e "$t/out" ] || cat "$t/out" >&2
  exit 1
}
real_realpath=$(command -v realpath) real_dd=$(command -v dd)
export real_realpath real_dd T=$t PATH=$t/bin:$PATH
mkdir -p "$t/bin"
I=$t/run/inhalt
KEY=$(printf 'a%.0s' {1..64})

sed -e "s|^BASIS=.*|BASIS=$t/run|" -e "s|^DM=.*|DM=$t/dm|" -e "s|^SYS=.*|SYS=$t/sys|" -e "s|^PROBEN=.*|PROBEN=$t/proben|" \
  "$here/uebergangsplatte" >"$t/u"
for w in "BASIS=$t/run" "DM=$t/dm" "SYS=$t/sys" "PROBEN=$t/proben"; do
  grep -qxF "$w" "$t/u" || fail "the config block changed: $w"
done
# the limits are placeholders: the real values stay out of the repo
for w in SERIE=@SERIE@ PARTUUID=@PARTUUID@ 'START=@START@ SEKTOREN=@SEKTOREN@'; do
  grep -qxF "$w" "$here/uebergangsplatte" || fail "the limit changed: $w"
done
cp "$t/u" "$t/leer"
sed -i -e 's|@SERIE@|ERFUNDEN0001|' -e 's|@PARTUUID@|0a1b2c3d-1111-4222-8333-444455556666|' -e 's|@START@|2048000|' -e 's|@SEKTOREN@|4096000|' "$t/u"
if grep -v '^ *#' "$here/uebergangsplatte" | grep -nE 'ntfs|sfdisk|recover|force( |$|,)|rm -[a-zA-Z]*r|/dev/nvme[0-9]n'; then
  fail "a forbidden word is in the script"
fi

stub() {
  { echo '#!/usr/bin/env bash'; cat; } >"$t/bin/$1"
  chmod +x "$t/bin/$1"
}
# The partition is the file $T/teil: "" = empty, "luks <label> <key>" = a store, "halb <label>" = a header that only blkid
# reads, "zweiter <label>" = only the second header is left and only cryptsetup sees it, anything else = foreign.
stub id <<<'echo 0'
stub realpath <<'E'
[[ $* != *by-partuuid/0a1b2c3d-1111-4222-8333-444455556666 ]] || { [ -e "$T/geraet" ] && cat "$T/geraet"; exit; }
exec "$real_realpath" "$@"
E
stub lsblk <<<'cat "$T/lsblk"'
stub blkid <<'E'
if [[ $* == *"$T"/dm/* ]]; then [ ! -e "$T/voll" ] || exit "$(cat "$T/voll")"; exit 2; fi
[[ ${*: -1} == "$(cat "$T/geraet")" ]] || echo "blkid on something else: $*" >>"$T/verstoss"
[ ! -e "$T/unlesbar" ] || exit 2 # as the real one does when it cannot open the device
read -r typ label _ <"$T/teil" || exit 2
[[ $typ != zweiter ]] || exit 2
if [[ $* == *LABEL* ]]; then echo "$label"; exit; fi
if [[ $typ == luks || $typ == halb ]]; then echo crypto_LUKS; else echo "$typ"; fi
E
stub head <<'E'
[[ $* == "-c 16M $(cat "$T/geraet")" ]] || echo "unexpected: head $*" >>"$T/verstoss"
[ ! -e "$T/unlesbar" ]
E
stub mkfs.ext4 <<'E'
echo "mkfs.ext4 $*" >>"$T/log"
[[ $# == 2 && $1 == -q && $2 == "$T"/dm/uebergang ]] || echo "format of something else: $*" >>"$T/verstoss"
E
stub mountpoint <<<'[ -e "$2/.ist-eingehaengt" ]'
stub mount <<'E'
echo "mount $*" >>"$T/log"
[[ $* == "-t ext4 -o rw,nosuid,nodev,noexec $T/dm/uebergang $T/run/inhalt" ]] || { echo "unexpected: mount $*" >>"$T/verstoss"; exit 1; }
rmdir "$T/run/inhalt" && mv "$T/ext4" "$T/run/inhalt" && : >"$T/run/inhalt/.ist-eingehaengt"
E
stub umount <<'E'
[ ! -e "$T/besetzt" ] || exit 1
rm "$1/.ist-eingehaengt" && mv "$1" "$T/ext4" && mkdir "$1"
E
stub cryptsetup <<'E'
echo "cryptsetup $*" >>"$T/log"
[[ $* != *"$(printf 'a%.0s' {1..64})"* ]] || echo "key on a command line" >>"$T/verstoss"
[[ $1 == open || $1 == close || ${*: -1} == "$(cat "$T/geraet")" ]] || echo "cryptsetup on something else: $*" >>"$T/verstoss"
read -r typ label key <"$T/teil"
case $1 in
  luksFormat) [[ -z $typ ]] || echo "luksFormat over something" >>"$T/verstoss"
    label=${*#*--label }; label=${label%% *}
    [[ $* =~ --label\ ([^ ]+) ]]; echo "luks ${BASH_REMATCH[1]} $(cat)" >"$T/teil" ;;
  luksDump) [[ $typ == luks || $typ == zweiter ]] || exit 1; printf 'LUKS header information\nLabel:         \t%s\n' "$label" ;;
  open) [[ ${*: -2:1} == "$(cat "$T/geraet")" && $typ == luks && $(cat) == "$key" ]] || exit 2; ln -s "$T/dev/dm-7" "$T/dm/${*: -1}" ;;
  close) rm "$T/dm/$2" ;;
  luksErase) [[ $typ != halb ]] || exit 1; echo "$typ $label" >"$T/teil"; [ ! -e "$T/stirb" ] || kill -9 "$PPID" ;;
esac
E
stub dd <<'E'
echo "dd $*" >>"$T/log"
[[ $* == "if=/dev/zero of=$(cat "$T/geraet") bs=1M count=16 conv=notrunc,nocreat,fsync status=none" ]] || { echo "unexpected: dd $*" >>"$T/verstoss"; exit 1; }
[ -e "$T/dd-kaputt" ] || : >"$T/teil"
E

runde=0
neu() { # our empty partition; nvme7n1 is a name the script does not know
  local n weg=$t/weg/$((++runde))
  mkdir -p "$weg"
  for n in run ext4 dm sys dev verstoss log besetzt voll unlesbar stirb dd-kaputt; do [ ! -e "$t/$n" ] || mv "$t/$n" "$weg/"; done
  mkdir -p "$t/ext4" "$t/dm" "$t/dev" "$t/sys/dm-7/slaves/nvme7n1p3" "$t/sys/platte/nvme7n1p3" "$t/sys/platte/device" "$t/proben"
  ln -s platte/nvme7n1p3 "$t/sys/nvme7n1p3"
  echo 'ERFUNDEN0001        ' >"$t/sys/platte/device/serial"
  echo 2048000 >"$t/sys/platte/nvme7n1p3/start"
  echo 4096000 >"$t/sys/platte/nvme7n1p3/size"
  : >"$t/dev/dm-7"
  : >"$t/log"
  : >"$t/teil"
  echo /dev/nvme7n1p3 >"$t/geraet"
  echo 'part ' >"$t/lsblk"
}
u() { bash "$t/u" "$@" >"$t/out" 2>&1 <<<"$KEY"; }
gut() { u "$@" || fail "$* failed"; }
schlecht() { ! u "$@" || fail "$* should have failed"; }
sagt() { grep -qF -- "$1" "$t/out" || fail "missing in the output: $1"; }
zu() { # nothing is left open
  [ ! -e "$I/.ist-eingehaengt" ] || fail "still mounted"
  [ -z "$(ls "$t/dm")" ] || fail "a mapper device is left"
  [ ! -e "$t/verstoss" ] || fail "rule broken: $(<"$t/verstoss")"
}
nichts_geschrieben() { ! grep -qE '^(mkfs|dd|mount|cryptsetup (luksFormat|luksErase))' "$t/log" || fail "something was written: $(<"$t/log")"; }
eins="luks bandit-uebergang-eins $KEY"

neu
gut pruefen
sagt "da und leer"
nichts_geschrieben
zu

# the wrong disk or partition, one property at a time; a busy one; one that cannot be read
falsch() { # SENTENCE
  local b
  for b in pruefen "anlegen eins" "oeffnen eins" "entfernen eins"; do
    # shellcheck disable=SC2086 # command and word
    schlecht $b
    sagt "$1"
  done
  nichts_geschrieben
  zu
}
neu; echo S0TEST0N000000X >"$t/sys/platte/device/serial"; falsch "Die Seriennummer stimmt nicht"
neu; rm "$t/sys/platte/device/serial"; falsch "Die Seriennummer stimmt nicht"
neu; echo 2048 >"$t/sys/platte/nvme7n1p3/start"; falsch "Anfang oder Größe stimmt nicht"
neu; echo 123456789 >"$t/sys/platte/nvme7n1p3/size"; falsch "Anfang oder Größe stimmt nicht"
neu; echo /dev/sda1 >"$t/geraet"; falsch "keine NVMe-Partition"
neu; echo /dev/nvme7n1 >"$t/geraet"; falsch "keine NVMe-Partition"
neu; rm "$t/geraet"; falsch "Unsere Partition ist nicht da."
neu; echo 'part /mnt' >"$t/lsblk"; falsch "wird schon benutzt"
neu; printf 'part \ncrypt \n' >"$t/lsblk"; falsch "wird schon benutzt"

# without the values it finds no disk
neu
mv "$t/u" "$t/voll-u"; mv "$t/leer" "$t/u"
falsch "Unsere Partition ist nicht da."
mv "$t/voll-u" "$t/u"

# something is on it already: only our own run may open or remove it, nobody formats over it
for w in ntfs ext4 "luks fremd $KEY" "luks bandit-uebergang-zwei $KEY"; do
  neu; echo "$w" >"$t/teil"
  schlecht pruefen; sagt "liegt schon etwas"
  schlecht anlegen eins; sagt "bleibt unberührt"
  for b in oeffnen entfernen; do schlecht "$b" eins; sagt "Das Kennzeichen passt nicht"; done
  nichts_geschrieben
  [[ $(<"$t/teil") == "$w" ]] || fail "the partition changed"
  zu
done
neu; touch "$t/unlesbar"
for b in pruefen "anlegen eins" "entfernen eins"; do
  # shellcheck disable=SC2086
  schlecht $b
  sagt "nicht lesbar"
done
nichts_geschrieben

# the whole life
neu
gut anlegen eins
[ -e "$I/.ist-eingehaengt" ] || fail "not open after anlegen"
[[ $(grep -c '^mkfs' "$t/log") == 1 ]] || fail "not formatted exactly once"
[[ $(<"$t/teil") == "$eins" ]] || fail "wrong label or key"
chmod 755 "$I" # as a fresh ext4 root; the store may have been remounted read-only
gut stand
grep -qx offen "$t/out" || fail "stand does not say offen"
[[ $(stat -c %a "$I") == 755 ]] || fail "a mounted directory was changed"
echo notiz >"$I/notiz"
gut oeffnen eins # also from an open state
[[ $(<"$I/notiz") == notiz ]] || fail "the data is gone"
touch "$t/besetzt"
schlecht schliessen
sagt "wird noch benutzt"
rm "$t/besetzt"
gut schliessen
zu
schlecht anlegen zwei
[[ $(grep -c '^mkfs' "$t/log") == 1 ]] || fail "formatted again"
KEY=kurz schlecht oeffnen eins
sagt "Der Schlüssel fehlt"
KEY=$(printf 'b%.0s' {1..64}) schlecht oeffnen eins
sagt "Der Schlüssel passt nicht"
zu
gut oeffnen eins
gut entfernen eins
[ ! -s "$t/teil" ] || fail "the store is still there"
zu
gut entfernen eins
sagt "liegt nichts von uns"
gut anlegen zwei
gut entfernen zwei

# killed between the key slots and the headers: removal goes on
neu; echo "$eins" >"$t/teil"; touch "$t/stirb"
schlecht entfernen eins
[[ $(<"$t/teil") == "luks bandit-uebergang-eins" ]] || fail "not in between"
rm "$t/stirb"
gut entfernen eins
[ ! -s "$t/teil" ] || fail "an aborted removal does not go on"
# a power cut left half a header, or only the second one: ours goes, another run's stays
for w in halb zweiter; do
  neu; echo "$w bandit-uebergang-eins" >"$t/teil"
  schlecht pruefen; sagt "liegt schon etwas"
  schlecht anlegen eins
  schlecht entfernen zwei; sagt "Das Kennzeichen passt nicht"
  nichts_geschrieben
  gut entfernen eins
  [ ! -s "$t/teil" ] || fail "$w: the store is still there"
  gut pruefen
  zu
done
neu; echo "$eins" >"$t/teil"; touch "$t/dd-kaputt"; schlecht entfernen eins; sagt "immer noch etwas"

# the format step refuses a mapper that is not ours, and one that holds something
nie_formatiert() { ! grep -q '^mkfs' "$t/log" || fail "it was formatted"; }
neu; mv "$t/sys/dm-7/slaves/nvme7n1p3" "$t/sys/dm-7/slaves/nvme0n1p3"; schlecht anlegen eins; sagt "Falsches Gerät, nichts formatiert."; nie_formatiert; zu
neu; mkdir "$t/sys/dm-7/slaves/loop3"; schlecht anlegen eins; sagt "Falsches Gerät, nichts formatiert."; nie_formatiert; zu
# 0 = something is in there, 4 = it could not be read
for w in 0 4; do neu; echo "$w" >"$t/voll"; schlecht anlegen eins; sagt "nicht leer, nichts formatiert."; nie_formatiert; zu; done

# the test switch never reaches the disk
neu
ln -s /dev/null "$t/proben/x.img"
echo x >"$t/anderswo.img"
for b in "" /dev/null "$t/proben/x.img" "$t/anderswo.img" "$t/proben/fehlt.img"; do
  UEBERGANG_BILD=$b schlecht pruefen
  sagt "Test-Bild"
done
[ ! -s "$t/log" ] || fail "a tool ran"

schlecht quatsch
schlecht anlegen
schlecht entfernen '../x'
schlecht anlegen "$(printf 'x%.0s' {1..31})"
echo OK
