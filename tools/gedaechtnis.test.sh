#!/usr/bin/env bash
# Test for tools/gedaechtnis: directories play the lab and Albert's PC, the lab's real pause.sh and the real filter
# gedaechtnis-rein.py run against stubs; ssh/podman/tailscale/systemctl/bm and tools/uebergangsplatte are fakes.
# Run: tools/gedaechtnis.test.sh [services/memory directory]
# shellcheck disable=SC2016 # the stubs expand their variables themselves
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
memory=${1:-$here/../hosts/bandit-lab/services/memory}
t=$(mktemp -d)
helfer='' port=''
aufraeumen() {
  touch "$t/aus"
  [ -z "$port" ] || kill "$port" 2>/dev/null || true
  # pause.sh runs as long as the flag is there
  [ ! -e "$t/lab/PAUSE" ] || "$real_mv" "$t/lab/PAUSE" "$t/PAUSE.ende"
  [ -z "$helfer" ] || wait "$helfer" 2>/dev/null || true
  rm -rf "$t"
}
trap aufraeumen EXIT
fail() {
  echo "FAIL: $*" >&2
  [ ! -e "$t/out" ] || cat "$t/out" >&2
  exit 1
}
freier_port() { python3 -c 'import socket; s = socket.socket(); s.bind(("127.0.0.1", 0)); print(s.getsockname()[1])'; }
real_mv=$(command -v mv) real_tar=$(command -v tar)
export real_mv real_tar
export T=$t HOME=$t/home PATH=$t/bin:$PATH XDG_RUNTIME_DIR=$t/xdg
B=$t/laptop L=$t/lab I=$t/pc/offen P=$t/pc/platte
K=$t/xdg/gedaechtnis/schluessel
export I P GEDAECHTNIS_REIN_TEST=$here/gedaechtnis-rein.py
export GEDAECHTNIS_DIR=$B GEDAECHTNIS_LABDIR=$L GEDAECHTNIS_READY=$t/run/ready GEDAECHTNIS_TAKT=0.02
export GEDAECHTNIS_SSH="$t/bin/ssh -4" GEDAECHTNIS_PCSSH="$t/bin/ssh -i schluessel.pfad" GEDAECHTNIS_MEMINFO=$t/meminfo
export GEDAECHTNIS_PC=root@pc GEDAECHTNIS_PCDIR=$t/pc/gedaechtnis GEDAECHTNIS_INHALT=$I GEDAECHTNIS_PLATTE=$t/platte
export GEDAECHTNIS_PCMEMINFO=$t/pcmeminfo GEDAECHTNIS_PCSWAPS=$t/pcswaps GEDAECHTNIS_AUSNAHMEN=$t/ausnahmen GEDAECHTNIS_WERTE=$t/werte
GEDAECHTNIS_PCPORT=$(freier_port) GEDAECHTNIS_LABPORT=$(freier_port) GEDAECHTNIS_RAMFS=$(stat -f -c %T "$t")
export GEDAECHTNIS_PCPORT GEDAECHTNIS_LABPORT GEDAECHTNIS_RAMFS
export MEMORY_PAUSE_READY=$t/run/ready MEMORY_PAUSE_DRAIN=0 MEMORY_PAUSE_POLL=0.05 MEMORY_PAUSE_RETRY=0.05
mkdir -p "$t/bin" "$t/weg" "$HOME" "$t/xdg"

# ─── stubs. units/<name> and pcunits/<name> exist = active; vip = who advertises svc:memory (lab, pc, none) ───
stub() {
  { echo '#!/usr/bin/env bash'; cat; } >"$t/bin/$1"
  chmod +x "$t/bin/$1"
}
stub ssh <<'E'
[ ! -s "$XDG_RUNTIME_DIR/gedaechtnis/schluessel" ] || [[ $* != *"$(<"$XDG_RUNTIME_DIR/gedaechtnis/schluessel")"* ]] ||
  echo "the key is on a command line" >>"$T/verstoss"
[[ $* != *" -N -L 127.0.0.1:"* ]] || exec sleep 300
while [[ $1 == -* ]]; do [[ $1 != -i ]] || shift; shift; done
WO=lab
[[ $1 != root@pc ]] || WO=pc
export WO
shift
[ ! -e "$T/$WO-aus" ] || exit 255
[[ ! -e $T/hup || $* != *"lab_freigeben 2"* ]] || { "$real_mv" "$T/hup" "$T/hup-kam"; kill -HUP 0; } # the terminal closes
[[ $WO != lab || -z ${LAB_STIRBT:-} || $* != *"$LAB_STIRBT"* ]] || { touch "$T/lab-aus"; exit 255; }
exec bash -c "$*"
E
stub systemctl <<'E'
d=$T/units
[[ ${WO:-} != pc ]] || d=$T/pcunits
while [[ $1 == --* ]]; do shift; done
cmd=$1; shift
units=()
while (($#)); do case $1 in -p | -s) shift ;; -*) ;; *) units+=("${1%.service}") ;; esac; shift; done
[[ $cmd == is-active || $cmd == show || " ${units[*]} " != *bounty* ]] || echo "$cmd bounty-guard" >>"$T/verstoss"
case $cmd in
  is-active) [ -e "$d/${units[0]}" ] ;;
  show) if [ -e "$d/${units[0]}" ]; then echo active; else echo inactive; fi ;;
  list-units) for u in "$d"/job-*; do [ ! -e "$u" ] || echo "${u##*/}.service loaded active running"; done ;;
  stop | kill) for u in "${units[@]}"; do
    [[ $d == "$T/units" || $u =~ ^job-gedaechtnis-(speicher|netz|platte)$ ]] || echo "$cmd $u" >>"$T/verstoss"
    [[ $u == memory && -e $T/stopp-kaputt || $u == *-speicher && -e $T/pc-stopp-kaputt || ! -e $d/$u ]] || "$real_mv" -T "$d/$u" "$T/weg/unit"
  done ;;
  start) for u in "${units[@]}"; do [ -e "$GEDAECHTNIS_LABDIR/PAUSE" ] || touch "$d/$u"; done ;; # ConditionPathExists
esac
E
# the PC's tools that are only looked up
for n in cryptsetup dmsetup losetup mkfs.ext4 tailscaled; do stub "$n" <<<'exit 1'; done
stub systemd-run <<'E'
[[ $WO == pc && $* == *"Requisite=bounty-guard.service"*"BindsTo=bounty-guard.service"*"After=bounty-guard.service"* ]] ||
  echo "a unit without the guard" >>"$T/verstoss"
[[ $* == *"StandardOutput=null"*"StandardError=null"* ]] || echo "a unit keeps its output" >>"$T/verstoss"
[ -e "$T/pcunits/bounty-guard" ] || exit 1
n="$*" n=${n#*--unit=} n=${n%% *}
if [[ $n == *-speicher ]]; then
  echo "$*" >>"$T/speicher-start"
  [[ $* == *"--cgroups=disabled --log-driver=none"*" -p 127.0.0.1:"*"--host 0.0.0.0"* ]] || echo "wrong container options" >>"$T/verstoss"
  { [ -e "$GEDAECHTNIS_LABDIR/PAUSE" ] && [ ! -e "$T/units/memory" ]; } || [ -e "$T/probe" ] || echo "two stores run" >>"$T/verstoss"
  [ ! -e "$T/start-kaputt" ] || exit 0
fi
touch "$T/pcunits/$n"
E
stub mountpoint <<<'[ -d "$2" ]'
stub mount <<'E'
[[ $* == "-o remount,r"[ow]" $I" ]] || echo "unexpected: mount $*" >>"$T/verstoss"
[[ $2 != remount,ro || ! -e $T/pcunits/job-gedaechtnis-speicher ]]
E
stub nix-store <<<'[[ $* == *"--max-jobs 0"* ]] && mkdir -p "$4/bin" && echo "$2" >>"$T/geholt"'
stub tailscale <<'E'
wer=lab
[[ $1 != --socket=* ]] || { wer=pc; shift; [ -e "$T/pcunits/job-gedaechtnis-netz" ] || exit 1; }
case "$*" in
  "status --json") cat "$T/node.json" ;;
  "serve status --json") if [[ $(<"$T/vip") == "$wer" ]]; then echo '{"Services":{"svc:memory":{}}}'; else echo '{}'; fi ;;
  "serve clear svc:memory") [[ $(<"$T/vip") != "$wer" ]] || echo none >"$T/vip" ;;
  "serve --service=svc:memory"*) [ ! -e "$T/serve-kaputt" ] || exit 1
    [ ! -e "$T/serve-hakt" ] || { "$real_mv" "$T/serve-hakt" "$T/serve-hakte"; exit 1; } # fails once
    [[ $(<"$T/vip") != @(lab|pc) || $(<"$T/vip") == "$wer" ]] || echo "two sides advertise" >>"$T/verstoss"
    echo "$wer" >"$T/vip" ;;
  up*) echo "$*" >"$T/up"; echo state >"$I/ts/tailscaled.state"
    echo '{"BackendState":"Running","Self":{"Tags":["tag:mem-host"]}}' >"$T/node.json" ;;
  logout) touch "$T/abgemeldet" ;;
  *) echo "unexpected: tailscale $*" >>"$T/verstoss"; exit 1 ;;
esac
E
stub podman <<'E'
if [[ $1 == --root ]]; then # on the PC
  case "${*:7}" in
    "image inspect"*) [ -e "$T/pc-image" ] && cat "$T/pc-image" ;;
    load) cat >"$T/pc-image" ;;
    "rmi -a -f") : >"$T/pc-image" ;;
    *) echo "unexpected: podman $*" >>"$T/verstoss" ;;
  esac
  exit
fi
case $1 in
  image) [ ! -e "$T/kein-image" ] && echo sha256:abc ;;
  save) if [ -e "$T/image-falsch" ]; then echo sha256:falsch; else echo sha256:abc; fi ;;
  run) [[ $* == *"--network none --log-driver=none"*"--tmpfs /arbeit"* ]] || echo "the filter is not closed off" >>"$T/verstoss"
    while [[ $1 != /arbeit ]]; do shift; done
    shift
    python3 "$GEDAECHTNIS_REIN_TEST" "$(mktemp -d "$T/filter.XXXXXX")" "$@" ;;
esac
E
# bm: answers for the side behind BM_URL, from that side's data directory
stub bm <<'E'
wer=pc
[[ $BM_URL == http://127.* ]] || wer=$(<"$T/vip")
case $wer in
  lab) [ -e "$T/units/memory-web" ] && [ -e "$T/units/memory" ] || exit 1; d=$GEDAECHTNIS_LABDIR/data ;;
  pc) [ -e "$T/pcunits/job-gedaechtnis-speicher" ] || exit 1; d=$I/data ;;
  *) exit 1 ;;
esac
case $1 in
  read) [ -e "$d/basic-memory/$2.md" ] ;;
  write) cat >"$d/basic-memory/$2.md" ;;
  call) echo "{\"total\":$(find "$d" -name '*.md' ! -name '.*' | wc -l)}" ;;
esac
E
# kopie-kaputt holds pc or lab: what arrives there is damaged
stub tar <<'E'
"$real_tar" "$@" || exit
[ -e "$T/kopie-kaputt" ] && [[ " $* " == *" -xpf "* && $(<"$T/kopie-kaputt") == "$WO" ]] || exit 0
for f in "$I/data" "$GEDAECHTNIS_LABDIR"/data.new-*; do
  [ ! -e "$f/basic-memory/lagebild.md" ] || echo kaputt >>"$f/basic-memory/lagebild.md"
done
E
# mv-abbruch: the lab dies between the two renames of the data directory
stub mv <<'E'
if [[ "$*" == "-T data.new-"* && -e $T/mv-abbruch ]]; then "$real_mv" "$T/mv-abbruch" "$T/weg/"; touch "$T/lab-aus"; exit 1; fi
exec "$real_mv" "$@"
E
stub advertise <<<'tailscale serve --service=svc:memory --https=443 http://127.0.0.1:8766'
# the disk: P holds the closed container (zeichen, key, inhalt), I is the open one
cat >"$t/platte" <<'E'
#!/usr/bin/env bash
echo "$1 ${2:-}" >>"$T/platte.log"
@LIMITS@
zu() { [ ! -d "$I" ] || "$real_mv" "$I" "$P/inhalt"; }
[[ $1 == schliessen || $1 == entfernen || ! -e $T/platte-kaputt ]] || { echo "Falsche Platte." >&2; exit 1; }
case $1 in
  pruefen) zu ;;
  anlegen) [ ! -e "$P" ] || exit 1; mkdir -p "$P"; cat >"$P/key"; echo "$2" >"$P/zeichen"; mkdir "$I" ;;
  oeffnen) zu; [[ $(cat) == "$(<"$P/key")" && $2 == "$(<"$P/zeichen")" ]] && "$real_mv" "$P/inhalt" "$I" ;;
  schliessen) [ ! -e "$T/pcunits/job-gedaechtnis-speicher" ] || exit 1; zu ;;
  entfernen) zu
    [ -e "$T/probe" ] || { [ -e "$T/units/memory" ] && [ ! -e "$GEDAECHTNIS_LABDIR/PAUSE" ]; } ||
      echo "removed before the lab serves" >>"$T/verstoss"
    [ ! -e "$P" ] || { [[ $2 == "$(<"$P/zeichen")" ]] && "$real_mv" -T "$P" "$(mktemp -d "$T/weg/platte.XXXXXX")"; } ;;
esac
E
# the lines with the limits come from the real script
grep '^[^#]*@[A-Z]*@' "$here/uebergangsplatte" >"$t/grenzen"
sed -i -e "/^@LIMITS@$/{r $t/grenzen" -e 'd}' "$t/platte"
werte=(SERIE=ERFUNDEN0001 PARTUUID=0a1b2c3d-1111-4222-8333-444455556666 START=2048000 SEKTOREN=4096000) # invented
printf '%s\n' "${werte[@]}" >"$t/werte"

# the path unit: starts the real pause.sh whenever the flag is there
(while [ ! -e "$t/aus" ]; do
  [ ! -e "$L/PAUSE" ] || [ -e "$t/lab-aus" ] || WO=lab bash "$memory/pause.sh" "$L/PAUSE" "$t/bin/advertise" >>"$t/pause.log" 2>&1
  sleep 0.05
done) &
helfer=$!

GEHEIM="Ein geheimer Satz, der das Lab nie verlassen darf."
runde=0
beiseite() { "$real_mv" "$@" "$(mktemp -d "$t/weg/x.XXXXXX")/"; }
neu() { # fresh lab that serves four notes, one of them held back; an empty PC. The last case ended without a flag.
  local n weg=$t/weg/$((++runde))
  mkdir -p "$weg"
  for n in laptop lab pc units pcunits run xdg/gedaechtnis verstoss speicher-start platte.log pc-image abgemeldet up geholt; do
    [ ! -e "$t/$n" ] || "$real_mv" "$t/$n" "$weg/"
  done
  mkdir -p "$L/data/basic-memory/projects" "$L/home/.basic-memory" "$t/units" "$t/pcunits" "$t/run" "$t/pc"
  for n in lagebild ideen projects/a; do echo "# $n" >"$L/data/basic-memory/$n.md"; done
  echo "$GEHEIM" >"$L/data/basic-memory/projects/geheim.md"
  touch -d 2026-11-16 "$L/data/basic-memory/projects/geheim.md"
  echo versteckt >"$L/data/basic-memory/.wartet.md"
  echo "hat projects/geheim gelesen" >"$L/home/.basic-memory/basic-memory.log"
  python3 -c '
import sqlite3, sys
c = sqlite3.connect(sys.argv[1])
c.execute("CREATE TABLE entity (id INTEGER PRIMARY KEY, file_path TEXT)")
c.execute("CREATE TABLE note_content (entity_id INTEGER REFERENCES entity (id) ON DELETE CASCADE, content TEXT)")
for i, (p, s) in enumerate((("projects/a.md", "# projects/a"), ("projects/geheim.md", sys.argv[2]))):
    c.execute("INSERT INTO entity VALUES (?, ?)", (i, p))
    c.execute("INSERT INTO note_content VALUES (?, ?)", (i, s))
c.commit()' "$L/home/.basic-memory/memory.db" "$GEHEIM"
  printf '# bleibt am Lab\nprojects/geheim\n' >"$t/ausnahmen"
  touch "$t/units/memory" "$t/units/memory-web" "$t/units/memory-pause.path" "$t/pcunits/bounty-guard"
  echo lab >"$t/vip"
  echo '{"BackendState":"NeedsLogin","Self":{}}' >"$t/node.json"
  echo 'MemAvailable:    8000000 kB' >"$t/meminfo"
  echo 'MemAvailable:   60000000 kB' >"$t/pcmeminfo"
  echo 'Filename Type Size Used Priority' >"$t/pcswaps"
}
g() { bash "$here/gedaechtnis" "$@" >"$t/out" 2>&1; }
gut() { g "$@" || fail "gedaechtnis $* failed"; }
schlecht() { ! g "$@" || fail "gedaechtnis $* should have failed"; }
sagt() { grep -qF -- "$1" "$t/out" || fail "missing in the output: $1"; }
da() { [ -e "$1" ]; }
abbild() { (cd "$1" && find . -type f -print0 | sort -z | xargs -0 sha256sum); }
ohne_geheim() { grep -v 'projects/geheim.md$'; }
sauber() { [ ! -e "$t/verstoss" ] || fail "rule broken: $(<"$t/verstoss")"; }
lab_bedient() { # and the PC is empty
  [[ $(<"$t/vip") == lab && -e $t/units/memory && -e $t/units/memory-web ]] || fail "the lab does not serve"
  [ ! -e "$L/PAUSE" ] || fail "the flag is still there"
  for n in speicher netz platte; do [ ! -e "$t/pcunits/job-gedaechtnis-$n" ] || fail "$n still runs on the PC"; done
  if [ -e "$P" ] || [ -e "$I" ]; then fail "the container is still there"; fi
  if [ -e "$K" ] || [ -e "$t/pc/gedaechtnis/schluessel" ]; then fail "the key is still there"; fi
  [ ! -e "$B/zustand" ] || fail "a state is left"
  sauber
}
pc_bedient() {
  [[ $(<"$t/vip") == pc && -e $t/pcunits/job-gedaechtnis-speicher && ! -e $t/units/memory && -e $L/PAUSE ]] || fail "the PC does not serve"
  sauber
}
container_da() { # nothing was removed
  [ -e "$P/key" ] || fail "the container is gone"
  [ -e "$I/data" ] || [ -e "$P/inhalt/data" ] || fail "the data in the container is gone"
  ! grep -q entfernen "$t/platte.log" || fail "something was removed"
}
niemand_schreibt() {
  if [ -e "$t/units/memory" ] || [ -e "$t/pcunits/job-gedaechtnis-speicher" ]; then fail "a store runs"; fi
}

# the image is the lab's; the container directory is the one of the disk script
digest=$(grep -o 'basic-memory@sha256:[0-9a-f]*' "$memory/default.nix")
grep -qF "ghcr.io/basicmachines-co/$digest" "$here/gedaechtnis" || fail "image digest differs from the Nix module"
b=$(sed -n 's/^BASIS=\(\/.*\)$/\1/p' "$here/uebergangsplatte")
grep -qF "INHALT:-$b/inhalt}" "$here/gedaechtnis" || fail "the container directory differs from tools/uebergangsplatte"

# --hilfe needs nothing; an unknown command fails
gut --hilfe
sagt "Beispiel:"
schlecht quatsch

# there and back: notes written on the PC arrive, the held-back one stays and comes back, everything old is kept
neu
abbild "$L/data" >"$t/vorher"
GEDAECHTNIS_WERKZEUGE="/nix/store/x-podman /nix/store/y-cryptsetup" gut hin
sagt "Das Lab darf jetzt aus."
pc_bedient
[[ $(wc -l <"$t/geholt") == 2 ]] || fail "the programs were not fetched"
# the disk script arrived with the values from the local file, otherwise unchanged
if grep -n '@[A-Z]*@' "$t/pc/gedaechtnis/uebergangsplatte"; then fail "a placeholder is left"; fi
[[ $(grep -cxF -e "${werte[0]}" -e "${werte[1]}" -e "${werte[2]} ${werte[3]}" "$t/pc/gedaechtnis/uebergangsplatte") == 3 ]] ||
  fail "the values did not arrive"
sed -e "s|@SERIE@|${werte[0]#*=}|" -e "s|@PARTUUID@|${werte[1]#*=}|" -e "s|@START@|${werte[2]#*=}|" \
  -e "s|@SEKTOREN@|${werte[3]#*=}|" "$t/platte" | cmp -s - "$t/pc/gedaechtnis/uebergangsplatte" || fail "the disk script changed on the way"
grep -q -- '--advertise-tags=tag:mem-host' "$t/up" || fail "no tag"
if grep -qi 'auth-\?key' "$t/up"; then fail "auth key used"; fi
grep -q '^holder=' "$L/PAUSE" || fail "the flag has no holder"
grep -q '^# notizen 4$' "$L/PAUSE.manifest" || fail "wrong note count in the manifest"
da "$L"/backup/*/memory.tar || fail "no backup on the lab"
abbild "$I/data" | cmp -s - <(ohne_geheim <"$t/vorher") || fail "the PC does not have the lab's notes"
if grep -rqaF "$GEHEIM" "$t/pc"; then fail "the held-back note is on the PC"; fi
[ ! -e "$I/home/.basic-memory/basic-memory.log" ] || fail "the store's log went along"
python3 -c '
import sqlite3, sys
assert sqlite3.connect(sys.argv[1]).execute("SELECT file_path FROM entity").fetchall() == [("projects/a.md",)]' \
  "$I/home/.basic-memory/memory.db" || fail "the index is wrong"
# the laptop has no notes on its disk, the key only in RAM, for nobody else
[ -z "$(find "$B" -type f ! -name zustand ! -name gehalten ! -name lock)" ] || fail "something is on the laptop's disk"
[[ $(stat -c %a "$K" "$B") == $'600\n700' ]] || fail "wrong mode"
gut stand
sagt "Zuständig: Alberts PC"
echo "# vom PC" >"$I/data/basic-memory/neu.md"
echo "geändert" >>"$I/data/basic-memory/ideen.md"
abbild "$I/data" >"$t/pc-stand"
abbild "$I/home" >"$t/pc-home"
gut zurueck
lab_bedient
[ -e "$t/abgemeldet" ] || fail "the node is still in the tailnet"
abbild "$L/data" | ohne_geheim | cmp -s - "$t/pc-stand" || fail "the lab does not have the PC's data"
abbild "$L/home" | cmp -s - "$t/pc-home" || fail "the lab does not have the PC's index"
[[ $(<"$L/data/basic-memory/projects/geheim.md") == "$GEHEIM" ]] || fail "the held-back note changed"
[[ $(date -r "$L/data/basic-memory/projects/geheim.md" +%F) == 2026-11-16 ]] || fail "the held-back note has a new date"
abbild "$L"/data.pre-* | cmp -s - "$t/vorher" || fail "the lab's old data is gone"
da "$L"/PAUSE.done-* || fail "the flag was not kept as PAUSE.done"
gut zurueck
sagt "Nichts zu tun."
# a second round works on top of the first; ausschalten refuses while somebody else's job runs
sleep 1 # the names carry seconds
gut hin
touch "$t/pcunits/job-fremd"
schlecht ausschalten
sagt "andere Aufgaben: job-fremd.service"
[ -e "$t/pcunits/job-fremd" ] || fail "a foreign job was stopped"
beiseite "$t/pcunits/job-fremd"
gut ausschalten
sagt "Der PC darf jetzt aus."
lab_bedient
[ -e "$L/data/basic-memory/neu.md" ] || fail "the note is gone after the second round"

# a failed preflight changes nothing
neu
abbild "$L" >"$t/vorher"
vorpruefung() { # NAME SENTENCE
  schlecht hin
  sagt "$2"
  sagt "Es wurde nichts geändert."
  abbild "$L" | cmp -s - "$t/vorher" || fail "$1: the lab changed"
  ! grep -q anlegen "$t/platte.log" 2>/dev/null || fail "$1: container made"
  lab_bedient
}
echo 'MemAvailable:    2000000 kB' >"$t/meminfo"
vorpruefung memory "Zu wenig freier Arbeitsspeicher auf dem Laptop"
echo 'MemAvailable:    8000000 kB' >"$t/meminfo"
echo 'MemAvailable:   11000000 kB' >"$t/pcmeminfo"
vorpruefung pcmemory "keine 12 GB"
echo 'MemAvailable:   60000000 kB' >"$t/pcmeminfo"
echo '/dev/nvme0n1p9 partition 1 0 -2' >>"$t/pcswaps"
vorpruefung swap "Swap"
sed -i 2d "$t/pcswaps"
beiseite "$t/pcunits/bounty-guard"
vorpruefung guard "bounty-guard läuft auf dem PC nicht"
touch "$t/pcunits/bounty-guard"
GEDAECHTNIS_RAMFS=platte vorpruefung ram "nicht im Arbeitsspeicher"
touch "$t/platte-kaputt"
vorpruefung platte "Die Platte im PC ist nicht bereit"
beiseite "$t/platte-kaputt"
touch "$t/kein-image"
vorpruefung image "Das Image fehlt"
beiseite "$t/kein-image" "$t/units/memory-pause.path"
vorpruefung path "memory-pause.path"
touch "$t/units/memory-pause.path" "$t/lab-aus"
vorpruefung lab "Das Lab ist nicht erreichbar."
beiseite "$t/lab-aus"
touch "$t/pc-aus"
vorpruefung pc "Alberts PC ist nicht erreichbar."
beiseite "$t/pc-aus"
echo projects/fehlt >>"$t/ausnahmen"
vorpruefung ausnahme "gibt es auf dem Lab nicht"
echo ../../etc/x >"$t/ausnahmen"
vorpruefung pfad "Falscher Name"
beiseite "$t/ausnahmen"
vorpruefung liste "ausnahmen fehlt"
echo '# leer' >"$t/ausnahmen"
# which partition is ours: only four clean lines count, and the PC never sees anything else
beiseite "$t/pc/gedaechtnis"
falsche_werte() { # SENTENCE LINE...
  printf '%s\n' "${@:2}" >"$t/werte"
  vorpruefung "werte ${*:2}" "$1"
  [ ! -e "$t/pc/gedaechtnis" ] || fail "the PC was touched: ${*:2}"
}
for n in "0 SERIE=" "0 SERIE=\$(touch $t/verstoss)" "0 SERIE=A;B" "1 PARTUUID=0A1B2C3D-1111-4222-8333-444455556666" "1 PARTUUID=0a1b2c3d" \
  "2 START=0x10" "3 SEKTOREN=-1" "3 SEKTOREN=1 # x" "3 GROESSE=4096000"; do
  schlechte=("${werte[@]}")
  schlechte[${n%% *}]=${n#* }
  falsche_werte "werte stimmt nicht" "${schlechte[@]}"
done
falsche_werte "werte stimmt nicht" "${werte[@]:0:3}"
falsche_werte "werte stimmt nicht" "${werte[@]}" MEHR=1
beiseite "$t/werte"
vorpruefung werte "werte fehlt"
[ ! -e "$t/pc/gedaechtnis" ] || fail "the PC was touched without the values"
printf '%s\n' "${werte[@]}" >"$t/werte"

# two runs at once: the second one stops
exec 8>"$B/lock"
flock 8
schlecht hin
sagt "Es läuft schon ein anderer Aufruf"
exec 8>&-

# a failure before the switch: the lab takes over again by itself, with its own data, and the PC is empty
von_selbst() { # SENTENCE
  abbild "$L/data" >"$t/vorher"
  schlecht hin
  sagt "$1"
  sagt "Das Lab übernimmt wieder."
  lab_bedient
  abbild "$L/data" | cmp -s - "$t/vorher" || fail "the lab's data changed"
  [ -z "$(find "$L" -maxdepth 1 \( -name '*.new-*' -o -name '*.pre-*' \))" ] || fail "data was copied back"
}
neu
echo pc >"$t/kopie-kaputt"
von_selbst "Die Kopie stimmt nicht"
[ ! -e "$t/speicher-start" ] || fail "the store started with a wrong copy"
beiseite "$t/kopie-kaputt"
neu
touch "$t/image-falsch"
von_selbst "ist nicht dasselbe wie hier"
beiseite "$t/image-falsch"
neu
echo "siehe projects/geheim" >>"$L/data/basic-memory/lagebild.md"
von_selbst "Die Notizen kommen nicht auf den PC."
sagt "lagebild has something"
neu
python3 -c 'import sqlite3, sys; sqlite3.connect(sys.argv[1]).execute("CREATE TABLE unbekannt (x)")' "$L/home/.basic-memory/memory.db"
von_selbst "unknown schema"
neu
touch "$t/start-kaputt"
von_selbst "antwortet nicht"
# the terminal closes during that way back: it still finishes
neu
touch "$t/hup"
! setsid --wait bash "$here/gedaechtnis" hin >"$t/out" 2>&1 || fail "hin should have failed"
[ -e "$t/hup-kam" ] || fail "the signal was never sent"
lab_bedient
beiseite "$t/start-kaputt"

# a checksum list left over from a release by hand: hin does not begin
neu
echo alt >"$L/PAUSE.manifest"
schlecht hin
sagt "alte Prüfliste"
sagt "Es wurde nichts geändert."
[[ $(<"$L/PAUSE.manifest") == alt ]] || fail "the old list was touched"
lab_bedient

# a container of another run is on the disk: it stays
neu
mkdir "$P"
echo fremd >"$P/zeichen"
schlecht hin
sagt "lässt sich nicht anlegen"
[[ $(<"$P/zeichen") == fremd && -e $t/units/memory && ! -e $L/PAUSE ]] || fail "the other container was touched"
gut stand
sagt "Am PC ist noch nicht aufgeräumt"

# the lab is not proven stopped: the store never starts (memory still runs, then its port still answers)
neu
touch "$t/stopp-kaputt"
schlecht hin
sagt "Das Lab hält das Gedächtnis nicht sicher an."
[ ! -e "$t/speicher-start" ] || fail "the store started while the lab still ran"
beiseite "$t/stopp-kaputt"
[ ! -e "$B/zustand" ] || gut zurueck
lab_bedient
neu
python3 -c '
import socket, sys, time
s = socket.create_server(("127.0.0.1", int(sys.argv[1])), backlog=1000)
time.sleep(600)' "$GEDAECHTNIS_LABPORT" &
port=$!
for _ in {1..100}; do
  (exec 3<>"/dev/tcp/127.0.0.1/$GEDAECHTNIS_LABPORT") 2>/dev/null && break
  sleep 0.05
done
schlecht hin
kill "$port"
wait "$port" 2>/dev/null || true
port=
sagt "Das Lab hält das Gedächtnis nicht sicher an."
[ ! -e "$t/speicher-start" ] || fail "the store started while the lab's port still answered"
lab_bedient

# Tailscale refuses the service: the PC may have taken notes already, so nothing goes back by itself
neu
touch "$t/serve-kaputt"
schlecht hin
sagt "Der PC bleibt zuständig"
container_da
[ ! -e "$t/units/memory" ] || fail "the lab started"
beiseite "$t/serve-kaputt"
gut oeffnen
pc_bedient

# the lab's data changed during the pause: zurueck stops, the PC keeps serving
echo fremd >"$L/data/basic-memory/fremd.md"
schlecht zurueck
sagt "haben sich in der Pause geändert"
pc_bedient
container_da
beiseite "$L/data/basic-memory/fremd.md"

# the lab is off: nothing changes, nothing is removed, the PC stays on
touch "$t/lab-aus"
for b in zurueck ausschalten; do
  schlecht "$b"
  sagt "Schalte es zuerst ein."
  pc_bedient
  container_da
done

# the PC crashes and restarts, the lab is still off: oeffnen starts it again with the laptop's key
echo "# unterwegs" >"$I/data/basic-memory/unterwegs.md"
absturz() {
  for n in speicher netz platte; do [ ! -e "$t/pcunits/job-gedaechtnis-$n" ] || beiseite "$t/pcunits/job-gedaechtnis-$n"; done
  [ ! -e "$I" ] || "$real_mv" "$I" "$P/inhalt"
  beiseite "$t/pc/gedaechtnis" "$t/pc-image"
  [[ $(<"$t/vip") != pc ]] || echo none >"$t/vip"
}
absturz
gut stand
sagt "Der PC bedient gerade nicht."
gut oeffnen
pc_bedient
[ -e "$I/data/basic-memory/unterwegs.md" ] || fail "the note is gone after the crash"
# the laptop restarts: the key comes back from the PC
beiseite "$K"
gut stand
sagt "Der Schlüssel fehlt auf dem Laptop."
gut oeffnen
cmp -s "$K" "$t/pc/gedaechtnis/schluessel" || fail "the key did not come back"
# both lose it: a clear message, nothing is removed
"$real_mv" "$K" "$t/key"
absturz
schlecht oeffnen
sagt "Der Schlüssel fehlt auf dem Laptop und auf dem PC."
container_da
"$real_mv" "$t/key" "$K"
gut oeffnen
beiseite "$t/lab-aus"

# somebody wrote a note with a held-back name on the PC: stop before the lab changes; the PC can serve again
echo neu >"$I/data/basic-memory/projects/geheim.md"
schlecht zurueck
sagt "mit dem Namen einer zurückgehaltenen"
[[ $(<"$t/vip") == none ]] || fail "clients could still write during the look at the names"
container_da
gut oeffnen
pc_bedient
beiseite "$I/data/basic-memory/projects/geheim.md"

# an older phase on the laptop although the PC served: the lab must not start with its old data
cp "$B/zustand" "$t/zustand"
sed -i 's/^bedient/pausiert/' "$B/zustand"
schlecht zurueck
sagt "Der PC hat schon bedient"
pc_bedient
container_da
cp "$t/zustand" "$B/zustand"

# the copy on the lab is wrong: nobody serves, nothing is swapped, nothing is removed, the PC stays on
echo lab >"$t/kopie-kaputt"
schlecht ausschalten
sagt "Die Kopie auf dem Lab stimmt nicht."
sagt "Es wurde nichts entfernt"
niemand_schreibt
container_da
[ -z "$(find "$L" -maxdepth 1 -name '*.pre-*')" ] || fail "a wrong copy was swapped in"
beiseite "$t/kopie-kaputt"

# the PC crashes there, then the lab dies between the two renames; tmpfiles makes an empty data directory at its
# next start; zurueck finishes from each point
absturz
touch "$t/mv-abbruch"
schlecht zurueck
sagt "Weitermachen: gedaechtnis zurueck"
[ ! -e "$t/mv-abbruch" ] || fail "the abort was never reached"
if [ -e "$L/data" ] || ! da "$L"/data.pre-* || ! da "$L"/data.new-*; then fail "not between the renames"; fi
niemand_schreibt
container_da
beiseite "$t/lab-aus"
schlecht hin
schlecht oeffnen
niemand_schreibt
mkdir "$L/data"
gut zurueck
lab_bedient
[ -e "$L/data/basic-memory/unterwegs.md" ] || fail "the note is gone after the abort"
[ -e "$L/home/.basic-memory/memory.db" ] || fail "home is gone after the abort"
[[ $(<"$L/data/basic-memory/projects/geheim.md") == "$GEHEIM" ]] || fail "the held-back note is gone after the abort"

# the store on the PC does not stop: nothing is copied, nothing is removed
neu
gut hin
touch "$t/pc-stopp-kaputt"
schlecht zurueck
sagt "lässt sich nicht sicher anhalten"
container_da
[ -z "$(find "$L" -maxdepth 1 -name '*.new-*')" ] || fail "copied from a running store"
beiseite "$t/pc-stopp-kaputt"
# the lab dies right before it takes over: nothing is removed
LAB_STIRBT='lab_freigeben 2' schlecht zurueck
sagt "Auf dem PC wurde nichts entfernt."
container_da
beiseite "$t/lab-aus"
# Tailscale on the lab refuses the first try: pause.sh tries again
touch "$t/serve-hakt"
gut zurueck
[ -e "$t/serve-hakte" ] || fail "the refusal was never reached"
lab_bedient

# probe: the whole round without the lab and without svc:memory
neu
touch "$t/lab-aus" "$t/probe"
abbild "$L" >"$t/vorher"
gut probe
sagt "Die Probe hat geklappt"
[[ $(wc -l <"$t/speicher-start") == 2 ]] || fail "the store did not start again after the crash"
[ ! -e "$t/up" ] || fail "the trial used Tailscale"
abbild "$L" | cmp -s - "$t/vorher" || fail "the trial changed the lab"
lab_bedient
touch "$t/start-kaputt"
schlecht probe
sagt "Aufräumen: gedaechtnis zurueck"
schlecht hin
beiseite "$t/start-kaputt"
gut zurueck
lab_bedient
beiseite "$t/lab-aus" "$t/probe"

echo OK
