# Bandit-Umbau Implementation Plan

> For agentic workers: run with superpowers:subagent-driven-development, one task per subagent, in order.
> Each task is one commit and must build alone. Spec first: `docs/specs/2026-12-10-bandit-umbau-design.md`
> (the table "What you will see" is the contract; this plan does not repeat the reasons).

**Goal:** the laptop desktop looks like the mockup, in the owner's palette only, with usage pace on the bar.

**Order:** roles first, then the changes the owner sees most (frame, title strip, top bar, menus), then the rest.

## Global constraints

- Work in a new worktree on top of the cockpit branch, never in `~/src/bandit-nix-zusammen` itself:
  `git -C ~/src/bandit-nix-zusammen worktree add ~/src/bandit-nix-umbau -b feat/bandit-umbau feat/cockpit-zusammen`.
  Copy this plan and the spec over and commit them first. If `feat/cockpit-zusammen` moves, rebase onto it.
- Do not edit `hyprland/bindings.nix`, `hyprland/scripts.nix`, `editor/nixvim/default.nix`,
  `tools/hypr-cockpit.test.sh` (the cockpit branch owns them).
- No hex colour in any module or script. Colours come from `config.look` and `config.lib.stylix.colors`;
  new values only in `lookRoles` (`lib/repository.nix`). Scripts get colours through env vars set in Nix.
- Never switch the system. Build only. The owner deploys with `liefern` (Task 16).
- Standard checks, named below as **B**, **P**, **T**:
  - **B** `nix build .#nixosConfigurations.bandit.config.home-manager.users.vino.home.activationPackage -o /tmp/umbau-hm`
    (built files: `/tmp/umbau-hm/home-files/…`, programs: `/tmp/umbau-hm/home-path/bin/…`)
  - **P** `nix build '.#homeConfigurations."vino@pong".activationPackage' --no-link` (tasks touching `look.nix`, `terminal/`, `editor/`)
  - **T** `bash tools/waybar.test.sh && bash tools/palette.test.sh && bash tools/hypr-cockpit.test.sh` (all end silently or with `ok`)
- Previews must not disturb the session: own window class `umbau-test`, own tmux socket, close what you opened.
  No second Waybar, no second mako.
- Commit unsigned: `git commit --no-gpg-sign`. Smallest patch; do not reformat or refactor nearby code.
- Stuck after one honest attempt on Task 3: stop and report, do not guess a second time.

## Tasks

### Task 1 — Roles (sonnet)
- [ ] Files: `lib/repository.nix`, `modules/user/look.nix`
- Change: in `lookRoles."Signature Dark"` set `textOnDark.base03 = "a89984"` (was `928374`, 4.0:1) and add
  `card = "3c3836"` (wallpaper grid). In `look.nix` add `block = { fill = focusText; text = colors.withHashtag.base00; }`
  and one line for it in the option description.
- Check: `nix eval --json '.#nixosConfigurations.bandit.config.home-manager.users.vino.look' --apply 'l: { inherit (l) block; b03 = l.text.base03; }'`
  prints `{"b03":"#a89984","block":{"fill":"#d79921","text":"#282828"}}`; **B**, **P**.

### Task 2 — Frame and tab groups (haiku)
- [ ] File: `modules/user/desktop/hyprland/settings.nix`
- Change: `gaps_in = 5`, `gaps_out = 10`, `border_size = 2`, snap `window_gap`/`monitor_gap = 10`;
  `inactive_border` and `nogroup_border` → `colors.base01`; `nogroup_border_active` → `config.look.text.base0E`;
  `dim_inactive = false` and drop `dim_strength`. Groupbar: `height` factor 1.6 → 1.5,
  `text_color = rgb config.look.block.text`, `col.active = rgb config.look.block.fill`,
  `text_color_locked_active = rgb colors.base05`. Fix the two comments (gaps, rainbow) to match.
- Check: **B**; `rg -n 'border_size = 2|gaps_out = 10|dim_inactive = false' /tmp/umbau-hm/home-files/.config/hypr/hyprland.lua` shows three lines.

### Task 3 — Title strip with hyprbars (opus)
- [ ] Files: `modules/user/desktop/hyprland/settings.nix`, `modules/user/desktop/hyprland/rules.nix`
- Change: `wayland.windowManager.hyprland.plugins = [pkgs.hyprlandPlugins.hyprbars]`. Under `settings.config`:
  `plugin.hyprbars = { bar_height = <same value as the groupbar height>; bar_color = base01; col.text = base04;
  bar_text_font = Stylix monospace; bar_text_size = Stylix desktop size; bar_text_align = "left"; bar_padding = 10;
  bar_part_of_window = true; bar_precedence_over_border = true; }`, no buttons. In `rules.nix` (add `config` to its
  arguments) two rules: `title-focus` (`match.focus = true`, `"hyprbars:title_color"` = `config.look.focusText`)
  and `title-group` (`match.group = true`, `"hyprbars:no_bar" = true`).
- Facts already checked: hyprbars 0.57.0 is in the pinned nixpkgs for Hyprland 0.57.2; Home Manager renders
  `hl.plugin.load(…)`; the plugin README documents the Lua form (`hl.config({ plugin = { hyprbars = {…} } })`) and the
  rule names `hyprbars:no_bar|bar_color|title_color`. README path: `nix eval --raw .#nixosConfigurations.bandit.pkgs.hyprlandPlugins.hyprbars.src`.
- Check: **B**; `rg -n 'hl.plugin.load|hyprbars' /tmp/umbau-hm/home-files/.config/hypr/hyprland.lua`;
  `nix shell nixpkgs#lua5_4 -c luac -p /tmp/umbau-hm/home-files/.config/hypr/hyprland.lua`.
  After deploy (Task 16): `hyprctl plugin list` names hyprbars, `hyprctl configerrors` is empty, the strip shows on a
  terminal and on a browser, the title turns ocher on focus. If `match.group` is rejected, drop that one rule.

### Task 4 — Terminal title text (sonnet)
- [ ] Files: `modules/user/terminal/zsh.nix`, `modules/user/terminal/kitty.nix`
- Change: kitty shell integration without its own title (`shellIntegration.mode = "no-title"`). In zsh, only when
  `$KITTY_WINDOW_ID` is set: a `precmd` hook sets the title `kitty — zsh — <path with ~>`, a `preexec` hook sets
  `kitty — <first word of the command> — <path>`. The command text must not be prompt-expanded.
- Check: **B**, **P**; `zsh -n /tmp/umbau-hm/home-files/.config/zsh/.zshrc`. After deploy: in a new terminal
  `hyprctl activewindow -j | jq -r .title` starts with `kitty — `; the cockpit pane still shows `lage` and `shell`.

### Task 5 — Top bar (sonnet)
- [ ] Files: `modules/user/desktop/waybar.nix`, `tools/waybar-windows.sh` (new), `tools/waybar.test.sh`, `modules/desktop/desktop.nix`
- Change:
  - `tools/waybar-windows.sh`: from `hyprctl activeworkspace -j` print Waybar JSON: `tiling · 3 windows`,
    `tiling · 1 window`, `cockpit · N windows` when `.tiledLayout == "master"`, `full · N windows` when
    `.hasfullscreen`, `{"text":""}` for 0 windows or a failing `hyprctl`. Tests with a `hyprctl` stub for each case.
  - Top bar modules: left `custom/host`, `hyprland/workspaces`, `custom/windows` (interval 2); centre none;
    right `custom/agents`, `custom/ai`, `cpu`, `memory`, `custom/ip`, `clock`.
  - Workspace labels `1:term` … `9:phone`. `cpu`: `cpu {usage}%`; `memory`: `mem {used:0.1f}/{total:0.0f} GB`;
    `custom/ip` text `net <LAN IP>` (stream: `net •••`; Tailscale stays in the tooltip); clock
    `Do 10.12. 19:07` (date dim, time bright) with `locale = "de_AT.UTF-8"`. Each label word is a dim Pango span (`colors.base04`).
  - `group/system` now starts with `temperature`; `group/admin` loses `custom/ip`.
  - CSS: host `config.look.focusText`; active workspace `background: look.block.fill; color: look.block.text`,
    the rainbow gradient goes; urgent workspace `background: base08; color: base07`; no `border-left` separators,
    padding 10 px instead; add the moved ids to the right rule lists.
  - `modules/desktop/desktop.nix`: add the `de_AT.UTF-8` locale (`i18n.extraLocales`, or `supportedLocales` if the pinned nixpkgs lacks it).
- Check: **T**; **B**; `jq -e '.[] | select(.position == "top") | ."modules-right" == ["custom/agents","custom/ai","cpu","memory","custom/ip","clock"]' /tmp/umbau-hm/home-files/.config/waybar/config`;
  `rg -c 'linear-gradient' /tmp/umbau-hm/home-files/.config/waybar/style.css` prints nothing.

### Task 6 — Bottom bar and state colours (sonnet)
- [ ] Files: `modules/user/desktop/waybar.nix`, `tools/waybar-dns.sh`, `tools/waybar.test.sh`
- Change: lower case, text only, dim label spans: `vol 40%` / `vol mute`; `bt`, `bt off`, `bt on`, `bt 80%`;
  `bat 80%`, charging and plugged `bat 80% +` (no `format-icons`); network `wifi ↓… ↑…`, `eth <if> ↓… ↑…`, `link`,
  `offline`; `temp 54°C`; `disk 61%`; `pwr bal`; containers `ctr N`; DNS `dns` / `dns off`.
  CSS for both bars: warning classes (`.warn`, `.warning`, `.waiting`, `#custom-ip.no-tailscale`) →
  `config.look.text.base09`; critical classes (`.failed`, `.critical`, `.disconnected`, `#custom-dns.off`,
  `#custom-schritt.warn`) → `background-color: base08; color: base07`; `#custom-schritt.fund` → `look.block`.
- Check: **T**; **B**; no icon glyphs left:
  `jq -r '.. | strings' /tmp/umbau-hm/home-files/.config/waybar/config | rg -n '[\x{e000}-\x{f8ff}\x{f0000}-\x{ffffd}]'` prints nothing.

### Task 7 — Usage pace (sonnet)
- [ ] Files: `tools/waybar-ai.sh`, `tools/waybar.test.sh`, `modules/user/desktop/waybar.nix`, `tools/lage.py`, `tools/lage.test.sh`
- Change (spec section 6; same data source as today, `~/.cache/claude-hud/usage.json`):
  - `waybar-ai.sh`: text `claude 56% → 59% · Fr 04:00` (label in a dim span only when `BAR_DIM` is set; weekday
    from a fixed German list; `>100%` above 100; no arrow under 5 % elapsed). Classes `ok` (projected 80–90),
    `over` (> 90), `under` (< 80 or no projection), `crit` (used ≥ 95), `stale` (snapshot older than 900 s, no
    `resets_at`, or reset in the past; text `claude 56% ?`). Tooltip lines as in the spec. Extra JSON keys
    `used`, `projected`, `allowed_per_hour`, `hours_left`. Unreadable file still prints `{"text":""}`.
  - Tests first, fixed clock `BAR_NOW=1794880000`, `TZ=UTC`, reset `2026-11-20T08:00:00Z`: used 68 → `over`,
    text ends `→ >100% · Fr 08:00`; used 45 → `ok`, `→ 84%`, `allowed_per_hour` about 0.51; used 30 → `under`;
    used 96 → `crit`; 901 s old → `stale`; reset in the past → `stale`; `five_hour` null → no 5 h line.
  - `waybar.nix`: pass `BAR_DIM='${colors.base04}'`; CSS `.ok` green (as today), `.over` → `look.text.base09`,
    `.under`/`.stale` → `base04`, `.crit` → red block; drop `.warn`; link `~/.local/bin/waybar-ai`.
  - `lage.py` `usage()`: `Woche 56 % → 59 %` with the same formula and `clock()`; no arrow when it cannot be
    computed. One test next to the existing usage test.
- Check: `bash tools/waybar.test.sh`; `bash tools/lage.test.sh` ends with `ok`;
  `nix shell nixpkgs#python3Packages.flake8 -c flake8 --ignore E501 tools/lage.py`; **B**;
  `bash tools/waybar-ai.sh | jq '{text, class, allowed_per_hour}'` shows today's numbers.

### Task 8 — Launcher and menu theme (sonnet)
- [ ] Files: `modules/user/desktop/rofi-wayland.nix`, `modules/user/desktop/keybinds-menu.nix`
- Change in `menuTheme`: frame `2px` in `focus` (the `accent` argument stays only for the power menu's red),
  `border-radius: 2px`; input line `1px` in `bg2`; prompt label dim, then a `textbox-prompt-colon` with `❯` in
  `text.base0A`; entry caret in `focus`; remove `element.alternate.normal`; selected rows `background-color: bg1`
  with the focus edge. Launcher theme: width about `60ch`, anchored north with a y-offset near 22 %. Settings:
  `show-icons = false`, `display-drun = "apps"`, `drun-display-format = "{name} [<span color='${colors.base04}'>— {generic}</span>]"`.
  `keybinds.rasi` has its own copy: apply the same frame, radius, input line and selected-row values there.
- Check: **B**; both themes parse: `rofi -theme /tmp/umbau-hm/home-files/.config/rofi/themes/retro-eighties.rasi -dump-theme >/dev/null`
  (same for `keybinds.rasi`); preview `rofi -show drun -theme <built path> & pid=$!; sleep 1; grim /tmp/umbau/launcher.png; kill $pid`, then look at the image.

### Task 9 — Palette: hints in a right column (sonnet)
- [ ] Files: `tools/palette.sh`, `tools/palette.test.sh`
- Change: one variable for the row width in characters. `row()` pads between label and hint so every hint ends at
  that column (count characters, as the group padding does); the window width and `near_cursor`'s width follow it.
  Prompt stays `befehl`. Position, rows and actions stay.
- Check: tests updated first (padding of two rows, new `-theme-str`), then `bash tools/palette.test.sh`; **B**.

### Task 10 — kitty (haiku)
- [ ] File: `modules/user/terminal/kitty.nix`
- Change: move the tab colour keys out of `settings` into `extraConfig = lib.mkAfter ''…''` (the Stylix include
  comes last today and overrides them) and set there: `tab_bar_background` base01; active tab
  `look.block.fill` / `look.block.text`; inactive tab base01 with `colors.base04`; `cursor` = `look.block.fill`,
  `cursor_text_color` = `look.block.text`; `active_border_color` = `look.focus`, `inactive_border_color` = base02.
  In `settings`: `tab_separator = " "`, `tab_title_template = " {index}:{title} "`, `window_border_width = "1px"`,
  `dim_opacity = "0.65"`.
- Check: **B**, **P**; last value wins:
  `tac /tmp/umbau-hm/home-files/.config/kitty/kitty.conf | rg -m1 '^active_tab_background'` → `#d79921`, same for `^cursor ` .

### Task 11 — tmux (sonnet)
- [ ] File: `modules/user/terminal/tools.nix`
- Change: `tmux = { enable = desktop; extraConfig = lib.mkAfter ''…''; }` with: true colour for kitty
  (`terminal-features ",xterm-kitty:RGB"`); `status-position top`; `status-style` base01 / base04; `status-left`
  ` #S — #{pane_current_command} — <pane path with the home directory shown as ~> ` (length 80); `status-right`
  `[#I] `; window list only when the session has 2+ windows, current one in `look.block`; pane borders base02 /
  `look.focus`; `message-style` = `look.block`; `mode-style` base02 / base05.
- Check: **B**, **P**; on its own socket only:
  `tmux -L umbau-test -f /tmp/umbau-hm/home-files/.config/tmux/tmux.conf new-session -d && tmux -L umbau-test show -gv status-position; tmux -L umbau-test kill-server` prints `top`.

### Task 12 — nixvim (sonnet)
- [ ] Files: `modules/user/editor/theme.nix`, `modules/user/editor/nixvim/lualine.nix`, `modules/user/editor/nixvim/completion.nix`
- Change: `theme.nix`: `programs.nixvim.opts.winbar = " %f %m%=[%n] "`; add to the highlight table `WinBar`
  (fg `config.look.focusText`, bg base01, bold), `WinBarNC` (fg base04, bg base01), `WinSeparator` (fg base02),
  `FloatBorder` (fg `config.look.focus`). `lualine.nix` section `a`: normal and command = `look.block`; insert
  bg base0D, visual bg base0E, both fg base05; replace bg base08 fg base07; section `b` fg base05.
  `completion.nix`: both borders `"single"`.
- Check: **B**, **P**; `/tmp/umbau-hm/home-path/bin/nvim --headless '+lua io.write(vim.o.winbar, vim.inspect(vim.api.nvim_get_hl(0, {name = "WinBar"})))' +q` prints the winbar and a foreground.

### Task 13 — Prompt and shell colours (sonnet)
- [ ] Files: `modules/user/terminal/starship.nix`, `modules/user/terminal/zsh.nix`, `modules/user/theme.nix`
- Change: starship `format = "$hostname$directory$git_branch$git_status$nix_shell$rust$python$nodejs$golang$cmd_duration$line_break$character"`,
  no frame characters, no `fill`: host `color_yellow bold`, path `color_purple`, branch and status `color_orange`,
  nix shell `color_aqua`, languages and duration dim (`color_bg3 = c.base04`), character `❯` green / red, `❮` in vi
  command mode. zsh: `autosuggestion.highlight = "fg=${colors.base04}"`. `theme.nix`: `stylix.targets.fzf|bat|btop.colors.override`
  with the text siblings, same pattern as `kitty.nix` (last line) or `editor/theme.nix` (line 11), whichever the target reads.
- Check: **B**, **P**; `STARSHIP_CONFIG=/tmp/umbau-hm/home-files/.config/starship.toml starship prompt | rg -c '❯'` ≥ 1 and `rg -c '╭'` prints nothing;
  `nix eval --raw .#nixosConfigurations.bandit.config.home-manager.users.vino.programs.fzf.colors.hl` → `#83a598`.

### Task 14 — Notifications and lock screen (haiku)
- [ ] Files: `modules/user/desktop/mako.nix`, `modules/user/desktop/hyprland/idle-lock.nix`
- Change: mako `border-size = 2`; critical `border-color = config.look.text.base08`. hyprlock `input-field`:
  `rounding = 2`, `outline_thickness = 2`, `outer_color = lib.mkForce "rgb(<look.focus without #>)"`. Stripes, clock and date stay.
- Check: **B**; `rg -n 'border-size=2' /tmp/umbau-hm/home-files/.config/mako/config`; `rg -n 'rounding|outer_color' /tmp/umbau-hm/home-files/.config/hypr/hyprlock.conf`.

### Task 15 — Grid wallpaper (sonnet)
- [ ] File: `modules/desktop/theme.nix`
- Change: inside the existing `stylix = stylixTheme // { … }` add `image`: an SVG written in Nix (full-size rect in
  `base00`, a 48 px pattern of 1 px lines in `lookRoles.<scheme name>.card`, falling back to `base01`), rendered to
  PNG with `resvg` like the current wallpaper in `lib/repository.nix`. Colours from `config.lib.stylix.colors` and
  `lookRoles`; `themes/free-net.svg` and `mkStylixTheme` stay as they are (`ci/theme-contract.nix` and the phone use them).
- Check: `nix build .#nixosConfigurations.bandit.config.stylix.image -o /tmp/umbau-wall`, open the PNG and see the grid;
  the light and grey-console entries still evaluate:
  `nix eval --raw .#nixosConfigurations.bandit.config.specialisation.light.configuration.stylix.image`; `nix build .#checks.x86_64-linux.theme-contract --no-link`.

### Task 16 — Verify, queue the deploy, review (sonnet; review: fable)
- [ ] Full build: `nix build .#nixosConfigurations.bandit.config.system.build.toplevel --no-link`; **P**; **T**; `bash tools/lage.test.sh`.
- [ ] No stray hex: `git diff feat/cockpit-zusammen -- modules tools | rg '^\+' | rg -n '#[0-9a-fA-F]{6}'` shows only test fixtures.
- [ ] Contrast: a short `python3 -I` script reads `nix eval --json … .look` plus `config.lib.stylix.colors.withHashtag`
  and prints the ratio for every text pair of the spec's table; all ≥ 4.5 except the named red exception.
- [ ] Review (fable, one pass, read-only): the diff against the spec's table, the anti-goals, and the Task 3 rules.
- [ ] Queue the switch with `liefern add <switch script> "Neues Aussehen für den ganzen Desktop: Fenster bekommen eine Titelzeile, Leiste und Starter sehen neu aus. Hyprland lädt neu, die Leiste startet neu."`; tell the owner only `liefern`.
- [ ] After the owner ran it: `hyprctl configerrors` empty; `hyprctl plugin list`; `locale -a | rg de_AT`; one `grim`
  screenshot per row of the spec's table into `/tmp/umbau/`, each compared with the mockup; press once Mod+C, Mod+S,
  Super+Space, Super+D. Put on the lage board under "Für dich": look at the lock screen once (it cannot be captured).
- [ ] If the title strip misbehaves: `hyprctl eval 'hl.config({ plugin = { hyprbars = { enabled = false } } })'` now, then revert the Task 3 commit.

## Left out on purpose

GTK/Qt/browser chrome, the greeter, the phone's look, `[n]` on every window strip, merging the two bars, a new
usage CLI (`waybar-ai` already is one), a contrast check in CI.
