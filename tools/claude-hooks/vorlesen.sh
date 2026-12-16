#!/usr/bin/env bash
# Stop hook: read Claude's last reply aloud, quietly, with local Piper TTS.
# Only for sessions switched on with /vorlesen; waits until that exact kitty window has focus.
# Only one voice at a time: a new reply stops whatever any session is saying.
dir=~/.local/state/vorlesen
input=$(cat)
sid=$(printf '%s' "$input" | jq -r '.session_id // empty')
marker=$dir/$sid
[ -n "$sid" ] && [ -f "$marker" ] || exit 0
read -r window kitty_sock kitty_win <"$marker"
transcript=$(printf '%s' "$input" | jq -r '.transcript_path // empty')
last=$(printf '%s' "$input" | jq -r '.last_assistant_message // empty')
# Transcript is written slightly after Stop fires; wait so the newest reply is in it.
[ -z "$last" ] && sleep 2

# Last assistant text block; drop code blocks, markdown marks and URLs.
text=$({ [ -n "$last" ] && printf '%s' "$last" || jq -rs '[.[] | select(.type=="assistant") | [.message.content[]? | select(.type=="text") | .text] | join(" ") | select(length>0)] | last // empty' "$transcript" 2>/dev/null; } |
  awk '/^```/{c=!c; next} !c' | sed -E 's#https?://[^ ]+##g; s/[`*_#>|]//g' | head -c 1500)
[ -n "$text" ] || exit 0

focused() {
  [ "$(hyprctl activewindow -j 2>/dev/null | jq -r .address)" = "$window" ] || return 1
  [ -z "$kitty_sock" ] && return 0
  kitten @ --to "$kitty_sock" ls 2>/dev/null |
    jq -e --argjson w "${kitty_win:-0}" 'any(.[].tabs[].windows[]; .id == $w and .is_focused)' >/dev/null
}

pidfile=$marker.pid
[ -f "$pidfile" ] && kill "$(cat "$pidfile")" 2>/dev/null # a newer reply replaces an older waiting one
voice=~/.local/share/piper-voices/de_DE-thorsten-medium.onnx
(
  for _ in $(seq 3600); do
    focused && break
    sleep 1
  done
  # One voice for all sessions: stop the speaker of any session, then become the speaker.
  exec 9>"$dir/spricht.lock"
  flock 9
  [ -f "$dir/spricht.pgid" ] && kill -- -"$(cat "$dir/spricht.pgid")" 2>/dev/null
  setsid bash -c 'printf "%s" "$1" | nix run nixpkgs#piper-tts -- -m "$2" --length-scale 0.94 --volume 0.35 --output-raw 2>/dev/null | aplay -q -f S16_LE -r 22050 -c 1' _ "$text" "$voice" &
  echo $! >"$dir/spricht.pgid"
  flock -u 9
  wait
) >/dev/null 2>&1 &
echo $! >"$pidfile"
disown
exit 0
