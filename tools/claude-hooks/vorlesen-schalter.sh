#!/usr/bin/env bash
# Toggle read-aloud for this Claude session; remembers its Hyprland window and kitty window.
# Keyed by session id: kitty window ids restart at 1 in every kitty instance, so they collide.
dir=~/.local/state/vorlesen
sid=${CLAUDE_CODE_SESSION_ID:-}
[ -n "$sid" ] || {
  echo "Vorlesen geht hier nicht (keine Sitzungs-Kennung)"
  exit 0
}
marker=$dir/$sid
mkdir -p "$dir"
if [ -f "$marker" ]; then
  rm -f "$marker"
  echo "Vorlesen AUS"
else
  # Own kitty OS window by its pid; the focused window may be another one (phone remote, other app).
  addr=$(hyprctl clients -j | jq -r --argjson p "${KITTY_PID:-0}" 'first(.[] | select(.pid == $p) | .address) // empty')
  [ -n "$addr" ] || addr=$(hyprctl activewindow -j | jq -r .address)
  printf '%s %s %s\n' "$addr" "${KITTY_LISTEN_ON:-}" "${KITTY_WINDOW_ID:-}" >"$marker"
  echo "Vorlesen AN"
fi
