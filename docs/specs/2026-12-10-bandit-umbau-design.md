# Bandit-Umbau: the whole desktop in the mockup's look

Status: design, not built. Owner confirmed the look with a screenshot of the mockup ("ja so", 2026-12-10).
Mockup: `~/src/multitool-ssd/docs/ui-preview.html` (take the look, ignore its Windows tools and its green accent).
Base: branch `feat/cockpit-zusammen` (commit b6f7f57 or later). Plan: `docs/plans/2026-12-10-bandit-umbau-plan.md`.

## Why

The laptop is already flat, dark and ocher. But it does not look like the mockup: windows have no title line,
the active workspace is only underlined, the bar is split differently, the launcher has a green frame, and a
few places still use old accents that are hard to read. vino wants one look everywhere, in his own palette only.

## What you will see (today → after)

This table is the contract. If a row is not visible after the deploy, the task is not done.

| Where | Today | After |
| --- | --- | --- |
| Every window | no title; 3 px border; unfocused windows dimmed | 1-line title strip inside the border: `kitty — zsh — ~/src/bandit-nix`; focused = ocher text + 2 px ocher border; others dim text, border not visible; no dimming |
| Gaps | 6 px | 10 px everywhere, grid wallpaper shows through |
| Wallpaper | free-net picture (colours outside the palette) | flat `#282828` with a faint 48 px grid |
| Top bar, left | `bandit  1 term  2 web  6 chat`, active = bold + rainbow underline | `bandit  1:term  2:web  6:chat  tiling · 3 windows`, host in ocher, active workspace = filled block |
| Top bar, middle | clock `THU 10 · 19:07` | empty |
| Top bar, right | `● 2  AI ▰▰▰▰▰▰▱▱▱▱ 56%` | `● 2   claude 56% → 59% · Fr 04:00   cpu 7%   mem 9.8/31 GB   net 192.168.1.23   Do 10.12. 19:07` (labels dim, values bright) |
| Bottom bar | `all quiet … DNS  CPU 7%  VOL 40%  BT  80%` (upper case, icons) | `all quiet … dns  wifi ↓1.2M ↑30K  temp 54°C  vol 40%  bt on  bat 80%` (lower case, text only) |
| Bar states | warn = yellow text, critical = red text (4.3:1) | warn = orange text, critical = red block with light text (4.8:1) |
| Launcher (Super+D) | 62 % wide, centre, 3 px green frame, icons, striped rows | narrow, upper third, 2 px ocher frame, `apps ❯ query`, rows `Firefox — Web Browser`, no icons, no stripes |
| Palette (Super+Space) | group, label, hint in one run | same rows, key hints in a right column, `befehl ❯`, ocher frame (stays at the mouse) |
| All menus | selected row = grey fill | selected row = surface fill + 4 px ocher edge; all dim text readable on it |
| Tab groups | active tab ocher with dark text (3.9:1) | active tab = the same block as the active workspace (5.9:1) |
| Prompt | `╭─[ bandit ]─[ ~/src/x ]─[  main ]────` / `╰─$` | `bandit ~/src/x  main ~2⇡1` / `❯` |
| tmux (`sicht`) | bottom line, ocher text | top line `sicht — zsh — ~/src/x` … `[1]` |
| nvim | mode block green/blue/purple with dark text (2.2–3.9:1) | title line per split `flake.nix … [3]`, readable mode blocks, square float borders |
| Dim terminal text (Claude Code, lage footer) | about 2.9:1 | about 5:1 |
| fzf (Ctrl+R, Tab) | match colour `#076678` (2.2:1) | readable sibling |
| Notifications | 3 px border | 2 px border; critical border readable red |
| Lock screen | pill-shaped input | square input with ocher outline (stripes stay) |

## Goals

- The traits the owner confirmed: text-only top bar; workspace labels `n:name`, active one a filled block;
  `tiling · N windows`; right side with dim labels and bright values; a title strip on every window;
  focused window outlined in ocher, others without a visible border; one generous gap; centred launcher
  `❯ query` with rows `name — hint`, key hints right, selected row filled.
- Only the palette "Signatur dunkel". Every colour comes from `config.look` / `config.lib.stylix.colors`.
- All text at 4.5:1 or better (one named exception: red as text, see Colour rules).
- Usage is visible: weekly Claude limit with pace against the owner's 80–90 % target.
- Close the open points of the palette work (list at the end).

## Non-goals

- GTK, Qt, Firefox, Brave, Thunderbird, Obsidian chrome: already flat and ocher; untouched.
- Font: stays 0xProto Nerd Font Mono 16 (the mockup now uses the same face). Menus keep JetBrainsMono.
- Merging the two bars into one: all modules do not fit one line at 16 pt on 2256 px.
- `[n]` on the right of every window strip: the title plugin cannot draw it. It appears in tmux and nvim.
- The phone (pong) and bandit-lab: no visual work; shared modules must still build for them.
- The greeter (tuigreet) and the Plymouth/GRUB screens.

## Anti-goals

- No new hex value outside `themes/signature-dark.yaml` and `lookRoles` in `lib/repository.nix`.
- Nothing breaks `lage`, `hypr-cockpit`, `zeig`, the waybar health line, stream mode, or their tests.
- No key binding changes. Tab groups, cockpit (Mod+C) and the palette at the mouse work as today.
- No own compositor plugin, no title daemon, no new long-running service.
- Nothing from the cockpit branch is reverted (tmux `sicht` pane, nvim autoread, cockpit-browser).

## Approaches considered

1. **Colours only, per file.** Fix the open contrast points, keep the layout. Cheap, safe; the owner would
   see almost no difference. Rejected.
2. **Restyle what is there, add one official plugin for the title strip (picked).** Roles in `look.nix`,
   each surface restyled in its own module, `hyprbars` (official Hyprland plugin, in the pinned nixpkgs as
   0.57.0 for Hyprland 0.57.2, supports the Lua config) draws the strip on every window.
3. **Replace the stack** (one shell such as quickshell/ags for bar, launcher and titles). Closest to the
   HTML, but it throws away the tested waybar scripts, the rofi palette and the lage wiring. Rejected.

For the title strip alone, two other ways were checked and dropped: making every window a one-window tab
group (native groupbar) changes Mod+S and makes Mod+Shift+arrows merge windows instead of moving them;
kitty's own tab bar gives titles only to terminals.

## Colour rules

Single source: `themes/signature-dark.yaml` + `lookRoles."Signature Dark"` → `config.look` (`modules/user/look.nix`).

| Role | Value | Use |
| --- | --- | --- |
| `base00` | `#282828` | window and bar background, desk |
| `base01` | `#32302f` | title strips, tab bars, tmux line, selected menu row, unfocused border |
| `base02` | `#504945` | 1 px lines |
| `base04` | `#a89984` | dim text (only on `base00`/`base01`) |
| `base05` | `#ebdbb2` | text |
| `look.focus` | `#b57614` | lines only: focused border, menu frame, selected edge, split border |
| `look.block` (new) | fill `#d79921`, text `#282828` | every filled accent label: active workspace, active tab, mode block, caret |
| `look.text.*` | bright siblings | accents as text on dark |
| `lookRoles.card` (new) | `#3c3836` | grid lines of the wallpaper |
| state ok | `look.text.base0C` `#689d6a` | fine / working |
| state warning | `look.text.base09` `#fe8019` | needs you / heading over |
| state critical | fill `base08` `#cc241d`, text `base07` `#fbf1c7` | failed / off |

Measured contrast (WCAG):

| Pair | Ratio | Verdict |
| --- | --- | --- |
| text on bg / on strip | 10.8 / 9.6 | ok |
| dim on bg / on strip | 5.3 / 4.7 | ok |
| dim on `#504945` (old selected fill) | 3.2 | fails → menu rows use the strip colour |
| dark text on `#b57614` (old active tab) | 3.9 | fails → `look.block` |
| light text on `#b57614` | 2.75 | fails → never |
| `look.block` (dark on `#d79921`) | 5.9 | ok |
| `#d79921` text on strip | 5.3 | ok (focused title) |
| ok / warning text on bg | 4.65 / 5.8 | ok (bars stay `#282828`; on `#32302f` green would be 4.1) |
| critical block | 4.8 | ok |
| red text `#fb4934` on bg | 4.3 | exception: palette ceiling, used only as terminal ANSI red and as lines |
| old dim sibling `#928374` on bg | 4.0 | fails → sibling becomes `#a89984` |
| `#458588`, `#b16286` as text on bg | 3.5 | fail → text keeps `#83a598`, `#d3869b` (already live) |
| light text on `#076678` / `#8f3f71` fills | 4.8 / 4.9 | ok (nvim insert / visual block) |
| ocher border on bg / on strip | 3.9 / 3.5 | ok (line, needs 3:1) |

Call: filled labels use the bright ocher `#d79921`, the border stays `#b57614`. No palette colour gives 4.5:1
as text on `#b57614`.

## Design per surface

### 1 Hyprland frame — `modules/user/desktop/hyprland/settings.nix`

`border_size` 3 → 2. `gaps_in` 3 → 5, `gaps_out` 6 → 10, snap gaps 10. `inactive_border` → `base01`.
`dim_inactive` off (dimming pushes dim text in unfocused panes, such as the lage pane, under 4.5:1).
Rounding stays 2, no shadow, no blur, no animation.

### 2 Title strip — hyprbars

```
▛▀▀▀▀▀▀▀▀▀▀▀▀▀▀▀▀▀▀▀▀▀▀▀▀▀▀▀▀▀▀▀▀▀▀▀▀▀▀▀▀▜  2 px ocher (focused) / strip colour (others)
▌ kitty — zsh — ~/src/bandit-nix          ▐  strip: #32302f, 32 px, text left, ocher (focused) / dim
▌ ❯ git status                            ▐
```

- `plugins = [pkgs.hyprlandPlugins.hyprbars]`; options in `config.plugin.hyprbars`: `bar_height` 32,
  `bar_color` base01, `col.text` base04, font = Stylix monospace at the desktop size, `bar_text_align` left,
  `bar_padding` 10, `bar_part_of_window` and `bar_precedence_over_border` true (the border wraps the strip),
  no buttons.
- One dynamic window rule: focused window → `hyprbars:title_color` = `look.focusText`.
- Tab groups: the groupbar is their title line; a second rule hides the strip on grouped windows
  (`hyprbars:no_bar`), if the `group` matcher works. If not, both lines show; that is accepted.
- Title text: the window's own title. Terminals shape theirs with a zsh hook (kitty only):
  `kitty — zsh — ~/src/x` at the prompt, `kitty — nvim — ~/src/x` while a command runs. Programs that set
  their own title (Claude Code, browsers) keep it.
- Off switch at runtime: `hyprctl eval 'hl.config({ plugin = { hyprbars = { enabled = false } } })'`.

### 3 Tab groups — same file

Active tab = `look.block`; other tabs strip colour with dim text; locked active = purple fill with light
text (4.9:1, today dark text 2.2:1); `nogroup_border_active` → `look.text.base0E`. Height 32 like the strip.

### 4 Top bar — `modules/user/desktop/waybar.nix`, `tools/waybar-windows.sh` (new)

```
 bandit  1:term  2:web  6:chat  tiling · 3 windows        ● 2   claude 56% → 59% · Fr 04:00   cpu 7%   mem 9.8/31 GB   net 192.168.1.23   Do 10.12. 19:07
```

- Left: host (ocher text), workspaces (`n:name`, names as in `rules.nix`; active = `look.block`, no rainbow;
  urgent = critical block), `custom/windows`.
- `custom/windows`: `tiling · 3 windows`, `tiling · 1 window`, `cockpit · 4 windows` (master layout = cockpit
  on), `full · 3 windows` (a window is fullscreen), empty workspace = no text. From `hyprctl activeworkspace -j`,
  every 2 s. A script because Waybar's `hyprland/windowcount` has no singular and no layout name.
- Right: agents, usage (section 6), `cpu`, `mem {used}/{total} GB`, `net <LAN IP>` (the existing `custom/ip`,
  so stream mode still shows `net •••`; Tailscale IP in the tooltip), date and time (date dim, time bright,
  German weekday through a `de_AT` locale for the clock only).
- Labels are dim spans, values use the module colour. Separator lines between modules go; spacing does the work.
- Bar background stays `#282828` with a 1 px line below.

### 5 Bottom bar — same file, `tools/waybar-dns.sh`

```
 all quiet   tun0 10.10.14.7 → 10.10.11.5   ▶ step               MIC   dns   wifi ↓1.2M ↑30K   temp 54°C   vol 40%   bt on   bat 80%   <
```

Same modules as today minus cpu, memory and IP (moved up); the system drawer opens from `temp`. Lower case,
no icon glyphs (`bat 80%`, charging `bat 80% +`). States: ok green text, warning orange text, critical red block.

### 6 Usage — `tools/waybar-ai.sh`, `tools/lage.py`

Reuse what is live: Waybar `custom/ai` and lage's footer both read claude-hud's snapshot
`~/.cache/claude-hud/usage.json` (`updated_at`, `seven_day.used_percentage`, `seven_day.resets_at`). No new
module, no new file format, no new CLI.

- Window = 7 days ending at `resets_at`. `elapsed` = share of the window gone. `projected = used / elapsed`
  (shown from 5 % elapsed on). `allowed = (85 − used) / hours left`, never below 0.
- Text: `claude 56% → 59% · Fr 04:00` = used now, where it lands at reset, reset time. Over 100 shows `>100%`.
- Class and colour: `ok` (green) projected 80–90; `over` (orange) projected above 90; `under` (dim) below 80
  or too early to tell; `crit` (red block) used ≥ 95; `stale` (dim, `claude 56% ?`) snapshot older than
  15 min, missing keys, or reset already past. Unreadable file hides the module, as today.
- Tooltip: `Woche 56 % · reset Fr 04:00 (in 9 h)`, `Kurs: 59 % am Ende (Ziel 80–90 %)`, `Frei: 3.2 %/h bis 85 %`,
  and the 5-hour line when present.
- For sessions: the same JSON also carries `used`, `projected`, `allowed_per_hour`, `hours_left`; the script is
  linked as `~/.local/bin/waybar-ai`. A session runs `waybar-ai | jq '{class, allowed_per_hour}'`.
- lage footer: `Woche 56 %` → `Woche 56 % → 59 %` (same formula, still dim).

### 7 Launcher and menus — `rofi-wayland.nix`, `keybinds-menu.nix`

```
        ┌──────────────────────────────────────────┐  2 px ocher, 2 px radius
        │ apps ❯ fire▏                             │  label dim, ❯ and caret ocher
        ├──────────────────────────────────────────┤  1 px line
        ▌ Firefox — Web Browser                    │  selected: strip colour + 4 px ocher edge
        │ Files — File Manager                     │  hint dim
```

Shared `menuTheme`: frame 2 px `look.focus` for every menu (power menu keeps a red frame), radius 2, flat rows
(no alternate fill), selected row = `base01` + focus edge, input line `base02`, `❯` after the prompt label.
Launcher: about 60 characters wide, anchored in the upper third, `show-icons` off, rows
`{name} — {generic}` with the hint dim. The keybinds menu has its own copy of the theme: same values there.

### 8 Palette — `tools/palette.sh`

```
 befehl ❯ ▏
 Claude wartet: 2 · Stream AUS
▌KI       Cockpit                    Super+C
 Bandit   Liefern
 Menüs    Programme                  Super+D
```

Key hints and values end at one right column (rows are padded by characters; the font is monospace).
Position at the mouse and all rows stay. Dim colour comes from the fixed sibling (rule above).

### 9 kitty — `modules/user/terminal/kitty.nix`

- Colour lines move to `extraConfig` after the Stylix include. Today the include comes last and silently
  overrides the tab colours set in `settings`.
- Tab bar (only with 2+ tabs, as today): strip colour, tabs `1:title`, active = `look.block`, others dim.
- Caret = `look.block`. Split borders 1 px: active `look.focus`, others `base02`.
- `dim_opacity` 0.65: text with the terminal "dim" attribute lands near `#a89984` (about 5:1) instead of
  about 2.9:1. This is what Claude Code and the lage footer use.

### 10 tmux — `modules/user/terminal/tools.nix`

```
 sicht — zsh — ~/src/bandit-nix                                        [1]
```

Status line on top, strip colour, dim text; left = session, command, path; right = `[window number]`;
the window list shows only with 2+ windows, current one as `look.block`. Pane borders `base02` / `look.focus`.
True colour for kitty (`terminal-features … RGB`) so the hex values are exact. Lines go after Stylix's theme.

### 11 nixvim — `editor/theme.nix`, `nixvim/lualine.nix`, `nixvim/completion.nix`

```
 flake.nix [+]                                  [3]     ← winbar per split: ocher (current) / dim, strip colour
 …
 NORMAL  main  flake.nix                 nix  12:4      ← lualine: block + plain text
```

Winbar `%f %m%=[%n]`. Mode blocks: normal/command = `look.block`; insert = `base0D` fill, visual = `base0E`
fill, both with `base05`; replace = critical block. Split line `base02`. Float and completion borders square
(`single`), border colour `look.focus`. Set from `theme.nix`, not from `nixvim/default.nix` (the cockpit
branch edits that file).

### 12 Prompt and shell — `starship.nix`, `zsh.nix`, `modules/user/theme.nix`

```
bandit ~/src/bandit-nix  main ~2⇡1 3s
❯
```

Host ocher text, path purple sibling, branch and status orange sibling, nix shell green, duration dim, `❯`
green (red after an error). No frame lines. zsh: autosuggestions in `base04`; title hook (section 2).
Stylix targets fzf, bat, btop get the same text siblings as kitty and nixvim (`colors.override`).

### 13 lage

lage draws with ANSI colours, so it follows kitty. No colour code changes; it gains from `dim_opacity`
(footer, delivered list) and from the usage arrow (section 6).

### 14 Notifications — `modules/user/desktop/mako.nix`

Border 3 → 2 px. Normal = `look.focus`, low = `base02` with dim text, critical = `look.text.base08` (today
`#cc241d`, 2.7:1 as a line).

### 15 Lock screen — `hyprland/idle-lock.nix`

Input field: `rounding` 2, 2 px outline in `look.focus`. Clock, date and the six stripes stay (they are flat
and palette-only). Background follows the wallpaper (grid).

### 16 Wallpaper — `modules/desktop/theme.nix`, `lib/repository.nix`

Generated at build time like today's: `#282828` with 1 px lines every 48 px in `lookRoles.card`
(`#3c3836`, 1.27:1 — the mockup's grid is 1.29:1). Colours come from the active scheme, so the light and
grey-console boot entries get their own grid. `themes/free-net.svg` stays in the repo (the phone's theme helper
still points at it).

## Verification

- Build without switching: `nix build .#nixosConfigurations.bandit.config.home-manager.users.vino.home.activationPackage -o /tmp/umbau-hm`;
  built files are under `/tmp/umbau-hm/home-files/`. Phone still builds: `nix build '.#homeConfigurations."vino@pong".activationPackage' --no-link`.
- Tests stay green: `tools/waybar.test.sh`, `tools/palette.test.sh`, `tools/lage.test.sh`, `tools/hypr-cockpit.test.sh`.
- Preview without deploy where possible: rofi with the built theme, kitty with the built config, tmux on its
  own socket, the built nvim, starship with the built config. Each preview is captured with `grim`.
- After the owner's `liefern`: one `grim` screenshot per row of the table at the top, compared to the mockup;
  `hyprctl configerrors` empty; `hyprctl plugin list` shows hyprbars; Mod+C, Mod+S, Super+Space, Super+D once each.
- Contrast: the table above is recomputed from `nix eval … .look` and the scheme by a short script in the plan's
  last task; every text pair must print ≥ 4.5.
- The lock screen cannot be captured; the owner looks at it once.

## Risks

- hyprbars runs inside the compositor. A plugin bug can end the session. It is one commit; revert it and the
  rest of the look stays. After a Hyprland version bump the strips can be gone until the next login.
- The strip costs 32 px per window.
- Two ochers are on screen: border `#b57614`, labels `#d79921`.
- `dim_opacity` changes every dim text in kitty, not only lage.
- The top bar is about 165 of 173 characters wide with five workspaces. If it gets tight, `mem` falls back
  to a percentage.
- The usage pace is linear. Early in the week one busy day shows as "over"; under 5 % elapsed it shows nothing.
- If Hyprland's rule keys differ from what the plugin README says, the focused title stays dim until fixed.

## Calls the owner can veto

1. Filled labels are `#d79921`, not `#b57614` (contrast).
2. The free-net wallpaper is replaced by the grid on the laptop.
3. A compositor plugin (hyprbars) is used for the title strip.
4. The palette stays at the mouse; only the launcher is centred.
5. The lock-screen stripes stay.

## Open points closed here

- Dark text on ocher 3.9:1 (group tabs, kitty tabs, lualine, tmux, fzf prompt) → `look.block` or a readable sibling.
- Selected row: dim hints on `#504945` were 3.2:1 → strip colour + ocher edge in all rofi menus.
- nvim: mode blocks 2.2–3.9:1, round borders → section 11.
- starship: old multi-colour frame → section 12.
- zsh: fzf matches 2.2:1, autosuggestions 1.7:1 → section 12.
- Dim sibling `#928374` 4.0:1 → `#a89984`. Terminal dim text 2.9:1 → `dim_opacity`.
- Red state text 4.3:1 → red block in bars; critical notification border was 2.7:1.
- kitty tab colours in `settings` never applied (Stylix include wins) → section 9.
