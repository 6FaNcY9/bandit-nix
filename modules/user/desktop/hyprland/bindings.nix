{
  bandit,
  config,
  pkgs,
  lib,
  ...
}: let
  mod = "SUPER";
  shellMeldungen = config.desktop.meldungen == "leiste";

  # Home Manager's Lua renderer requires structured call arguments. Inline
  # values are limited to dispatcher callbacks that must remain Lua code.
  # Every bind carries a description flag: hyprctl binds reports Lua
  # dispatchers only as opaque "__lua N", so the description is what makes
  # binds introspectable (used by ~/.local/bin/keybinds-menu).
  lua = lib.generators.mkLuaInline;
  bind = keyCombo: dispatcher: description: {
    _args = [keyCombo (lua dispatcher) {inherit description;}];
  };
  bindWithOptions = keyCombo: dispatcher: options: description: {
    _args = [keyCombo (lua dispatcher) (options // {inherit description;})];
  };
  execBinding = keyCombo: command: description:
    bind keyCombo "hl.dsp.exec_cmd(${builtins.toJSON command})" description;

  # ─── Helpers ──────────────────────────────────────────
  pactlBin = "${pkgs.pulseaudio}/bin/pactl";
  brightnessctlBin = "${pkgs.brightnessctl}/bin/brightnessctl";
  playerctlBin = "${pkgs.playerctl}/bin/playerctl";

  # Paste the clipboard into the focused window and press Enter.
  # Ctrl+Shift+V instead of typing the text: kitty then uses bracketed paste, so a multi-line
  # clipboard arrives as one block instead of one Enter (= one sent message) per line.
  typeClipboard = pkgs.writeShellApplication {
    name = "type-clipboard";
    runtimeInputs = [pkgs.wl-clipboard pkgs.wtype];
    text = ''
      wl-paste --no-newline --type text >/dev/null || exit 0 # empty or non-text clipboard: do nothing
      wtype -M ctrl -M shift -k v -m shift -m ctrl -s 150 -k Return
    '';
  };

  # ─── Directional focus (vim + arrows) ─────────────────
  directionalFocus = [
    (bind "${mod} + j" ''hl.dsp.focus({ direction = "left" })'' "focus window left")
    (bind "${mod} + k" ''hl.dsp.focus({ direction = "down" })'' "focus window down")
    (bind "${mod} + l" ''hl.dsp.focus({ direction = "up" })'' "focus window up")
    (bind "${mod} + semicolon" ''hl.dsp.focus({ direction = "right" })'' "focus window right")
    # the layout "at" has no semicolon without Shift, ö is the key in its place
    (bind "${mod} + odiaeresis" ''hl.dsp.focus({ direction = "right" })'' "focus window right")
    (bind "${mod} + Left" ''hl.dsp.focus({ direction = "left" })'' "focus window left")
    (bind "${mod} + Down" ''hl.dsp.focus({ direction = "down" })'' "focus window down")
    (bind "${mod} + Up" ''hl.dsp.focus({ direction = "up" })'' "focus window up")
    (bind "${mod} + Right" ''hl.dsp.focus({ direction = "right" })'' "focus window right")
  ];

  # ─── Directional move (Shift + vim/arrows) ────────────
  directionalMove = [
    (bind "${mod} + SHIFT + j" ''hl.dsp.window.move({ direction = "left", group_aware = true })'' "move window left")
    (bind "${mod} + SHIFT + k" ''hl.dsp.window.move({ direction = "down", group_aware = true })'' "move window down")
    (bind "${mod} + SHIFT + l" ''hl.dsp.window.move({ direction = "up", group_aware = true })'' "move window up")
    (bind "${mod} + SHIFT + semicolon" ''hl.dsp.window.move({ direction = "right", group_aware = true })'' "move window right")
    (bind "${mod} + SHIFT + odiaeresis" ''hl.dsp.window.move({ direction = "right", group_aware = true })'' "move window right")
    (bind "${mod} + SHIFT + Left" ''hl.dsp.window.move({ direction = "left", group_aware = true })'' "move window left")
    (bind "${mod} + SHIFT + Down" ''hl.dsp.window.move({ direction = "down", group_aware = true })'' "move window down")
    (bind "${mod} + SHIFT + Up" ''hl.dsp.window.move({ direction = "up", group_aware = true })'' "move window up")
    (bind "${mod} + SHIFT + Right" ''hl.dsp.window.move({ direction = "right", group_aware = true })'' "move window right")
  ];

  # ─── Layout management (dwindle) ──────────────────────
  # i3's parent/child focus and container-level split have no equivalent in
  # Hyprland's flat dwindle model, so those bindings are dropped rather than
  # faked; see the cheatsheet for exactly what's bound.
  layoutBindings = [
    (bind "${mod} + SHIFT + q" "hl.dsp.window.close()" "close window")
    (bind "${mod} + f" "hl.dsp.window.fullscreen()" "toggle fullscreen")
    (bind "${mod} + CTRL + f" ''hl.dsp.window.fullscreen_state({ internal = 2, client = 0, action = "toggle" })'' "fullscreen without app mode")
    (bind "${mod} + e" ''hl.dsp.layout("togglesplit")'' "toggle split orientation")
    # i3's split v / split h: choose where the next window opens.
    (bind "${mod} + v" ''hl.dsp.layout("preselect d")'' "next window opens below")
    (bind "${mod} + b" ''hl.dsp.layout("preselect r")'' "next window opens right")
    (bind "${mod} + CTRL + e" ''hl.dsp.layout("swapsplit")'' "swap split branches")
    (bind "${mod} + p" "hl.dsp.window.pseudo()" "toggle pseudotile")
    (bind "${mod} + SHIFT + SPACE" ''hl.dsp.window.float({ action = "toggle" })'' "toggle floating")
    (bind "${mod} + CTRL + SPACE" ''hl.dsp.window.pin({ action = "toggle" })'' "pin floating window")
    (bind "${mod} + a" "hl.dsp.focus({ last = true })" "focus last window")
    (bind "${mod} + g" ''hl.dsp.workspace.toggle_special("scratchpad")'' "toggle scratchpad workspace")
    (bind "${mod} + SHIFT + g" ''hl.dsp.window.move({ workspace = "special:scratchpad" })'' "move window to scratchpad")
  ];

  # ─── Arrangements per workspace (kacheln.lua): dwm's layouts and main window, i3's tabs and stack ───
  kachelBindings = [
    (bind "${mod} + y" "function() kacheln.weiter(1) end" "nächste Anordnung")
    (bind "${mod} + SHIFT + y" "function() kacheln.weiter(-1) end" "vorige Anordnung")
    (bind "${mod} + SHIFT + Return" "function() kacheln.nach_vorn() end" "zum Hauptfenster machen")
    (bindWithOptions "${mod} + plus" "function() kacheln.breiter(0.05) end" {repeating = true;} "Hauptfenster breiter")
    (bindWithOptions "${mod} + minus" "function() kacheln.breiter(-0.05) end" {repeating = true;} "Hauptfenster schmaler")
    (bind "${mod} + CTRL + plus" "function() kacheln.hauptzahl(1) end" "ein Hauptfenster mehr")
    (bind "${mod} + CTRL + minus" "function() kacheln.hauptzahl(-1) end" "ein Hauptfenster weniger")
    (bind "${mod} + CTRL + g" "function() kacheln.aus_ablage() end" "Fenster aus der Ablage holen")
  ];

  # ─── The settings (../schreibtisch.nix) in a small terminal window ───
  menueBindings = [
    (execBinding "${mod} + comma" "~/.local/bin/einstellungen fenster" "Einstellungen")
  ];

  # i3's tabbed containers: Hyprland groups with a tab bar (own menu group "Tabs").
  tabBindings = [
    (bind "${mod} + s" "hl.dsp.group.toggle()" "toggle tab group")
    (bind "${mod} + Tab" "hl.dsp.group.next()" "next window in group")
    (bind "${mod} + SHIFT + Tab" "hl.dsp.group.prev()" "previous window in group")
    (bind "${mod} + CTRL + Tab" "hl.dsp.group.move_window({ forward = true })" "move window forward in group")
    (bind "${mod} + CTRL + SHIFT + Tab" "hl.dsp.group.move_window({ forward = false })" "move window backward in group")
    (bind "${mod} + CTRL + o" "hl.dsp.window.move({ out_of_group = true })" "remove window from group")
    (bind "${mod} + CTRL + s" ''hl.dsp.group.lock({ action = "toggle" })'' "lock active group")
  ];

  mouseBindings = [
    (bindWithOptions "${mod} + mouse:272" "hl.dsp.window.drag()" {mouse = true;} "drag window with mouse")
    (bindWithOptions "${mod} + mouse:273" "hl.dsp.window.resize()" {mouse = true;} "resize window with mouse")
  ];

  workspaceScroll = [
    (bind "${mod} + mouse_down" ''hl.dsp.focus({ workspace = "e+1" })'' "next workspace (scroll)")
    (bind "${mod} + mouse_up" ''hl.dsp.focus({ workspace = "e-1" })'' "previous workspace (scroll)")
  ];

  # ─── Desktops: groups of 10 workspaces (Super+Ctrl) ───
  # Hyprland has only one workspace level. A "desktop" is a block of 10
  # workspaces; +/-10 keeps the position within the group (ws 3 -> 13 -> 23).
  desktopSwitch = [
    (bind "${mod} + CTRL + mouse_down" ''hl.dsp.focus({ workspace = "+10" })'' "next desktop (scroll)")
    (bind "${mod} + CTRL + mouse_up" ''hl.dsp.focus({ workspace = "-10" })'' "previous desktop (scroll)")
    (bind "${mod} + CTRL + 1" "hl.dsp.focus({ workspace = 1 })" "desktop 1")
    (bind "${mod} + CTRL + 2" "hl.dsp.focus({ workspace = 11 })" "desktop 2")
    (bind "${mod} + CTRL + 3" "hl.dsp.focus({ workspace = 21 })" "desktop 3")
  ];

  # ─── App launchers ─────────────────────────────────────
  appBindings =
    [
      (execBinding "${mod} + Return" "${pkgs.kitty}/bin/kitty" "open terminal (kitty)")
      (execBinding "${mod} + SHIFT + w" "${lib.getExe config.programs.librewolf.finalPackage}" "open LibreWolf")
      (execBinding "${mod} + SHIFT + e" "${pkgs.thunderbird}/bin/thunderbird" "open Thunderbird")
      (execBinding "${mod} + SHIFT + f" "${pkgs.pcmanfm}/bin/pcmanfm" "open file manager")
      (execBinding "${mod} + d" "~/.local/bin/launcher" "app launcher (rofi retro, Tab: werkzeuge)")
      (execBinding "${mod} + o" "${config.programs.rofi.package}/bin/rofi -show window" "window switcher (all open windows)")
      (execBinding "${mod} + SPACE" "~/.local/bin/palette" "command palette")
      (execBinding "${mod} + SHIFT + v" "${pkgs.cliphist}/bin/cliphist list | ${config.programs.rofi.package}/bin/rofi -dmenu | ${pkgs.cliphist}/bin/cliphist decode | ${pkgs.wl-clipboard}/bin/wl-copy" "clipboard history picker")
      (execBinding "${mod} + CTRL + v" "${typeClipboard}/bin/type-clipboard" "paste clipboard and press Enter")
    ]
    ++ lib.optional bandit.hackBrowser.enable (execBinding "${mod} + CTRL + w" "hack-browser" "open LibreWolf (Hack), proxy 127.0.0.1:8080");

  # ─── System ────────────────────────────────────────────
  systemBindings = [
    (execBinding "${mod} + SHIFT + c" "hyprctl reload" "reload Hyprland config")
    # both ask the bar and do without it when it is down or not there
    (execBinding "${mod} + c" "~/.local/bin/arbeit _taste sitzungen" "Sitzungen (Menü; dann 0: HEAD, 1-9: hin), ohne Leiste: HEAD")
    (execBinding "${mod} + n" "~/.local/bin/arbeit _taste naechste" "nächste Sitzung, die fragt oder wartet")
    (execBinding "${mod} + CTRL + c" "~/.local/bin/arbeit" "arbeit: pick a session (Sitzungen)")
    (execBinding "${mod} + w" "~/.local/bin/werkbank" "werkbank: dev window for a project")
    (execBinding "${mod} + SHIFT + h" "~/.local/bin/hypr-pong" "phone (scrcpy) as right column, toggle")
    (execBinding "${mod} + SHIFT + b" "~/.local/bin/cockpit-browser" "cockpit browser (own profile, DevTools :9222)")
    (bind "${mod} + r" ''hl.dsp.submap("resize")'' "enter resize mode")
    (execBinding "${mod} + SHIFT + x" "${pkgs.hyprlock}/bin/hyprlock" "lock screen")

    (execBinding "XF86PowerOff" "~/.local/bin/powermenu" "power menu")
    (execBinding "${mod} + Escape" "~/.local/bin/powermenu" "power menu")
    (bind "${mod} + i" ''hl.dsp.global("quickshell:menue")'' "Menü: Ton, Helligkeit, Aus")
    (execBinding "${mod} + t" "~/.local/bin/farbe" "Farbe wechseln (colours, theme)")
    (execBinding "${mod} + m" "~/.local/bin/mc-keys" "Minecraft key help")

    (execBinding "${mod} + F1" "~/.local/bin/keybinds-menu" "keybinding help")
    (execBinding "${mod} + F2" "~/.local/bin/keybinds-menu" "keybinding help")
    (execBinding "${mod} + h" "~/.local/bin/keybinds-menu" "keybinding help")

    (execBinding "Print" "~/.local/bin/hypr-screenshot" "region screenshot")
    (execBinding "F11" "~/.local/bin/hypr-screenshot" "region screenshot")
    (execBinding "${mod} + SHIFT + s" "~/.local/bin/hypr-screenshot" "region screenshot")

    # Notifications: the desktop bar's (leiste/Meldungen.qml) or mako's. code:49 is the key left of 1: on the layout "at" it is a
    # dead key, and no key there gives a "grave" without Shift.
    (
      if shellMeldungen
      then bind "${mod} + code:49" ''hl.dsp.global("quickshell:meldungen")'' "Meldungen (Verlauf im Menü)"
      else execBinding "${mod} + code:49" "${pkgs.mako}/bin/makoctl restore" "restore last notification"
    )
    (execBinding "${mod} + SHIFT + d" (
      if shellMeldungen
      then "${lib.getExe config.desktop.ruhe} toggle"
      else "${pkgs.mako}/bin/makoctl mode -t dnd"
    ) "toggle do-not-disturb")
    (execBinding "${mod} + SHIFT + p" "~/.local/bin/waybar-stream toggle" "toggle stream mode (hide IPs, mute)")
    (
      if shellMeldungen
      then bind "${mod} + SHIFT + period" ''hl.dsp.global("quickshell:meldungen-zu")'' "dismiss all notifications"
      else execBinding "${mod} + SHIFT + period" "${pkgs.mako}/bin/makoctl dismiss --all" "dismiss all notifications"
    )
  ];

  # ─── Media keys ────────────────────────────────────────
  mediaKeys = [
    (execBinding "XF86AudioRaiseVolume" "${pactlBin} set-sink-volume @DEFAULT_SINK@ +5%" "volume up")
    (execBinding "XF86AudioLowerVolume" "${pactlBin} set-sink-volume @DEFAULT_SINK@ -5%" "volume down")
    (execBinding "XF86AudioMute" "${pactlBin} set-sink-mute @DEFAULT_SINK@ toggle" "mute toggle")
    (execBinding "XF86AudioMicMute" "${pactlBin} set-source-mute @DEFAULT_SOURCE@ toggle" "mic mute toggle")
    (execBinding "XF86MonBrightnessUp" "${brightnessctlBin} set +10%" "brightness up")
    (execBinding "XF86MonBrightnessDown" "${brightnessctlBin} set 10%-" "brightness down")
    (execBinding "XF86AudioPlay" "${playerctlBin} play-pause" "play/pause")
    (execBinding "XF86AudioNext" "${playerctlBin} next" "next track")
    (execBinding "XF86AudioPrev" "${playerctlBin} previous" "previous track")
  ];

  # Lid closed: only the panel goes dark; the laptop keeps running (logind only locks).
  lidSwitch = [
    (bindWithOptions "switch:on:Lid Switch" ''hl.dsp.dpms({ action = "disable", monitor = "eDP-1" })'' {locked = true;} "lid closed: panel off")
    (bindWithOptions "switch:off:Lid Switch" ''hl.dsp.dpms({ action = "enable", monitor = "eDP-1" })'' {locked = true;} "lid opened: panel on")
  ];

  # ─── Workspaces (explicit, no helper) ─────────────────
  workspaceSwitch =
    builtins.genList (i: let
      n = i + 1;
    in
      bind "${mod} + ${toString (lib.mod n 10)}" "hl.dsp.focus({ workspace = ${toString n} })" "switch to workspace ${toString n}")
    10;

  workspaceMove =
    builtins.genList (i: let
      n = i + 1;
    in
      bind "${mod} + SHIFT + ${toString (lib.mod n 10)}" "hl.dsp.window.move({ workspace = ${toString n} })" "move window to workspace ${toString n}")
    10;

  resizeBindings = [
    (bindWithOptions "j" "hl.dsp.window.resize({ x = -10, y = 0, relative = true })" {repeating = true;} "resize window left")
    (bindWithOptions "k" "hl.dsp.window.resize({ x = 0, y = 10, relative = true })" {repeating = true;} "resize window down")
    (bindWithOptions "l" "hl.dsp.window.resize({ x = 0, y = -10, relative = true })" {repeating = true;} "resize window up")
    (bindWithOptions "semicolon" "hl.dsp.window.resize({ x = 10, y = 0, relative = true })" {repeating = true;} "resize window right")
    (bindWithOptions "odiaeresis" "hl.dsp.window.resize({ x = 10, y = 0, relative = true })" {repeating = true;} "resize window right")
    (bindWithOptions "Left" "hl.dsp.window.resize({ x = -10, y = 0, relative = true })" {repeating = true;} "resize window left")
    (bindWithOptions "Down" "hl.dsp.window.resize({ x = 0, y = 10, relative = true })" {repeating = true;} "resize window down")
    (bindWithOptions "Up" "hl.dsp.window.resize({ x = 0, y = -10, relative = true })" {repeating = true;} "resize window up")
    (bindWithOptions "Right" "hl.dsp.window.resize({ x = 10, y = 0, relative = true })" {repeating = true;} "resize window right")
    (bind "Return" ''hl.dsp.submap("reset")'' "exit resize mode")
    (bind "Escape" ''hl.dsp.submap("reset")'' "exit resize mode")
    (bind "${mod} + r" ''hl.dsp.submap("reset")'' "exit resize mode")
  ];

  # One source for the keybinds menu: each list belongs to a group, rows are
  # written at build time as "group<TAB>keys<TAB>description".
  menuGroups = [
    ["Einstellungen" menueBindings]
    ["Anordnung" kachelBindings]
    ["Fenster" (directionalFocus ++ directionalMove ++ layoutBindings ++ mouseBindings)]
    ["Fenster" (map (b: b // {_args = ["Resize-Modus: ${builtins.head b._args}"] ++ builtins.tail b._args;}) resizeBindings)]
    ["Tabs" tabBindings]
    ["Arbeitsflächen" (workspaceSwitch ++ workspaceMove ++ workspaceScroll ++ desktopSwitch)]
    ["Apps" appBindings]
    ["System" systemBindings]
    ["Medien" mediaKeys]
  ];
  prettyKeys =
    builtins.replaceStrings
    ["SUPER" "SHIFT" "CTRL" "SPACE" "semicolon" "odiaeresis" "comma" "plus" "minus" "code:49" "period" "mouse:272" "mouse:273" "mouse_down" "mouse_up" "XF86"]
    ["Super" "Shift" "Ctrl" "Space" ";" "Ö" "Komma" "Plus" "Minus" "^ (links der 1)" "." "Maus links" "Maus rechts" "Rad runter" "Rad hoch" ""];
  menuRow = group: b: "${group}\t${prettyKeys (builtins.head b._args)}\t${(builtins.elemAt b._args 2).description}\n";
in {
  home.file.".local/share/keybinds-menu/hyprland.tsv".text =
    lib.concatMapStrings (g: lib.concatMapStrings (menuRow (builtins.head g)) (builtins.elemAt g 1)) menuGroups;

  wayland.windowManager.hyprland = {
    settings.bind =
      directionalFocus
      ++ directionalMove
      ++ layoutBindings
      ++ kachelBindings
      ++ menueBindings
      ++ tabBindings
      ++ appBindings
      ++ systemBindings
      ++ mediaKeys
      ++ workspaceSwitch
      ++ workspaceMove
      ++ workspaceScroll
      ++ desktopSwitch
      ++ mouseBindings
      ++ lidSwitch;

    submaps = {
      resize = {
        onDispatch = "reset";
        settings.bind = resizeBindings;
      };
    };
  };
}
