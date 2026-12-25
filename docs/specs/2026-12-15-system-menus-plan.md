# System menus plan (laptop bandit): Bluetooth, audio, settings, links

Date: 2026-12-15 · Status: phase 1 built (branch `feat/bt-phase1`), phases 2–4 planned · Planner: Claude (subagent), read-only recon on the live laptop.

Marks used below: **[V]** = verified today on the laptop or in the pinned nixpkgs
(`0bb8272318b4`), **[A]** = assumption, must be checked in the step that names it.

## 0. Short version

- Rofi stays for one-shot pickers (launcher, palette, power, links, settings toggles). It is the
  wrong tool for anything stateful or live. Today's Bluetooth trouble is mostly caused by forcing
  a stateful job through it.
- New stack for stateful menus: **our own Python/Textual TUI apps in a floating kitty window**
  (`textual` 8.2.8 + `dbus-fast` 5.2.0, both in nixpkgs [V]). It fits the "Grey Console" look
  (terminal, one mono font, text labels), follows the pattern the repo already has (`lage`,
  `hypr-cockpit`, `bluetui` in kitty), and can be tested headless in `nix flake check`.
- Phase 1 (hours, no new language, ~100 lines): a visible Bluetooth window = `bluetui` on top,
  a live merged log (`btmon` + bluetoothd journal + kernel) below; the faulty `rofi-bluetooth`
  menu is removed; `btmon` gets `cap_net_raw` through a wrapper for the existing `wireshark` group.
- Audio: use `wiremix` (in nixpkgs [V]) plus the same log view; do not write an own mixer first.
- "Link Store": owner decision 2026-12-15 = an app-store-like TUI to browse and search all of
  nixpkgs plus picked GitHub projects (section 6, later phase).

## 1. Diagnosis: what is wrong today

### 1.1 How the Bluetooth menu is wired [V]

| Trigger | What runs | Source |
| --- | --- | --- |
| Waybar `bluetooth`, left click | `kitty --class bluetui -e bluetui` (0.8.3 deployed) | `modules/user/desktop/waybar.nix:441` |
| Waybar `bluetooth`, right click | `bt-menu` → `rofi-bluetooth -theme retro-eighties` (`0-unstable-2025-04-14`) | `modules/user/desktop/waybar.nix:14-17,442` |
| Autostart | `blueman-applet` (tray, default pairing agent) | `modules/user/desktop/hyprland/rules.nix:15`, `services.blueman.enable` in `modules/desktop/desktop.nix:20` |
| Keybind | none | `modules/user/desktop/hyprland/bindings.nix` |

There is no rofi Bluetooth script of our own; the menu is the upstream `rofi-bluetooth` bash
script (read in the store: `…-rofi-bluetooth-0-unstable-2025-04-14/bin/.rofi-bluetooth-wrapped`).
Neither `rofi-bluetooth` nor `bluetui` is on `PATH`; Waybar calls them by store path.

### 1.2 Why "Enter makes it disappear" [V: script text + today's journal 18:01–18:11]

Rofi is a one-shot picker: Enter closes the window, the script runs `bluetoothctl …` with no
window at all, then starts a new rofi. Everything `bluetoothctl` prints goes to Waybar's stdout,
i.e. into the journal (`journalctl -b | grep 'waybar\['`), never to the screen. Today's run:

| Time | Journal line | Meaning |
| --- | --- | --- |
| 18:01:37 | `Attempting to connect to D3:44:B5:3F:30:B1` | Enter on "Connected: no". Menu gone. |
| 18:02:10, 18:02:13 | `Failed to connect: org.bluez.Error.InProgress` | Owner saw nothing, opened the menu again twice and pressed connect again. Error only in the journal. |
| 18:02:20 | `Failed to connect: org.bluez.Error.Failed le-connection-abort-by-local` | The first attempt gave up after **43 s** of nothing on screen. The LE device never answered. |
| 18:01:31, 18:02:20 | `rofi: Failed to set lock on pidfile: Rofi already running?` then `No option chosen.` | The script wanted to show the menu again, another rofi was open, so the script quit silently. |
| 18:02:22 | `Paired: yes` then `[DEL] …dev_D3_44_B5_3F_30_B1…` | Enter on the status line "Paired: yes" is a toggle: it **removed (unpaired) the device** without asking. |
| 18:10:15–18:10:27 | `Discovering: yes` … `Discovering: no` | "Scan" runs `bluetoothctl --timeout 5 scan on`, menu gone meanwhile; discovery ends when that process exits. |
| 18:10:46–18:10:52 | `[DEL] Device …` for every device just found | BlueZ drops unpaired devices about 30 s after discovery stops (`TemporaryTimeout` default). A new device vanishes from the list before it can be paired. |

Root causes, in order:

1. No feedback while an action runs (up to 43 s), and no result afterwards.
2. Several script instances run at once and fight over rofi's pidfile; the loser exits silently.
3. Status rows are destructive toggles ("Paired: yes" + Enter = unpair).
4. Scan is not held open while pairing, so found devices expire.

`bluetui` (left click) was not reproduced: testing it would change Bluetooth state. No
`bluetui` coredump exists (`coredumpctl`), so there is no evidence it crashes. **[A]** the owner's
"Enter" complaint is about the rofi menu.

### 1.3 Underlying Bluetooth faults (journal of this boot, since Dec 13) [V unless marked]

Controller: MediaTek MT7922 (`0e8d:e616`), BlueZ 5.87, `hci0` powered, not rfkill-blocked.
`hardware.bluetooth.powerOnBoot = false` → `/etc/bluetooth/main.conf` has `AutoEnable=false`.

| Evidence | Reading |
| --- | --- |
| `Dec 15 18:10:50 bluetoothd: control_connect_cb() connect to DC:2C:26:EA:35:8F: Host is down (112)` | Keychron K6 was **not reachable** (asleep, off, or on another host slot). Not a laptop fault. |
| `Dec 15 18:02:20 … le-connection-abort-by-local` for `D3:44:B5:3F:30:B1` | LE device did not advertise within the timeout: not reachable. It is now unpaired (see 1.2) and must be paired again. |
| `Dec 14 15:30:00 Pair device failed: Timeout (0x08)` | A pairing attempt got no answer (device not in pairing mode or out of range). |
| `Dec 14 12:52:41 Failed to set mode: Blocked through rfkill (0x12)` | Power-on was tried while Bluetooth was soft-blocked (airplane key or blueman). Unblocked at 12:53:20 (firmware reload). |
| `Dec 13 17:25:19 Failed to add device DD:B7:E4:19:9D:6E (2): Failed (0x03)` | G309 (LE mouse) could not be put on the kernel auto-connect list at boot. **[A]** caused by the controller being off at boot (`powerOnBoot = false`); effect **[A]**: the G309 does not reconnect by itself until connected by hand. Check in phase 1 with `btmon -M`. |
| Kernel: `HCI Enhanced Setup Synchronous Connection command is advertised, but not supported` (each firmware load) | Known MT7922 quirk message. Only matters for headset mic (HFP/SCO). **[A]** harmless; verify with a headset in phase 3. |
| Kernel: `ACL packet for unknown connection handle 3837` (Dec 14 19:48, 20:20) | Packets after a disconnect; noise. |
| `hid-generic … [Apex Pro]` registered 10 times Dec 14 15:36–20:20; `[DEL] Device CC:F4:32:0A:A1:14 Apex Pro` Dec 15 18:05:06 | That device reconnected about every 30–60 min, and was removed today (by the menu toggle **[A]**). |
| `waybar: Unable to replace properties on 0` | Waybar's own Bluetooth module complaining about removed devices; noise. |
| `rofi` SIGSEGV coredump Dec 11 (rofi 2.1.0) | One crash, older rofi build; not followed up. |

Verdict: the radio and BlueZ work (scan finds about ten devices in 2 s, paired list intact).
The real failures are unreachable devices plus a menu that hides this. No driver bug is proven.

### 1.4 Audio finding that will bite Bluetooth headsets [V]

- Default sink is the filter `open-surround-stereo` from `open-surround.service`
  (`~/.local/bin/os-pipewire`, **not** declared in this flake).
- Its output stream `open-surround-output` has
  `target.object = alsa_output.usb-Corsair_CORSAIR_VIRTUOSO_XT_Wireless_Gaming_Receiver…`,
  a device that is not plugged in right now (`wpctl inspect 55`).
- **[A]** consequence: a Bluetooth headset connects fine but apps keep playing into the filter,
  which is pinned to the Corsair USB receiver → "connected, no sound". The audio debug view
  (section 4) must show this chain. Whether to change the pin is an owner question (section 9).

## 2. Verdict on the toolkit

Rofi cannot keep a window open while work runs, cannot stream a log, and cannot update rows
live. A menu that must show "connecting … failed because …" needs a real event loop.

Checked against the pinned nixpkgs [V] (`nix eval github:nixos/nixpkgs/0bb8272318b4#<attr>.version`):

| Option | nixpkgs | Why not / why |
| --- | --- | --- |
| **Textual TUI in floating kitty** | `python3Packages.textual` 8.2.8, `dbus-fast` 5.2.0, `python-dbusmock` 0.37.2, `pytest-textual-snapshot` 1.1.0, Python 3.14.10 | **Chosen.** Terminal look = the desktop's look; live log widget built in; async D-Bus; headless tests; Python is already the repo's tool language (`tools/lage.py`, `pkgs/pkt`). |
| Quickshell (own QML widgets) | `quickshell` 0.3.2 | Has `Quickshell.Bluetooth` and a PipeWire service, real layer-shell popups. But: new language (QML), authenticated pairing was missing in 0.2 (0.3 state **[A]** unknown), the palette must be rebuilt in QML, tests need a Wayland compositor in a VM. Best pick only if the owner wants pixel popups instead of terminal windows. |
| AGS / Astal | removed from nixpkgs ("use upstream flake") | Extra flake input, TypeScript, fast-moving. |
| eww | 0.6.0-unstable-2026-07-17 | Polling widgets in yuck; lists and log streams are awkward. |
| Ready shells (`dms-shell` 2.1.2; `noctalia-shell` removed, successor `noctalia`) | partly | Replace Waybar, mako and the look wholesale; against the Grey Console spec. |
| Launchers (`walker` 2.17.2, `vicinae` 0.30.0, `anyrun` 26.10.0) | yes | Same class as rofi: pickers, not stateful panels. No gain over rofi 2.1.2, which is already themed. |
| Ready TUIs (`bluetui` 0.8.2, `bluetuith` 0.2.7 "alpha", `wiremix` 0.11.0) | yes | No HCI/D-Bus log, no reachability view. `bluetui` is used in phase 1, `wiremix` for audio. |
| GTK apps (`blueman` 2.4.6, `pwvucontrol` 0.5.3, `overskride` 0.6.6, `pavucontrol`) | yes | No logs, GTK look outside the palette. `blueman-manager` stays installed as fallback. |

**Recommendation: Textual apps in kitty for Bluetooth (and logs), `wiremix` for audio, rofi for
the settings and link pickers.** One new package of our own; no new flake input.

## 3. Bluetooth menu (`bt-menu`, phase 2)

German labels, simple words, as in `tools/palette.sh`.

```
┌ Geräte ──────────────────────┬ Keychron K6 ───────────────────────────────┐
│ ● Buds3 Pro     Kopfhörer 80%│ Adresse   DC:2C:26:EA:35:8F  (BR/EDR)      │
│ ○ Keychron K6   Tastatur     │ Gekoppelt ja · Vertraut ja · Verbunden nein│
│ ○ G309          Maus         │ Erreichbar NEIN  zuletzt gesehen: nie      │
│ ── gefunden (Suche läuft) ── │ Profil    –      Akku –                    │
│ ? ELFA MASTER   -71 dBm ▂▄   │ Letzte Aktion: Verbinden → FEHLER nach 5 s │
│ ? AlbertTV      -88 dBm ▂    │ "Gerät antwortet nicht (Page Timeout)"     │
├ Protokoll [Klartext] HCI  D-Bus  Journal ────────────────── Filter: Gerät ┤
│ 18:10:45 SEND  Create Connection → DC:2C:26:EA:35:8F                      │
│ 18:10:50 RECV  Connect Complete: Page Timeout (0x04)                      │
│ 18:10:50 BLUEZ connect to DC:2C:26:EA:35:8F: Host is down (112)           │
└ v Verbinden  k Koppeln  t Vertrauen  s Suche  p Profil  x Entfernen  ? ───┘
```

Behaviour:

- **Device list**: paired first, then found ones. Columns: state, alias, type (from `Icon`),
  battery (`org.bluez.Battery1.Percentage`), RSSI in dBm plus a bar while discovery runs.
- **Scan**: `s` starts discovery and holds it as long as the window is open or until `s` again,
  so found devices do not expire. No change to `TemporaryTimeout` needed.
- **Actions** run as async D-Bus calls (`org.bluez.Device1.Connect/Pair/Disconnect`,
  `Adapter1.RemoveDevice`, property `Trusted`). While one runs the row shows a spinner and the
  seconds; a second Enter on the same device is ignored (fixes the `InProgress` pile-up).
- **Remove/unpair** needs a second key press (`x`, then `j`). Status rows are never toggles.
- **Pairing**: the app registers its own `org.bluez.Agent1` (capability `KeyboardDisplay`) on
  its D-Bus connection; BlueZ uses the caller's agent for `Pair()`. PIN, passkey and confirm
  prompts appear inside the app. `blueman-applet` stays as default agent for requests that
  start from the other device.
- **Errors**: every failed call shows the raw BlueZ error plus one plain line from a table:

  | Raw | Shown |
  | --- | --- |
  | `br-connection-page-timeout`, HCI status `0x04`, `Host is down (112)` | Gerät antwortet nicht: aus, zu weit weg oder mit einem anderen Gerät verbunden |
  | `le-connection-abort-by-local` | Gerät sendet nicht (schläft oder nicht im Kopplungsmodus) |
  | `org.bluez.Error.InProgress` | Läuft schon, bitte warten |
  | `AuthenticationFailed/Rejected/Canceled/Timeout` | Kopplung abgelehnt / abgelaufen: am Gerät Kopplungsmodus starten, hier Gerät entfernen und neu koppeln |
  | `br-connection-profile-unavailable` | Ton-Dienst bietet kein Profil an (WirePlumber prüfen) |
  | `Blocked through rfkill`, `NotReady` | Bluetooth ist aus oder gesperrt (Flugmodus) |
  | anything else | raw text, unchanged |

- **Reachable?** No root ping. Shown from two facts: seen in discovery within the last 30 s
  (RSSI) = yes; last connect ended with Page Timeout / abort = no; otherwise "unbekannt".
- **Profile / codec** (audio devices): read the card `bluez_card.<MAC>` with
  `pactl -f json list cards` (profiles such as `a2dp-sink-aac`, `headset-head-unit-msbc` **[A]**
  exact names depend on the device); `p` opens a picker and runs `pactl set-card-profile`.
  LDAC, aptX, AAC, SBC, Opus endpoints are registered by WirePlumber [V journal Dec 13 17:25:39].
- **Battery**: `Battery1` works for LE devices; for many headsets it needs
  `hardware.bluetooth.settings.General.Experimental = true` **[A]**. Add only if a real headset
  shows no value in phase 2.

Log view (bottom pane, also standalone as `bt-log`):

| Tab | Source | Shows |
| --- | --- | --- |
| Klartext | filtered `btmon` + bluetoothd journal | one line per command/event: `SEND` = laptop → controller/device (`<` in btmon), `RECV` = answer (`>`), status in red when not `Success` |
| HCI | `/run/wrappers/bin/btmon -T -M` unfiltered | every packet, incl. MGMT commands (`@`), advertising reports with RSSI |
| D-Bus | the app's own match on `org.bluez` (`PropertiesChanged`, `InterfacesAdded/Removed`) | what BlueZ reports upward |
| Journal | `journalctl -f -u bluetooth -o short-iso` and `journalctl -kf` filtered to `Bluetooth|hci0` | daemon and kernel/firmware lines |

"Filter: Gerät" keeps only lines containing the selected device's address or HCI handle.

### btmon permission (no blanket root)

The HCI monitor socket needs `CAP_NET_RAW`. The laptop already has a capture group:
`programs.wireshark.enable` gives group `wireshark` (vino is a member) a `dumpcap` wrapper with
`cap_net_raw,cap_net_admin` [V `getcap /run/wrappers/bin/dumpcap`]. Add one wrapper, same
group, less capability:

```nix
# modules/desktop/desktop.nix, next to hardware.bluetooth
security.wrappers.btmon = {
  source = "${config.hardware.bluetooth.package}/bin/btmon";
  owner = "root";
  group = "wireshark";
  permissions = "u+rx,g+x";
  capabilities = "cap_net_raw+ep";
};
```

- No setuid, no sudo rule, no new group: members of `wireshark` can already sniff every
  interface including `bluetooth-monitor` (works today: `tshark -i bluetooth-monitor` as vino
  [V]). The trust boundary does not move.
- **[A]** `btmon -M` works with `cap_net_raw` only; if not, drop `-M`.
- **Secrets**: an HCI trace contains link keys and LTKs in clear text during pairing. The live
  view keeps nothing on disk. Saving a capture is an explicit key (`btmon -w` to
  `~/.local/state/sysmenu/captures/<time>.btsnoop`, mode 0600, opens in Wireshark) with a
  one-line warning. Never paste traces into memory notes, the lage board or chats.

## 4. Audio menu (phase 3)

- **Controls: `wiremix`** (PipeWire-native TUI: outputs, inputs, per-app volume, default device,
  card profiles incl. Bluetooth A2DP/HFP **[A]** — confirm the profile tab with a real headset)
  in a floating kitty, class `wiremix`. Waybar `pulseaudio` right click opens it instead of
  `pavucontrol` (`waybar.nix:425`); `pavucontrol` stays installed until the owner says drop it.
- **Debug view: `audio-log`** = the same log widget as `bt-log` with other sources:
  - header (refreshed on events): default sink/source, each stream's real target, clock rate and
    quantum (`pw-metadata -n settings`), Bluetooth card profile/codec. Any stream whose
    `target.object` does not exist is marked red (the `open-surround-output` case, 1.4);
  - `pactl subscribe` (device, stream and profile changes);
  - `journalctl --user -f -u wireplumber -u pipewire -u pipewire-pulse -u open-surround`;
  - key `t` runs `pw-top` in the pane.
- No own mixer UI unless `wiremix` fails the owner in daily use. If it does: an "Audio" screen in
  the same Textual app on `python3Packages.pulsectl-asyncio` 1.3.2 [V in nixpkgs].
- No PipeWire config change in this plan. `modules/desktop/audio.nix` stays as it is.

## 5. Settings menu (phase 4, small on purpose)

On NixOS the real settings are the flake. A settings app that writes config would fight it.
So the menu has only two kinds of rows, as one rofi list built like `tools/palette.sh`
(script `tools/einstellungen.sh`, command `settings-menu`, palette row "Einstellungen"):

1. **Runtime switches** (state that is not in the flake): Bluetooth power, Wi-Fi/network
   (opens `net-menu`), power profile (`powerprofilesctl`), do-not-disturb and stream mode (reuse
   the palette's code), default audio output (opens `wiremix`), display brightness.
2. **"Open the source" rows**: jump to the Nix file that owns a setting in nvim
   (`kitty nvim +<line> ~/src/bandit-nix/modules/…`): keys, bar, look/palette, audio, Bluetooth,
   then one row "Ausliefern" that only prints the hint `liefern`. No row runs a rebuild.

Out of scope: users, disks, printers, monitors layout editor, theme editor.

## 6. "Link Store" (later phase, after phase 4)

**Owner decision 2026-12-15:** an app-store-like TUI (same Textual app, floating kitty) to browse
and search everything in nixpkgs plus a curated list of good GitHub projects. Not a web-link
launcher (the earlier reading (A) is dropped).

Sketch, to be planned in its own spec before building:

- Data: nixpkgs package index of the pinned input (name, version, description, homepage;
  e.g. `nix search --json` or the `packages.json` of the channel) cached locally; GitHub
  picks as a Nix list in the flake (name, repo, one-line note, nixpkgs attr if any).
- UI: search field, list with version + description, detail pane (homepage, license, "in
  nixpkgs: yes/no"), category tabs. Dense, nerdy, the palette of section 7.
- Actions: try it (`nix shell nixpkgs#<attr>` in a new kitty), open the homepage/repo, copy the
  Nix line for the flake. Installing stays declarative (owner adds it, then `liefern`); the TUI
  never edits the flake or runs a rebuild.

## 7. Architecture and integration

**Bar:** Waybar, two bars (`mainBar` top, `bottomBar` bottom); the `bluetooth` and `pulseaudio`
modules sit in the bottom bar (`modules/user/desktop/waybar.nix:282`).

```
tools/bt-log.sh, tools/bt-sicht (phase 1, bash)      pkgs/sysmenu/ (phase 2+, Python)
  └ modules/user/desktop/bluetooth.nix (new)           ├ sysmenu/bt.py      Textual app  → bt-menu
                                                       ├ sysmenu/logview.py log widget   → bt-log, audio-log
modules/desktop/desktop.nix   btmon wrapper            ├ sysmenu/bluez.py   dbus-fast client + Agent1
ci/local-privilege.nix        wrapper assertion        ├ sysmenu/errors.py  error table
flake.nix                     checks.sysmenu           └ tests/             pytest + dbusmock
```

- **Module layout** (repo convention: one Home Manager file per menu, imported in
  `modules/user/desktop/default.nix`): new `bluetooth.nix` (window script, Waybar click targets
  move here from `waybar.nix` as store paths), later `audio-menu.nix`, `links.nix`,
  `settings-menu.nix`. System side: only the wrapper in `modules/desktop/desktop.nix`.
- **Packaging own code**: `pkgs/sysmenu/default.nix` copied from the `pkgs/pkt/default.nix`
  pattern (`stdenvNoCC.mkDerivation`, `python3.withPackages (ps: [ps.textual ps.dbus-fast])`,
  `makeWrapper`, tests in `checkPhase`). Exposed as `packages.x86_64-linux.sysmenu` in
  `flake.nix` and used from Home Manager with `pkgs.callPackage ../../../pkgs/sysmenu {}`.
- **Palette**: Textual CSS is generated in Nix from `config.lib.stylix.colors` and
  `config.look` (`modules/user/look.nix`): background base00, panel base01, borders base02, text
  base05, dim base04, focus `look.focus` (teal), ok base0B, warning base0A, critical base08,
  network base0C. Passed as env `SYSMENU_CSS=<store path>`, as `palette.nix` passes `PAL_DIM`.
  Borders: Textual `solid`/`heavy` box lines, no rounded style (2 px corner rule).
  kitty already carries the font (0xProto Nerd Font Mono, size 18).
- **Windows** (`modules/user/desktop/hyprland/rules.nix`): float + center rules for classes
  `bt-menu`, `wiremix`, `audio-log`; size `monitor_w*0.8 monitor_h*0.8` (the 1100x700 `bluetui`
  rule is too small for list + log at font size 18). Each launcher focuses an existing window of
  its class instead of starting a second one (`hyprctl clients -j | jq`, as `hypr-cockpit` does).
- **Entry points**: Waybar clicks; palette rows `Bluetooth`, `Ton`, `Einstellungen`, `Links` in
  group `Menüs` (`tools/palette.sh`); keys **[A]** `Super+F3` Bluetooth, `Super+F4` audio (F1/F2
  are help; check they are free when building). `bindings.nix` has uncommitted changes from
  another session (desktop groups): add keys only after that is committed, or skip keys in
  phases 1–2.
- **Removed when replaced** (deletion over addition): `pkgs.rofi-bluetooth` + `btMenu`
  (phase 1), `pkgs.bluetui` + its window rule (phase 2, after the owner used `bt-menu` for some
  days). `blueman` stays (agent + fallback GUI).

**What can be tested where**

| Level | Covers | How |
| --- | --- | --- |
| Shell tests with stub commands | `bt-log.sh` tagging/filter, `links.sh`, `einstellungen.sh` | `tools/<name>.test.sh`, run by hand like `tools/palette.test.sh` (these are not wired into flake checks today [V]) |
| Package `checkPhase` → `checks.x86_64-linux.sysmenu` | error table, btmon line parser (fixture text), device model, UI flows with Textual `App.run_test()`, BlueZ calls against `python-dbusmock`'s `bluez5` template (mock adapter/devices, pairing) | runs in the Nix sandbox, no hardware |
| Evaluation assertion | btmon wrapper: group `wireshark`, no setuid, capabilities exactly `cap_net_raw+ep` | add to `ci/local-privilege.nix` |
| `checks.repository` | alejandra, deadnix, statix on the new Nix files | existing |
| NixOS VM test (optional, phase 2) | wrapper exists with the right mode; `btmon` starts for a `wireshark` member and is refused for others; `bt-menu --selftest` starts against a real `bluetoothd` with a virtual controller (`modprobe hci_vhci` + bluez `btvirt` **[A]** available in the nixpkgs bluez build) | new `ci/bt-menu-vm.nix`; only if `btvirt` is there, otherwise drop |
| Owner's hardware only | real pairing (PIN/confirm), reconnect after suspend, codec/profile switch, battery values, RSSI plausibility, the G309 auto-connect question | checklist per phase below |

Build check used in every phase (full `nix flake check` has run out of memory on the laptop
before, see `docs/archiv/2026-11-17-palette-plan.md`):
`nix build .#nixosConfigurations.bandit.config.system.build.toplevel --no-link --no-update-lock-file`
plus the single checks touched, e.g. `nix build .#checks.x86_64-linux.local-privilege`.

## 8. Roadmap

Work in a worktree (`wt new system-menus`, or
`git worktree add -b system-menus .worktrees/system-menus origin/main`). Commits unsigned; deploy
only through `liefern add <script> "<sentence>"`.

### Phase 1 — see what happens (hours)

Goal: every Bluetooth action is visible, with a live log, and the trap menu is gone.

Built 2026-12-15 (branch `feat/bt-phase1`), deviations from the steps below: `bt-log` runs
`btmon -P -c never` without `-M` (the monitor channel already carries bluetoothd's MGMT
commands, so the `-M` risk is gone) and without `-T` (each line gets its own `HH:MM:SS`, same
for all three sources); the kernel filter is in gawk, not `--grep`; journals start at `-n 0`
(live only). Compact mode also hides advertising/inquiry results and `Device Found` (scan
noise). The launcher is `bt-sicht` (focus or start), the window class stays `bluetui`.

1. Add `security.wrappers.btmon` (section 3) → `nix eval .#nixosConfigurations.bandit.config.security.wrappers.btmon.capabilities` prints `cap_net_raw+ep`.
2. Add the wrapper assertion to `ci/local-privilege.nix` → `nix build .#checks.x86_64-linux.local-privilege`.
3. Write `tools/bt-log.sh` (about 40 lines): starts `btmon -T -M`, `journalctl -f -u bluetooth -o cat`,
   `journalctl -kf -o cat --grep 'Bluetooth|hci0'`; prefixes lines `HCI`/`BLUEZ`/`KERN`; default
   shows btmon header lines (`<`, `>`, `@`, `=`) plus `Status|Reason|RSSI|Address|Name` lines, `-v`
   shows all; `SEND`/`RECV` words, red for a status that is not `Success`; kills its children on
   exit → `tools/bt-log.test.sh` with stub `btmon`/`journalctl` (fixture lines in, tagged lines out), last line `ok`.
4. New `modules/user/desktop/bluetooth.nix`: `bt-log` as `writeShellApplication`; kitty session
   file (pattern: `cockpitSession` in `hyprland/scripts.nix`) with `bluetui` on top and `bt-log`
   below; launcher `bt-sicht` that focuses the existing window or starts
   `kitty --class bluetui --session …`; import it in `modules/user/desktop/default.nix` → host build passes.
5. `waybar.nix`: left click → `bt-sicht`; delete `btMenu`, `on-click-right` and
   `pkgs.rofi-bluetooth`; right click → `blueman-manager` (fallback GUI) → build passes; `grep -rn rofi-bluetooth modules` is empty.
6. `rules.nix`: `bluetui` rule size → `monitor_w*0.8 monitor_h*0.8` → `Hyprland --verify-config -c <generated hyprland.lua>`.
7. Queue the deploy with `liefern add` ("Bluetooth-Fenster mit Protokoll, altes rofi-Menü weg; Waybar startet neu").
8. After deploy → `getcap /run/wrappers/bin/btmon` shows `cap_net_raw=ep`; as vino `btmon -T` prints the "New Index" lines without sudo.

Owner hardware check (10 min): click BT; connect the Keychron K6 while it is off → log shows
`Create Connection` then `Page Timeout`; switch it on → `Connect Complete: Success`. Power-cycle
the G309 → does it reconnect alone? (answers the `Failed to add device` assumption in 1.3).

Risks: `bluetui` needs Enter/Space semantics the owner already dislikes **[A]** (it is the
interim UI only); `btmon -M` may need more than `cap_net_raw` (then drop `-M`); log too noisy
during scan (default filter hides advertising data, `-v` shows it).

### Phase 2 — own Bluetooth menu (1–2 days)

Built 2026-12-15 (branch `feat/bt-menu`), after owner feedback on phase 1 (bluetui showed one of
five paired devices, the log was protocol noise). One screen: adapter line, device table sized to
its rows (connected, paired, nearby; state icon, type icon, status with live seconds, battery,
RSSI bar, last seen, MAC), event timeline in plain German (`r` swaps to the raw `bt-log` stream),
`i` detail pane (flags, UUID profiles, codec via `pactl`), one key line. Deviations: `bt-log.sh`
stays and feeds both views (`sysmenu/events.py` translates its lines; no four log tabs, no device
filter); `Enter` connects/disconnects, `p` pairs with the app's own `Agent1` and then trusts,
`x` removes after `y`; no profile picker and no capture key yet (steps 7); colours come as env
`BT_MENU_COLORS` from `bluetooth.nix`, not a CSS file. Window class `bt-menu`; `bluetui` is out
of the closure. Checks: `checks.test-sysmenu` (translator fixtures, dbusmock `bluez5`, pilot test
with six devices: all rows visible) and `checks.test-bt-log`.

1. `pkgs/sysmenu` skeleton + `checks.sysmenu` → `nix build .#checks.x86_64-linux.sysmenu` runs one trivial test.
2. `errors.py` table and btmon line parser, test-first with fixture text taken from a real `btmon` run (addresses replaced) → unit tests pass.
3. `bluez.py`: ObjectManager model, signals, actions, `Agent1` → tests against `python-dbusmock` `bluez5` (add adapter, add device, pair, connect fails with a given error).
4. `bt.py` Textual app: list, detail, action line with spinner/result, confirm for remove, held scan → `App.run_test()` flows: connect ok, connect error shows the plain line, double Enter ignored, `x` needs confirm.
5. `logview.py` with the four tabs and the device filter; replaces `bt-log.sh` (delete the bash version and its test) → parser tests + one UI test feeding lines.
6. Palette CSS from Nix; `bt-menu` window rule; Waybar left click → `bt-menu`; palette row → build; screenshot check at 2256x1504 that nothing clips at font size 18.
7. Profile picker (`pactl`) and capture save key → unit test with stub `pactl`; file mode 0600 asserted.
8. After some days of use: remove `bluetui` and its rule.

Owner hardware checks: pair a new device with PIN/confirm inside the app; headset connect +
profile switch A2DP ↔ HFP; battery value for Buds3 Pro, Corsair, G309; suspend/resume then
reconnect; scan RSSI bar moves when walking away.

Risks: dbusmock's `bluez5` template lags real BlueZ 5.87 behaviour (keep the hardware
checklist); Agent1 edge cases (legacy PIN devices); Textual major updates in nixpkgs-unstable
can break CSS (tests catch it at build time).

### Phase 3 — audio (half a day)

1. `modules/user/desktop/audio-menu.nix`: `pkgs.wiremix`, launcher with focus-or-start, window rule; Waybar `pulseaudio` right click → build; `wiremix` opens floating.
2. `audio-log` preset in `logview.py` with the header (default devices, stream targets, missing target in red) → unit test with fixture `pw-dump`/`pactl` JSON containing a missing `target.object`.
3. Palette row `Ton` → `tools/palette.test.sh` extended and passing.
4. Theme `wiremix` to the palette **[A]** (it reads a config file with colours; check `wiremix --help`/docs first, skip if not supported).

Owner hardware checks: Bluetooth headset → sound actually moves to it (open-surround pin, 1.4);
mic works in HFP (MT7922 SCO quirk, 1.3).

**Built (2026-12-15, step 1 + 4 only):** `modules/user/desktop/audio-menu.nix` — `audio-menu`
launcher (focus-or-start, kitty class `audio-menu`, title `Ton`) runs `wiremix` 0.11.0 with a
generated `wiremix.toml` theme from the palette (focus, dim base04, ok base0B, err base08).
Waybar `pulseaudio`: left click `audio-menu`, middle click mute, right click `pavucontrol`.
Window rule in `rules.nix` (float, center, 60 %). Not built: `audio-log`, palette row `Ton`,
keys. open-surround pin unchanged (question 9.3 still open).

### Phase 4 — settings and links (half a day)

1. Link Store: own spec first (section 6), not part of this phase.
2. `settings-menu.nix` + `tools/einstellungen.sh` + test (each row maps to the expected command, via stubs) → test ok.
3. Palette rows `Links`, `Einstellungen`; optional keys once `bindings.nix` is clean → build; `keybinds-menu` lists the new keys.

## 9. Open questions for the owner (max 3)

Answered 2026-12-15:

1. **Link Store**: neither (A) nor (C): an app-store-like TUI to browse/search all of nixpkgs
   plus nice GitHub projects (section 6, later phase).
2. **Look**: TUI, nerdy, compact but dense with useful info; floating kitty windows, no
   graphical popups. Quickshell is out.

Still open:

3. **open-surround**: its output is pinned to the Corsair USB receiver. Should Bluetooth
   headsets get the sound automatically (unpin / follow default), or is the pin on purpose?

## 10. Not checked

- `bluetui`'s behaviour on Enter and on errors (no state-changing test was run).
- Quickshell 0.3 authenticated pairing, `wiremix` profile tab and theming, `btvirt` in the nixpkgs
  bluez build, `btmon -M` under `cap_net_raw` only: all marked [A] above.
- Which listed device shows up as HID "Apex Pro", and who removed it at 18:05.
- No fix for device reachability itself: the menus make it visible, they do not make a sleeping
  keyboard answer.
