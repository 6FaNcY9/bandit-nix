# schlange: one job after the other for slayerpc and the lab's card, so neither stands idle while work is waiting.
# A job is a bash script in $SCHLANGE_DIR/warten; the lowest name goes first. It starts when slayerpc has at least 6 of
# its 8 places free and the lab's card is below 83 degrees. A line "# nach: UNIT" in it waits for the end of that user
# unit, a line "# lab reicht" lets it start while slayerpc is away. A job goes warten -> laeuft -> fertig or fehler, its
# output to log/. After a stop of this program a job starts again, so it must be able to continue where it was.
dir=${SCHLANGE_DIR:-$HOME/schlange}
pause=${SCHLANGE_PAUSE:-10}
slots=${SCHLANGE_SLOTS:-http://127.0.0.1:18083/slots}
mkdir -p "$dir"/{warten,laeuft,fertig,fehler,log}
exec 9>"$dir/lock"
flock -n 9 || { echo "schlange laeuft schon"; exit 1; }
shopt -s nullglob
say() { echo "$(date '+%F %H:%M:%S') $*"; }
for j in "$dir"/laeuft/*.sh; do mv -n "$j" "$dir/warten/" && say "zurueck: ${j##*/}"; done

frei() { # JOB; three looks in a row, a job has short gaps between its questions
  local n t
  for _ in 1 2 3; do
    n=$(curl -sf -m 5 "$slots" | jq '[.[] | select(.is_processing)] | length')
    [[ -n $n ]] || { grep -q '^# lab reicht' "$1" && n=0; } || return 1
    ((n <= 2)) || return 1
    sleep "$((pause / 2))"
  done
  t=$(nvidia-smi --query-gpu=temperature.gpu --format=csv,noheader,nounits | cut -d. -f1) && [[ -n $t && $t -lt 83 ]]
}

while :; do
  for j in "$dir"/warten/*.sh; do
    nach=$(sed -n 's/^# nach: *//p' "$j" | head -1)
    if [[ -n $nach ]] && systemctl --user is-active -q "$nach"; then continue; fi
    frei "$j" || continue
    n=${j##*/}
    mv "$j" "$dir/laeuft/$n"
    say "start: $n"
    rc=0
    bash "$dir/laeuft/$n" >>"$dir/log/${n%.sh}.log" 2>&1 9>&- || rc=$?
    ziel=fertig
    [[ $rc -eq 0 ]] || ziel=fehler
    mv "$dir/laeuft/$n" "$dir/$ziel/$(date +%Y%m%d-%H%M%S)-$n"
    say "$ziel: $n (rc $rc)"
    break
  done
  sleep "$pause"
done
