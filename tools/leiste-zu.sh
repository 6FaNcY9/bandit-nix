#!/usr/bin/env bash
# leiste-zu ARBEIT WAYBAR-STREAM NAME: the bar closes a session. Its menu has asked: the "j" is the owner's.
# The same `arbeit zu` as anywhere, without --ja: it refuses under a Claude and with a CLAUDECODE in the bar's own environment.
# A refusal is told. Its text names the session: only when stream mode is off for sure (exit 1).
set -euo pipefail
out=$(echo j | "$1" zu "$3" 2>&1) && exit 0
rc=0
"$2" status >/dev/null 2>&1 || rc=$?
grund=${out##*$'\n'}
grund=${grund#arbeit: }
[[ $rc == 1 && -n ${XDG_RUNTIME_DIR:-} && -n $grund ]] || grund="Grund: im Terminal »arbeit zu« aufrufen"
notify-send -a arbeit -- "Sitzung nicht geschlossen" "$grund"
