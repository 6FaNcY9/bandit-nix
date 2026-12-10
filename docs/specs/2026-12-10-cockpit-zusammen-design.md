# Cockpit "zusammen": shared terminal, live code, own browser

Status: approved under full-auto (owner, 2026-12-10). Idea source: note `ideen`, "Nerdy Cockpit-App".

## Why
vino wants one place where vino and Claude look at the same code, check it and change it together,
plus a separate browser for bug bounty and browser development, all inside the cockpit (Mod+C).

## Approaches
1. New cockpit app (own TUI/GUI with terminal + browser embedded). Big, fragile, duplicates kitty/tmux/browser. Rejected.
2. Wire existing parts into the cockpit (picked): the shared tmux session `sicht` used by `zeig`
   becomes the cockpit's lower pane; nvim reloads files changed by Claude; one isolated browser
   profile Claude can watch over a local DevTools port.
3. Browser via claude-in-chrome only. Needs Google Chrome + extension install by hand and shares the
   personal profile; bad for bug bounty isolation. Rejected as the main path.

## Goals
- Cockpit lower pane = tmux session `sicht` (`tmux new-session -A -s sicht`). `zeig` then sees an
  attached client and does not open its own window anymore.
- Claude shows code there with `zeig -n nvim +LINE FILE`; Claude edits the file with its tools and
  nvim reloads it on its own (autoread + checktime on FocusGained/BufEnter/CursorHold and a 1 s timer;
  never overwrite unsaved buffer changes; nvim warns as usual on conflict).
- `cockpit-browser`: Brave with its own data dir (`~/.local/share/cockpit-browser`), own Wayland class
  `cockpit-browser`, DevTools on 127.0.0.1:9222 only. Keybind opens it on the current workspace
  (tiled, not sent to workspace 2). Second press focuses the running one.
- One line each in ~/.claude/CLAUDE.md (owner file, outside repo) on how to use both.

## Non-goals
- No proxy (Burp/Caido live on bandit-lab only); add later if wanted.
- No per-session tmux windows (zeig's existing shortcut stays).

## Anti-goals
- The browser must not touch the personal Brave/Firefox profile or cookies.
- DevTools port must never listen on anything but 127.0.0.1.

## Risks
- Any local process can drive the cockpit browser via port 9222 while it runs. Accepted: isolated profile, localhost only.
- `zeig -n` types into whatever runs in `sicht`; if nvim is open, keys go to nvim. Close nvim (`:q`) first.

## Left to the builder
- Free keybind (proposal Mod+Shift+B, check bindings.nix), window rule in rules.nix, test updates.
