#!/usr/bin/env bash
# Layout and window count of the active workspace as Waybar JSON: `tiling · 3 windows`,
# `cockpit · …` while the master layout (Mod+C) is on, `full · …` with a fullscreen window.
# No windows or a failing hyprctl hide the module.
set -euo pipefail

ws=$(hyprctl activeworkspace -j 2>/dev/null) || { echo '{"text":""}'; exit 0; }
jq -c '
  (.windows // 0) as $n
  | if $n < 1 then {text: ""}
    else {text: "\(if .hasfullscreen then "full" elif .tiledLayout == "master" then "cockpit" else "tiling" end) · \($n) window\(if $n == 1 then "" else "s" end)"}
    end' <<<"$ws" 2>/dev/null || echo '{"text":""}'
