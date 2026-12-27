#!/usr/bin/env bash
# Data for the desktop bar (modules/user/desktop/leiste), one JSON line: failed units (system + user; null when systemd does
# not answer, so silence never reads as "all fine"), use of / in % (null: unknown), the lab's DNS shield ("" off the tailnet).
set -euo pipefail

fehler=null
if sys=$(timeout 5 systemctl --failed --no-legend --plain 2>/dev/null) &&
  usr=$(timeout 5 systemctl --user --failed --no-legend --plain 2>/dev/null); then
  fehler=$(printf '%s\n%s\n' "$sys" "$usr" | grep -c . || true)
fi
platte=$(timeout 3 df --output=pcent / 2>/dev/null | tail -n 1 | tr -dc 0-9) || platte=""
dns=$(waybar-dns 2>/dev/null | jq -r '{ok: "ok", off: "offen"}[.class // ""] // ""' 2>/dev/null) || dns=""
jq -cn --argjson fehler "$fehler" --argjson platte "${platte:-null}" --arg dns "$dns" '{fehler: $fehler, platte: $platte, dns: $dns}'
