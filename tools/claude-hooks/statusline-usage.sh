#!/usr/bin/env bash
# Statusline wrapper: saves Claude's rate limits to ~/.cache/claude-usage.json (for usage pacing + waybar), then runs claude-hud.
# Inside tmux the HUD goes to the pane option @hud (shown in tmux's second status line) and Claude's own line stays empty,
# so the shell pane below sits right under Claude's input (owner 2026-12-16).
in=$(cat)
lim=$(printf '%s' "$in" | jq -c '.rate_limits // empty' 2>/dev/null) || lim=
[ -n "$lim" ] && printf '%s\n' "$lim" > ~/.cache/claude-usage.json.tmp && mv ~/.cache/claude-usage.json.tmp ~/.cache/claude-usage.json
bun=$(command -v bun) || exit 0
out=$(printf '%s' "$in" | "$bun" --env-file /dev/null /home/vino/.claude/plugins/claude-hud/statusline.mjs)
if [ -n "${TMUX_PANE:-}" ] && command -v tmux >/dev/null; then
  # tmux status cannot draw ANSI colors: strip them, lines joined with " · "
  hud=$(printf '%s' "$out" | sed -E 's/\x1b\[[0-9;]*m//g' | paste -sd'\t' | sed 's/\t/ · /g')
  tmux set -p -t "$TMUX_PANE" @hud "$hud" && tmux refresh-client -S 2>/dev/null
  exit 0
fi
printf '%s' "$out"
