#!/usr/bin/env bash
# Drives the desktop of this repo (Hyprland + modules/user/desktop/leiste) step by step in the cage of tools/desktop-probe.
#   driver.sh run [SCENE] [DIR] <steps   one step per line, photos go to DIR
#   driver.sh tests [PART...]            the probe's own test parts, each in its own cage, at the same time
# It reuses the functions of desktop-probe and only replaces innen(), what runs inside the cage.
set -euo pipefail

if [[ ${1:-} != _cage ]]; then
  repo=$(cd "$(dirname "$0")/../../.." && pwd)
  tmp=$(mktemp -d "${TMPDIR:-/tmp}/run-bandit-nix.XXXXXX")
  trap 'rm -rf -- "$tmp"' EXIT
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
    mkfifo "$tmp/photos"
    while read -r name data; do
      base64 -d <<<"$data" >"$dir/$name.png" && echo "photo $dir/$name.png"
    done <"$tmp/photos" &
    rc=0
    "$shell" "$tmp/probe" foto "$scene" "$dir/end.png" 7>"$tmp/photos" || rc=$?
    wait
    exit "$rc"
    ;;
  tests)
    shift
    parts=("$@")
    ((${#parts[@]})) || parts=(menue sitzungen meldungen funk)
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
      [[ $state == ok ]] || { grep -A5 '^FEHLT' "$tmp/$p.log" || tail -n 20 "$tmp/$p.log"; }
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
  click) klick "$@" ;;
  photo) drv_photo "$1" ;;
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
innen() {
  # shellcheck disable=SC2034 # starte sets qs
  local qs zeile rc=0
  if [[ $1 == last ]]; then # driver.sh tests
    case $PART in
    menue) # starts the desktop itself; the stream part only passes right after it, as in desktop-probe
      testen
      testen_stream
      ;;
    *)
      starte alltag
      maus_an
      "testen_$PART"
      ;;
    esac
    return
  fi
  exec 6<&0 </dev/null
  starte "$2"
  maus_an
  echo "ready $2"
  while IFS= read -r zeile <&6; do
    [[ -n $zeile && $zeile != \#* ]] || continue
    echo "> $zeile"
    local -a w
    if [[ $zeile == sh\ * ]]; then w=(sh "${zeile#sh }"); else mapfile -t w < <(python3 -c 'import shlex, sys; print(*shlex.split(sys.argv[1]), sep="\n")' "$zeile"); fi
    drv_step "${w[@]}" || { echo "FAILED: $zeile" && rc=1; }
  done
  grim -o PROBE /probe/foto.png
  return "$rc"
}
