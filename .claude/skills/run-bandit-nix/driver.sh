#!/usr/bin/env bash
# Drives the desktop of this repo (Hyprland + modules/user/desktop/leiste) step by step in the cage of tools/desktop-probe.
#   driver.sh run [SCENE] [DIR] <steps   one step per line, photos go to DIR
#   driver.sh tests [PART...]            the probe's own test parts, each in its own cage, at the same time
# It reuses the functions of desktop-probe and only replaces innen(), what runs inside the cage; tests call the probe's own one.
set -euo pipefail

if [[ ${1:-} != _cage ]]; then
  repo=$(cd "$(dirname "$0")/../../.." && pwd)
  tmp=$(mktemp -d "${TMPDIR:-/tmp}/run-bandit-nix.XXXXXX")
  # a killed driver takes its cages along
  trap 'kill $(jobs -p) 2>/dev/null || true; rm -rf -- "$tmp"' EXIT
  bin=${PROBE_BIN:-$(nix build "$repo#desktop-probe" --no-link --print-out-paths --no-update-lock-file --max-jobs 1 --cores 4)/bin/desktop-probe}
  # the QML of the working tree, also files git does not know yet
  export PROBE_LEISTE=${PROBE_LEISTE:-$repo/modules/user/desktop/leiste}
  shell=$(sed -n '1s/^#!//p' "$bin") # the probe starts $BASH again in the cage, where only /nix exists
  anchor='case ${1:-} in'
  [[ $(grep -cxF "$anchor" "$bin") == 1 ]] || { echo "driver: desktop-probe changed, no single line '$anchor' to hook into" >&2; exit 1; }
  {
    sed "/^case \${1:-} in\$/,\$d" "$bin"
    sed '1,/^# == cage ==$/d' "$0"
    sed -n "/^case \${1:-} in\$/,\$p" "$bin"
  } >"$tmp/probe"

  case ${1:-} in
  run)
    scene=${2:-alltag} dir=$(realpath -m -- "${3:-/tmp/shots}")
    mkdir -p "$dir"
    rm -f -- "$dir/end.png" # never the one of an earlier run
    mkfifo "$tmp/photos"
    {
      bad=0
      while read -r name data; do
        if base64 -d <<<"$data" >"$dir/$name.png"; then echo "photo $dir/$name.png"; else bad=1; fi
      done <"$tmp/photos"
      exit "$bad"
    } &
    reader=$!
    rc=0
    "$shell" "$tmp/probe" foto "$scene" "$dir/end.png" <&0 7>"$tmp/photos" & # in the background, so that a signal reaches the trap
    wait $! || rc=$?
    wait "$reader" || rc=1
    exit "$rc"
    ;;
  tests)
    shift
    parts=("$@")
    # menue is testen() and testen_stream(), the others are every testen_NAME() of the probe
    ((${#parts[@]})) || mapfile -t parts < <(echo menue && sed -n 's/^testen_\([a-z]*\)() .*/\1/p' "$bin" | grep -vx stream)
    pids=()
    for p in "${parts[@]}"; do
      { echo "PART=$p" && cat "$tmp/probe"; } >"$tmp/probe-$p" # the cage clears the environment
      "$shell" "$tmp/probe-$p" last 1 >"$tmp/$p.log" 2>&1 &
      pids+=($!)
    done
    rc=0
    for i in "${!pids[@]}"; do
      p=${parts[i]} state=ok
      wait "${pids[i]}" || { state=FAILED rc=1; }
      echo "$state $p: $(grep -c '^ok ' "$tmp/$p.log" || true) checks passed"
      [[ $state == ok ]] || { grep -B40 -A5 '^FEHLT' "$tmp/$p.log" || tail -n 20 "$tmp/$p.log"; }
    done
    exit "$rc"
    ;;
  *)
    sed -n '2,4p' "$0" >&2
    exit 2
    ;;
  esac
fi
# == cage ==
drv_photo() {
  [[ "$*" =~ ^[A-Za-z0-9_-]+$ ]] || { echo "photo: only letters, digits, _ and - in the name" >&2; return 1; }
  rm -f "/probe/$1.png"
  sleep 0.4
  grim -o PROBE "/probe/$1.png"
  printf '%s %s\n' "$1" "$(base64 -w0 "/probe/$1.png")" >&7
}
drv_step() {
  local cmd=${1:-}
  shift || true
  case $cmd in
  key) tasten "$@" ;;
  super)
    super "$@"
    sleep 0.5 # a menu gets the keyboard a moment after its window, keys before that are lost
    ;;
  click)
    [[ "$*" =~ ^[0-9]+\ [0-9]+(\ rechts)?$ ]] || { echo "click X Y [rechts]" >&2; return 1; }
    klick "$@"
    ;;
  photo) drv_photo "$@" ;;
  menu) menue_auf ;;
  notify) notify-send -a Beispiel "$@" ;;
  wait) sleep "$1" ;;
  calls) cat /probe/aufrufe.log ;;
  layers) hyprctl layers -j | jq -r '.PROBE.levels[][] | "\(.namespace) \(.x),\(.y) \(.w)x\(.h)"' ;;
  windows) hyprctl clients -j | jq -r '.[] | "\(.workspace.id) \(.class) \(.title)"' ;;
  log) sed 's/\x1b\[[0-9;]*m//g' /probe/leiste.log | grep -v -e 'missing from property set' -e textinput || true ;;
  sh) eval "$*" ;;
  *) echo "unknown step: $cmd" >&2 && return 1 ;;
  esac
}
eval "probe_$(declare -f innen)" # the probe's own one, for tests
innen() {
  # shellcheck disable=SC2034 # starte sets qs
  local qs zeile ok rc=0
  if [[ $1 == last ]]; then # driver.sh tests
    local t
    if [[ $PART == menue ]]; then # the whole test without the parts that run beside it; stream only passes right after testen()
      for t in $(declare -F | sed -n 's/.* \(testen_.*\)/\1/p'); do [[ $t == testen_stream ]] || eval "$t() { :; }"; done
      PART=""
    fi
    probe_innen test "$PART"
    return
  fi
  export TMUX_TMPDIR=$XDG_RUNTIME_DIR # as in the probe, where arbeit looks for the server
  exec 6<&0 </dev/null
  starte "$2"
  maus_an
  echo "ready $2"
  while IFS= read -r zeile <&6 || [[ -n $zeile ]]; do
    [[ -n $zeile && $zeile != \#* ]] || continue
    echo "> $zeile"
    local -a w
    if [[ $zeile == sh\ * ]]; then w=(sh "${zeile#sh }"); else mapfile -t w < <(python3 -c 'import shlex, sys; print(*shlex.split(sys.argv[1]), sep="\n")' "$zeile"); fi
    # a shell of its own, not behind ||: every command in the step counts, and a typo ends only the step
    set +e
    (
      set -e
      drv_step "${w[@]}"
    )
    ok=$?
    set -e
    ((ok == 0)) || { echo "FAILED: $zeile" && rc=1; }
  done
  ((rc == 0)) || drv_photo end # the probe copies its photo only after success
  grim -o PROBE /probe/foto.png
  return "$rc"
}
