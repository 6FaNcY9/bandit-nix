# Werkbank: per-project dev layout (Mod+D)

Status: approved by owner 2026-12-11 ("ok nice" on the browser mockup; owner said "mach einfach").

## Why
The cockpit (Mod+C) is a spectator stand: Claude + big lage board + shell. The owner has no place to see
and change code, and no seat for the free fallback `freecode` when Claude is gone. The owner also finds
the big lage pane on the right not useful.

## Goals
- Mod+D: pick a project (git repos under `~/src`, rofi), open ONE kitty window (class `werkbank`) in that dir.
- Tab 1 "Code" (kitty `splits`): left nvim (file tree + git change signs), right top AI pane `ki`,
  right bottom shell = tmux session `sicht` started in the project dir (`zeig` keeps working).
- Tab 2 "Git": lazygit. Tab 3 "Dateien": yazi. Tab 4 "Tests": shell in project dir.
- Bottom: one-line lage strip (what Claude does, liefern queue, last Fund). Key to open full lage.
- `ki`: runs `claude`; when it exits non-zero or cannot start, offers `freecode` (Enter = start).
- direnv hooks in the shell (project env loads by itself), if not already on.

## Non-goals
- No change to Mod+C cockpit, `tools/lage.py` internals, or the lage branches (feat/lage-arbeit, feat/lage-cockpit-space).
- No session restore (tmux-resurrect) for now.

## Approaches
1. kitty session file per launch + small launcher script (picked): reuses kitty `splits` like the cockpit,
   no new daemon, easy to test.
2. tmux-only layout (tmuxp/sesh): second multiplexer layer inside kitty, more keys to learn. Rejected.
3. Zellij: new tool and config, duplicates kitty. Rejected.

## Lage strip
If `lage` has no one-line mode, use a tiny pane running a loop that prints the board's newest
`## Funde` line + `liefern -n` count every 10 s. Builder's call; must not edit lage.py.

## Constraints
- Nix: modules/user/... (HM), scripts like `scripts.nix`; tests like `tools/hypr-cockpit.test.sh`.
- Laptop only. Deploy via `liefern`.
- Owner has dyslexia: German labels, short.

## Left to builder
nvim plugin choice for tree + git signs (neo-tree or nvim-tree; gitsigns), rofi picker details, exact keys.
