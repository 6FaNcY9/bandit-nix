#!/usr/bin/env bash
# Test for tools/aufraeumen on a fake home, fake /proc and fake liefern queue. Run: tools/aufraeumen.test.sh [script]
set -Eeuo pipefail
trap 'echo "FAIL at line $LINENO" >&2' ERR
here=$(cd "$(dirname "$0")" && pwd)
tool=$(realpath "${1:-$here/aufraeumen}")
t=$(realpath "$(mktemp -d)")
trap 'rm -rf "$t"' EXIT
mkdir -p "$t/bin"
printf '#!/bin/sh\nexit 1\n' >"$t/bin/crontab" # the real crontab must not leak into the reference set
chmod +x "$t/bin/crontab"
export PATH=$t/bin:$PATH
unset XDG_CONFIG_HOME XDG_STATE_HOME
die() { echo "FAIL: $*" >&2; exit 1; }
H=$t/h
fresh() {
  rm -rf "$H" "$t/s" "$t/proc" "$t/q" "$t/z"
  mkdir -p "$H" "$t/s" "$t/proc" "$t/q/warten" "$t/q/geparkt"
  export HOME=$H AUFRAEUMEN_HOME=$H AUFRAEUMEN_STATE=$t/s AUFRAEUMEN_PROC=$t/proc LIEFERN_DIR=$t/q AUFRAEUMEN_NIX=$t/none
}
mk() { mkdir -p "$(dirname "$H/$1")"; printf '%s\n' "${2:-x}" >"$H/$1"; touch -d '30 days ago' "$H/$1"; }
mkd() { mkdir -p "$H/$1"; echo x >"$H/$1/f"; touch -d '30 days ago' "$H/$1/f" "$H/$1"; }
a() { bash "$tool" "$@"; }
# shellcheck disable=SC2012 # state file names are plain ids
plan() { ls -t "$t/s"/plan-*.tsv | head -1; } # newest; ids of the same second get -2, -3
# shellcheck disable=SC2012
man() { ls -t "$t/s"/[0-9]*.tsv | head -1; }
row() { awk -F'\t' -v n="$H/$1" '$3 == n {print $2 " " $7}' "${2:-$(plan)}"; }
stays() { [[ $(row "$1") == "BLEIBT $2" ]] || die "$1: want BLEIBT $2, got '$(row "$1")'"; }
moves() { [[ $(row "$1") == "UMZUG "* ]] || die "$1: want UMZUG, got '$(row "$1")'"; }
snap() { (cd "$1" && find . -printf '%p %y %s\n' | sort && find . -type f -exec md5sum {} + | sort); }

# --hilfe: German, an example, no state touched
fresh
out=$(a --hilfe)
[[ $out == "aufraeumen "* && $out == *"Beispiel:"* && $(wc -l <<<"$out") -le 15 && -z $(ls "$t/s") ]]

# refuses an empty or root home
AUFRAEUMEN_HOME=/ a 2>/dev/null && die "root home accepted"

# dry_run_moves_nothing: tree unchanged, plan with 7 columns
fresh
mk loose.sh
mk notes.md
before=$(snap "$H")
a >/dev/null
[[ $(snap "$H") == "$before" ]] || die "dry run changed the tree"
[[ -f $(plan) ]] || die "no plan"
awk -F'\t' 'NF != 7 {exit 1}' "$(plan)" || die "plan not 7 columns"
moves loose.sh
moves notes.md
[[ $(wc -l <"$t/s/log") == 1 ]]

# one test per stay rule
fresh
mk .hidden
ln -s "$H/loose-target" "$H/a-link"
mk allowed-thing.txt
mkdir -p "$H/.config/aufraeumen"
printf '# comment\nallowed-thing.txt\n' >"$H/.config/aufraeumen/bleibt.txt"
mk abc
mk login.keyring.bak
mk schluessel-x.sh
mkdir -p "$H/repo/.git" "$H/deep/sub/.git"
touch -d '30 days ago' "$H/repo" "$H/deep"
truncate -s 1G "$H/big.img"
touch -d '30 days ago' "$H/big.img"
echo new >"$H/young.txt"
mk queued.sh
mk parked.sh
printf '%s\nSatz\n' "$H/queued.sh" >"$t/q/warten/1.eintrag"
printf '%s\nSatz\n' "$H/parked.sh" >"$t/q/geparkt/2.eintrag"
mk foo.sh
mk foo.sh.bak
mk hooked.sh
mkdir -p "$H/.claude/hooks"
echo 'run ~/hooked.sh and ~/foo.sh.bak now' >"$H/.claude/hooks/x.sh"
mk caller.sh 'bash ~/callee.sh'
mk callee.sh
mk selfnamed.sh 'usage: selfnamed.sh'
mkd busy-cwd
mk busy-fd.log
mkdir -p "$t/proc/100/fd" "$t/proc/101/fd"
ln -s "$H/busy-cwd/inner" "$t/proc/100/cwd"
ln -s "$H/busy-fd.log" "$t/proc/101/fd/3"
mkd freedir
a --ordner >/dev/null
stays .hidden dotfile
stays a-link symlink
stays allowed-thing.txt bleibt
stays abc kurz
stays login.keyring.bak 'geheim?'
stays schluessel-x.sh 'geheim?'
stays repo git
stays deep git
stays big.img gross
stays young.txt jung
stays queued.sh liefern
stays parked.sh liefern
stays hooked.sh referenz
moves foo.sh # foo.sh.bak is named, not foo.sh
stays foo.sh.bak referenz
stays callee.sh skript
moves selfnamed.sh # naming itself does not count
stays busy-cwd benutzt
stays busy-fd.log benutzt
moves freedir

# folders_need_flag
a >/dev/null
stays freedir ordner

# inventar_not_free / inventar_unknown: only "free" rows move
cat >"$t/inv.md" <<'EOF'
| Name | Klasse | Größe | mtime | Git | Referenz |
|---|---|---|---|---|---|
| foo.sh | loose-script | 0.0 MB | 2026-11-13 | - | free |
| selfnamed.sh | loose-script | 0.0 MB | 2026-11-13 | - | .claude/hooks/x.sh, |
EOF
a --inventar "$t/inv.md" >/dev/null
moves foo.sh
stays selfnamed.sh inventar
stays freedir ordner
a --ordner --inventar "$t/inv.md" >/dev/null
stays freedir 'inventar?'

# class_by_extension
fresh
for f in a1.sh a2.patch a3.md a4.log noext a5.tar.gz; do mk "$f"; done
mkd a6dir
a --ordner --apply --ziel "$t/z" >/dev/null
for p in skripte/a1.sh patches/a2.patch berichte/a3.md daten/a4.log daten/noext pakete/a5.tar.gz ordner/a6dir; do
  [[ -e $t/z/$p ]] || die "class: $p missing"
done

# apply_moves_and_logs: manifest, undo script, one log line per run
m=$(man)
id=$(basename "$m" .tsv)
[[ -f $t/s/zurueck-$id.sh && $(wc -l <"$t/s/log") == 1 ]]
grep -q "$id" "$t/s/log"
[[ -z $(find "$H" -mindepth 1 -maxdepth 1 -not -name '.*') ]] || die "apply left files"

# no_overwrite: the target exists → -2 suffix, both contents intact
fresh
mk same.sh new
mkdir -p "$t/z/skripte"
echo old >"$t/z/skripte/same.sh"
a --apply --ziel "$t/z" >/dev/null
[[ $(<"$t/z/skripte/same.sh") == old && $(<"$t/z/skripte/same-2.sh") == new ]]

# undo_roundtrip: through the tool and through the script, also names with spaces and a newline
for how in tool script; do
  fresh
  mk 'with space.txt'
  mk $'new\nline.txt'
  mk a.sh.txt
  mkd adir
  before=$(snap "$H")
  a --ordner --apply --ziel "$t/z" >/dev/null
  m=$(man)
  id=$(basename "$m" .tsv)
  [[ $(wc -l <"$m") == 4 ]] || die "manifest lines: $(cat "$m")"
  [[ $(snap "$H") != "$before" ]]
  if [[ $how == tool ]]; then a zurueck "$id" >/dev/null; else bash "$t/s/zurueck-$id.sh"; fi
  [[ $(snap "$H") == "$before" ]] || die "undo by $how not identical"
done

# failed_move: counted, exit 1, only what really moved is in the undo script
fresh
mk good.sh
mk bad.sh
printf '#!/bin/sh\ncase "$*" in *bad.sh*) exit 1 ;; esac\nexec %s "$@"\n' "$(command -v mv)" >"$t/bin/mv"
chmod +x "$t/bin/mv"
rc=0
out=$(a --apply --ziel "$t/z") || rc=$?
rm "$t/bin/mv"
id=$(basename "$(man)" .tsv)
[[ $rc == 1 && $out == *"Verschoben: 1,"*"FEHLER: 1 nicht verschoben"* ]] || die "failed move: rc $rc, $out"
[[ $(row bad.sh "$(man)") == "FEHLER "* && $(row good.sh "$(man)") == "UMZUG "* && -e $H/bad.sh ]]
[[ $(grep -c '^mv ' "$t/s/zurueck-$id.sh") == 1 ]]
grep -q 'good.sh' "$t/s/zurueck-$id.sh"
grep -q 'FEHLER=1' "$t/s/log"

# undo_never_overwrites: a new file at the old path is reported, not overwritten
fresh
mk clash.sh moved
a --apply --ziel "$t/z" >/dev/null
id=$(basename "$(man)" .tsv)
echo newer >"$H/clash.sh"
out=$(a zurueck "$id" || true)
[[ $(<"$H/clash.sh") == newer && $(<"$t/z/skripte/clash.sh") == moved && $out == *clash.sh* ]]

# breaker: more than 40 candidates without --inventar → nothing moves, exit 0, log ZU VIELE
fresh
for i in $(seq 1 41); do mk "file-$i.txt"; done
before=$(snap "$H")
a --apply --ziel "$t/z" >/dev/null
[[ $(snap "$H") == "$before" && ! -e $t/z ]]
grep -q 'ZU VIELE' "$t/s/log"

# zahl: one line for pult
fresh
mk loose1.txt
mk loose2.sh
mkdir -p "$H/Eingang/2026-12-01/daten"
echo x >"$H/Eingang/2026-12-01/daten/x"
[[ $(a --zahl) == "Eingang: 1 · lose in ~: 2" ]] || die "zahl: $(a --zahl)"
grep -q 'ZU VIELE' "$t/s/log" 2>/dev/null && die "zahl wrote the log"

echo "aufraeumen: all tests passed"
