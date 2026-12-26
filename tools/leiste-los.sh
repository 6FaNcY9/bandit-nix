#!/usr/bin/env bash
# leiste-los LOS: the bar's button "Los". Opens the menu `los` in a floating kitty, a second click closes it. Its place and its
# largest size: hyprland/rules.nix. The lock lives as long as the window, so there is never a second one.
set -euo pipefail

rc=0
flock --nonblock --close --conflict-exit-code 75 "$XDG_RUNTIME_DIR/leiste-los" \
  kitty --class los --title Los -o remember_window_size=no -o initial_window_width=130c -o initial_window_height=36c "$1" || rc=$?
((rc == 75)) || exit "$rc"
hyprctl dispatch 'hl.dsp.window.close({ window = "class:^(los)$" })' >/dev/null
