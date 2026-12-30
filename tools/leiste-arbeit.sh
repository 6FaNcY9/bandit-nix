#!/usr/bin/env bash
# Data for the desktop bar (modules/user/desktop/leiste), one JSON line about the work on this laptop, read only here:
#   git    branch and state of the folder in the terminal in front, null without one
#   ports  what listens and was started by hand in a terminal, offen: other devices reach it
#   bau    seconds since the oldest running build began, null without one
set -euo pipefail

ordner() { # the folder of the terminal in front
  local pid titel shell vorn
  IFS=$'\t' read -r pid titel < <(timeout 2 hyprctl activewindow -j 2>/dev/null |
    jq -r 'select((.class // "") | test("^(kitty|cockpit|foot)$")) | [.pid, .title] | @tsv' 2>/dev/null) || return 0
  # tmux sets the title to the session's name, the folder is that of its pane
  if [[ -n $titel ]] && timeout 2 tmux has-session -t "=$titel" 2>/dev/null; then
    timeout 2 tmux display-message -p -t "=$titel:" '#{pane_current_path}' 2>/dev/null || true
    return
  fi
  shell=$(pgrep -o -P "$pid" 2>/dev/null) || return 0
  vorn=$(ps -o tpgid= -p "$shell" 2>/dev/null | tr -d ' ') || return 0
  readlink "/proc/$vorn/cwd" 2>/dev/null || readlink "/proc/$shell/cwd" 2>/dev/null || true
}

git=null
dir=$(ordner)
dir=$(realpath -e -- "${dir:-/}" 2>/dev/null) || dir=/
# nothing of an engagement is read or shown, also not through a link
live=$(realpath -m -- "$HOME/src/sec/live") pentest=$(realpath -m -- "$HOME/pentest")
case $dir/ in
// | "$live/"* | "$pentest/"*) ;;
*)
  # a repository around such a folder: without that part
  oben=$(timeout 3 git -C "$dir" rev-parse --show-toplevel 2>/dev/null) || oben=""
  ohne=()
  for x in "$live" "$pentest"; do
    if [[ -n $oben && $x == "$oben"/* ]]; then ohne+=(":(top,exclude,literal)${x#"$oben"/}"); fi
  done
  ((${#ohne[@]} == 0)) || ohne=(-- :/ "${ohne[@]}")
  # no lock and no file system monitor: this only looks
  if stand=$(timeout 3 git --no-optional-locks -c core.fsmonitor=false -C "$dir" status --porcelain=v2 --branch "${ohne[@]}" 2>/dev/null); then
    git=$(awk -v OFS='\t' '
      $2 == "branch.oid" {oid = substr($3, 1, 7)}
      $2 == "branch.head" {zweig = $3}
      $2 == "branch.ab" {vor = substr($3, 2); nach = substr($4, 2)}
      $1 != "#" {n++}
      END {print (zweig == "(detached)" ? oid : zweig), n + 0, vor + 0, nach + 0}' <<<"$stand" |
      jq -Rc --arg ordner "$dir" 'split("\t") | {ordner: $ordner, zweig: .[0], geaendert: (.[1] | tonumber), vor: (.[2] | tonumber), nach: (.[3] | tonumber)}')
  fi
  ;;
esac

# One list of the processes for both. ss names the process only for the owner's own ones; Claude opens a port per session,
# that is no news.
rest=$(awk '
  FNR == NR {
    tty[$1] = $2; name[$1] = $5 ~ /(^|\/)claude(\/versions\/[0-9.]+)?$/ ? "claude" : $4
    if ($4 ~ /^(nixos-rebuild|nix-build|cargo|make|ninja|gradle)$/ || ($4 == "nix" && $0 ~ / (build|flake check)( |$)/))
      if (!bauten++ || $3 > alt) alt = $3
    next
  }
  match($0, /pid=[0-9]+/) {
    pid = substr($0, RSTART + 4, RLENGTH - 4)
    if (!(pid in tty) || tty[pid] == "?" || name[pid] == "claude") next
    port = $5; sub(/.*:/, "", port)
    offen[port] = offen[port] || $5 !~ /^(127\.|\[::1\]|\[::ffff:127\.)/
  }
  END {
    for (p in offen) liste = liste (liste == "" ? "" : ",") "{\"port\":" p ",\"offen\":" (offen[p] ? "true" : "false") "}"
    print "{\"ports\":[" liste "],\"bau\":" (bauten ? alt : "null") "}"
  }' <(ps -eo pid=,tty=,etimes=,comm=,args=) <(timeout 3 ss -Htulnp 2>/dev/null))

jq -cn --argjson git "$git" --argjson rest "$rest" '{git: $git, ports: ($rest.ports | sort_by([(.offen | not), .port])), bau: $rest.bau}'
