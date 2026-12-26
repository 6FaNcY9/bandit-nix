---
name: run-bandit-nix
description: Run, drive, test and screenshot bandit-nix. Use when asked to start the desktop or the bar (leiste), open its menu, press keys, click, take a screenshot, check a QML or Hyprland change in the running shell, run the desktop-probe or script tests, or evaluate the bandit-lab host.
---

bandit-nix is a NixOS flake. What can be run and seen is the laptop's desktop: Hyprland plus the bar and menu in
`modules/user/desktop/leiste` (Quickshell). `tools/desktop-probe` starts it in a cage (bwrap, no screen, invented
data) that never touches the owner's running desktop. `.claude/skills/run-bandit-nix/driver.sh` drives that cage step by step.

All paths are relative to the repository root (or a worktree of it).

## Prerequisites

NixOS or Linux with Nix flakes, and a render node (`ls /dev/dri/renderD*`). Nothing to install: the driver builds
`.#desktop-probe` itself (about 5 s when the store is warm). Only one Nix build or evaluation at a time on the laptop.

## Run (agent path)

Steps on stdin, one per line. About 8 s until `ready`, then live:

```bash
.claude/skills/run-bandit-nix/driver.sh run alltag /tmp/shots <<'EOF'
super i
key Right
sh wpctl get-volume @DEFAULT_AUDIO_SINK@
photo menu
key 4
photo wlan
key Escape
notify "Hallo" "Eine Meldung"
photo notify
EOF
```

Photos land in `/tmp/shots/<name>.png` (2256x1504), the last state always in `end.png`. Look at them. The volume
prints `0.50`: the menu took the key. Exit code 1 when a step failed;
`FAILED: <step>` names it and the next steps still run.

| step | what it does |
|---|---|
| `super i\|c\|n\|punkt\|zirkumflex` | real key with Super: menu, sessions, next session, notifications (`punkt 65` is with Shift) |
| `key NAME...` | key presses with xkb names: `Down Return Escape 4 m` |
| `click X Y [rechts]` | left or right click, pixels as in the photo |
| `photo NAME` | screenshot |
| `menu` | opens the menu without a key |
| `notify TITLE TEXT` | sends a notification |
| `calls` | which commands the bar has called (they are all stand-ins) |
| `layers`, `windows` | positions of bar, menu and popups; the invented windows |
| `log` | log of the bar without the known noise |
| `wait SECONDS`, `sh CODE` | pause; any bash inside the cage (`hyprctl`, `wpctl`, `jq`), each step in a shell of its own |

The second word is the scene, the invented data to start with: `alltag`, `leer`, `stream`, `warnungen`, `einsatz` …
(`nix run .#desktop-probe -- hilfe` lists them).

Live, one step at a time, in a tmux server of its own:

```bash
tmux -L runskill -f /dev/null new-session -d -s app -x 160 -y 50 ".claude/skills/run-bandit-nix/driver.sh run alltag /tmp/live; sleep 60"
timeout 40 bash -c 'until tmux -L runskill capture-pane -t app -p | grep -q "^ready"; do sleep 0.2; done'
tmux -L runskill send-keys -t app 'super i' Enter 'key 9' Enter 'photo calendar' Enter
sleep 4
tmux -L runskill capture-pane -t app -p
tmux -L runskill kill-server
```

## One scene, one photo

```bash
nix run .#desktop-probe -- foto menue /tmp/menue.png
```

## Test

The probe's own checks, each part in its own cage, all at the same time. About 200 checks in 2 minutes: run it in the
background or with a timeout of 5 minutes.

```bash
.claude/skills/run-bandit-nix/driver.sh tests
```

While working on one part, name it (`menue`, or `NAME` of a `testen_NAME` in `tools/desktop-probe`):

```bash
.claude/skills/run-bandit-nix/driver.sh tests funk
```

## Direct invocation

Scripts in `tools/` have a test beside them that runs without Nix, in seconds:

```bash
bash tools/leiste.test.sh
bash tools/farbe.test.sh
bash tools/launcher.test.sh
```

A change for the server: does `bandit-lab` still evaluate? About 40 s, builds nothing:

```bash
nix eval --raw .#nixosConfigurations.bandit-lab.config.system.build.toplevel.drvPath --no-update-lock-file
```

## Gotchas

- **A key right after a menu opens is lost.** The window is there before it has the keyboard. `super` and `menu` wait
  for that; after opening a menu through `sh` or `click`, put a `wait 0.5` first.
- **The bar comes from the working tree, the rest from the build.** The driver sets `PROBE_LEISTE` to
  `modules/user/desktop/leiste`, so new QML files count before `git add`. Another copy: `PROBE_LEISTE=DIR driver.sh …`.
- **Part `menue` also runs `testen_stream`.** Alone, the stream part fails at "Terminals heißen gleich"; it only
  passes right after the menu part, as in `desktop-probe test`.
- **The cage has `/nix` but no `/run/current-system`, and its environment is cleared.** A script that starts itself
  again in there needs the bash from the store, and variables have to be written into the script.
- **The caller's `PATH` leaks into the cage behind the probe's own.** `xargs` worked from a full shell and was missing
  in a clean one. Use only what `runtimeInputs` in `pkgs/desktop-probe/default.nix` names.
- **The driver hooks into the line `case ${1:-} in` of `tools/desktop-probe`** and uses its functions (`starte`,
  `maus_an`, `tasten`, `super`, `klick`). If that line changes, it stops with a message.

## Troubleshooting

- **`bwrap: execvp /run/current-system/sw/bin/bash: No such file or directory`**: the probe script was started with the
  system's bash. Start it with the interpreter from its first line, as the driver does.
- **`waiting for another Nix process to finish fetching input`**: two drivers started together. It goes on by itself;
  or build once and set `PROBE_BIN=<store path>/bin/desktop-probe`, then no Nix runs at all.
- **Many `WARN quickshell.dbus.properties: … missing from property set`** from `desktop-probe foto`: the mocked UPower
  and NetworkManager leave these out. Harmless.
