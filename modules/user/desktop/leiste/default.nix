# The new desktop shell's bar (Quickshell, plan 2026-12-24) as a user service. "waybar" is the way back: Waybar's two bars
# and nothing of this. With "neu" Waybar does not run at all; the bar and the palette still call its scripts in ~/.local/bin
# (waybar.nix).
{
  config,
  lib,
  pkgs,
  ...
}: let
  schema = config.lib.stylix.colors.scheme;
  roles = (import ../../../../lib/repository.nix {inherit lib;}).lookRoles.${schema} or {};
  bin = "${config.home.homeDirectory}/.local/bin";
  hyprlock = lib.getExe pkgs.hyprlock;

  # Same script as in waybar.nix.
  waybarDns = pkgs.writeShellApplication {
    name = "waybar-dns";
    runtimeInputs = [pkgs.iproute2 pkgs.jq pkgs.coreutils pkgs.getent];
    text = builtins.readFile ../../../../tools/waybar-dns.sh;
  };
  # waybar-target comes from ~/.local/bin (waybar.nix), systemctl from the system.
  netz = pkgs.writeShellApplication {
    name = "leiste-netz";
    runtimeInputs = [pkgs.coreutils pkgs.iproute2 pkgs.jq pkgs.wl-clipboard];
    text = builtins.readFile ../../../../tools/leiste-netz.sh;
  };
  arbeit = pkgs.writeShellApplication {
    name = "leiste-arbeit";
    # hyprctl comes from the system
    runtimeInputs = with pkgs; [coreutils gawk git iproute2 jq procps tmux];
    text = builtins.readFile ../../../../tools/leiste-arbeit.sh;
  };
  ports = pkgs.writeShellApplication {
    name = "leiste-ports";
    runtimeInputs = with pkgs; [iproute2 python3 systemd tailscale];
    text = ''exec python3 ${../../../../tools/leiste-ports.py}'';
  };
  vpnWaechter = pkgs.writeShellApplication {
    name = "leiste-vpn";
    runtimeInputs = [pkgs.glib pkgs.gnugrep pkgs.util-linux];
    text = builtins.readFile ../../../../tools/leiste-vpn.sh;
  };
  zu = pkgs.writeShellApplication {
    name = "leiste-zu";
    runtimeInputs = [pkgs.libnotify];
    text = builtins.readFile ../../../../tools/leiste-zu.sh;
  };
  losFenster = pkgs.writeShellApplication {
    name = "leiste-los";
    # hyprctl comes from the system
    runtimeInputs = [pkgs.kitty pkgs.util-linux];
    text = builtins.readFile ../../../../tools/leiste-los.sh;
  };
  # C.UTF-8: the states stay English and the names whole. It never asks for a password (that needs --ask).
  nmcli = ["${pkgs.coreutils}/bin/env" "LC_ALL=C.UTF-8" "${pkgs.networkmanager}/bin/nmcli"];
  ruhe = lib.getExe config.desktop.ruhe;
  warnungen = pkgs.writeShellApplication {
    name = "leiste-warnungen";
    runtimeInputs = [pkgs.coreutils pkgs.gnugrep pkgs.jq waybarDns];
    text = builtins.readFile ../../../../tools/leiste-warnungen.sh;
  };

  konfig = pkgs.writeText "leiste.json" (builtins.toJSON (import ./konfig.nix {
    inherit schema;
    farbe = slot: config.look.text.${slot};
    focus = roles.focus or "base0C"; # as in look.nix
    schrift = config.stylix.fonts.monospace.name;
    schriftPt = config.stylix.fonts.sizes.desktop;
    inherit (config.look) rund;
    meldungen = config.desktop.meldungen == "leiste";
    befehle = {
      # timeout ends the children of a hanging call too; the bar's own limit (Abfrage.qml) reaches only the first process
      sitzungen = ["${pkgs.coreutils}/bin/timeout" "-k" "1" "12" "${bin}/arbeit" "zeilen" "--json"];
      netz = ["${pkgs.coreutils}/bin/timeout" "-k" "1" "12" (lib.getExe netz)];
      arbeit = ["${pkgs.coreutils}/bin/timeout" "-k" "1" "12" (lib.getExe arbeit)];
      anordnungVor = ["hyprctl" "eval" "kacheln.weiter(1)"];
      anordnungZurueck = ["hyprctl" "eval" "kacheln.weiter(-1)"];
      gitZeigen = [(lib.getExe pkgs.kitty) (lib.getExe pkgs.lazygit) "-p"];
      portsZeigen = [(lib.getExe pkgs.kitty) "${pkgs.procps}/bin/watch" "-t" "-n" "2" "${pkgs.iproute2}/bin/ss -tulnp"];
      # setpriv: ends with the bar
      ports = ["${pkgs.util-linux}/bin/setpriv" "--pdeathsig" "TERM" (lib.getExe ports)];
      portKopieren = ["${pkgs.wl-clipboard}/bin/wl-copy" "--"];
      portOeffnen = ["${pkgs.xdg-utils}/bin/xdg-open"];
      warnungen = ["${pkgs.coreutils}/bin/timeout" "-k" "1" "12" (lib.getExe warnungen)];
      schritt = ["${bin}/lage" "bar" "schritt"];
      schrittZeigen = ["${bin}/lage" "bar" "schritt" "--open"];
      container = ["${bin}/waybar-containers"];
      protokoll = ["${bin}/waybar-logs"];
      los = [(lib.getExe losFenster) "${bin}/los"];
      # setpriv: ends with the bar, as in leiste-vpn.sh
      freigabeWaechter = ["${pkgs.util-linux}/bin/setpriv" "--pdeathsig" "TERM" "${bin}/waybar-privacy"];
      netzWaechter = ["${pkgs.util-linux}/bin/setpriv" "--pdeathsig" "TERM" "${pkgs.iproute2}/bin/ip" "-o" "monitor" "link" "address" "route"];
      vpnListe = nmcli ++ ["-t" "-f" "UUID,TYPE,STATE,NAME" "connection" "show"];
      vpnWaechter = [(lib.getExe vpnWaechter)];
      vpnAn = nmcli ++ ["connection" "up" "uuid"];
      vpnAus = nmcli ++ ["connection" "down" "uuid"];
      hin = ["${bin}/arbeit" "hin"];
      head = ["${bin}/arbeit" "head"];
      zu = [(lib.getExe zu) "${bin}/arbeit" "${bin}/waybar-stream"]; # and the name, an argument of its own
      zielKopieren = ["${bin}/waybar-target" "copy" "target"];
      vpnKopieren = ["${bin}/waybar-target" "copy" "vpn"];
      lanKopieren = [(lib.getExe netz) "kopieren" "lan"];
      tailscaleKopieren = [(lib.getExe netz) "kopieren" "tailscale"];
      bluetoothMehr = ["${pkgs.blueman}/bin/blueman-manager"];
      kalenderMehr = ["${pkgs.thunderbird}/bin/thunderbird" "-calendar"];
      wlanMehr = ["${pkgs.networkmanagerapplet}/bin/nm-connection-editor"];
      streamAus = ["${bin}/waybar-stream" "toggle"];
      # what the old bar had on its left and right click, in one window
      fehlerZeigen = [(lib.getExe pkgs.kitty) "sh" "-c" "systemctl --failed --no-pager; systemctl --user --failed --no-pager; exec journalctl -p err -b -f"];
      ruheAn = [ruhe "an"];
      ruheAus = [ruhe "aus"];
      fensterSuche = [(lib.getExe config.programs.rofi.package) "-show" "window"];
      tonMehr = [(lib.getExe pkgs.pavucontrol)];
      lichtSetzen = [(lib.getExe pkgs.brightnessctl) "set"];
      sperren = [hyprlock];
      schlafen = ["${pkgs.runtimeShell}" "-c" "${hyprlock} & systemctl suspend"];
      neustart = ["systemctl" "reboot"];
      aus = ["systemctl" "poweroff"];
      abmelden = ["hyprctl" "dispatch" "hl.dsp.exit()"];
    };
  }));

  start = pkgs.writeShellScript "leiste" ''
    # arbeit, lage and waybar-target live in ~/.local/bin; hyprctl and systemctl come from the system.
    export PATH="${bin}:/run/wrappers/bin:/etc/profiles/per-user/${config.home.username}/bin:/run/current-system/sw/bin:$PATH"
    # Not the store path: new colours replace this link and the running bar reads it again, without a restart.
    export LEISTE_KONFIG="${config.xdg.configHome}/leiste/konfig.json"
    # k10temp Tctl by PCI path; the numbers in both paths change between boots. No match: the bar shows no heat.
    for f in /sys/devices/pci0000:00/0000:00:18.3/hwmon/hwmon*/temp1_input; do export LEISTE_TEMPERATUR=$f; break; done
    for f in /sys/class/backlight/*; do export LEISTE_LICHT=$f; break; done
    # The device node is an interface of the camera, its parent the USB port.
    for f in /sys/class/video4linux/video0/device/../power/runtime_status; do export LEISTE_KAMERA=$f; break; done
    # Quickshell's own crash handler writes its whole log and a report to ~/.cache/quickshell/crashes, opens a window and starts
    # itself again in the same process, which systemd never sees. Without it a crash is one, and Restart= below does the rest.
    export QS_DISABLE_CRASH_HANDLER=1
    exec ${lib.getExe pkgs.quickshell} -p ${lib.fileset.toSource {
      root = ./.;
      fileset = lib.fileset.fileFilter (f: f.hasExt "qml" || f.name == "logik.js") ./.;
    }}
  '';
in {
  options.desktop.leiste = lib.mkOption {
    type = lib.types.enum ["neu" "waybar"];
    default = "neu";
    description = "The desktop's bar: the own Quickshell shell on top, or Waybar on top and at the bottom as before.";
  };
  options.desktop.meldungen = lib.mkOption {
    type = lib.types.enum ["leiste" "mako"];
    default =
      if config.desktop.leiste == "neu"
      then "leiste"
      else "mako";
    description = ''
      Who shows the notifications: the bar (popups, history in the menu) or mako as before. Only one of them runs, both want
      the D-Bus name org.freedesktop.Notifications.
    '';
  };
  options.desktop.ruhe = lib.mkOption {
    type = lib.types.package;
    readOnly = true;
    description = "The command leiste-ruhe: do not disturb of the bar, on and off.";
    default = pkgs.writeShellApplication {
      name = "leiste-ruhe";
      runtimeInputs = [pkgs.coreutils];
      text = builtins.readFile ../../../../tools/leiste-ruhe.sh;
    };
  };

  config = lib.mkMerge [
    {
      assertions = [
        {
          assertion = config.desktop.leiste == "neu" || config.desktop.meldungen == "mako";
          message = "desktop.meldungen = \"leiste\" needs desktop.leiste = \"neu\"";
        }
      ];
    }
    (lib.mkIf (config.desktop.leiste == "neu") {
      xdg.configFile."leiste/konfig.json".source = konfig;

      # A notification sent while the bar is down starts it and waits for it, as with mako. Only systemd starts it (so there is
      # never a second one); when the unit fails or has no Wayland, dbus-broker gives the sender an error at once.
      xdg.dataFile."dbus-1/services/org.freedesktop.Notifications.service" = lib.mkIf (config.desktop.meldungen == "leiste") {
        text = ''
          [D-BUS Service]
          Name=org.freedesktop.Notifications
          Exec=${pkgs.coreutils}/bin/false
          SystemdService=leiste.service
        '';
      };

      # "Nicht stören" of a mako that still runs goes over to the bar; afterwards the bar answers here and knows no modes
      home.activation.ruheVonMako = lib.mkIf (config.desktop.meldungen == "leiste") (lib.hm.dag.entryBetween ["reloadSystemd"] ["writeBoundary"] ''
        if ${pkgs.coreutils}/bin/timeout 2 ${pkgs.mako}/bin/makoctl mode 2>/dev/null | ${pkgs.gnugrep}/bin/grep -x dnd >/dev/null; then run ${ruhe} an; fi
      '');

      systemd.user.services.leiste = {
        Unit = {
          Description = "Desktop bar (Quickshell)";
          PartOf = ["graphical-session.target"];
          After = ["graphical-session.target"] ++ lib.optional (config.desktop.meldungen == "leiste") "mako.service";
          ConditionEnvironment = "WAYLAND_DISPLAY";
          # After a crash of Hyprland the bar cannot start until the next one runs, which can take a login. With a start limit
          # systemd would give up before that and refuse the new session's start too.
          StartLimitIntervalSec = 0;
          # A mako that still runs after the switch would keep the notifications for itself.
          Conflicts = lib.mkIf (config.desktop.meldungen == "leiste") ["mako.service"];
        };
        Service = {
          ExecStart = "${start}";
          Restart = "on-failure";
          RestartSec = 2;
          # A core dump would put the text of the notifications on the disk (Quickshell's crash reports: see QS_DISABLE_CRASH_HANDLER).
          LimitCORE = 0;
          # Windows opened by a click are children of the bar: a restart must not close them.
          KillMode = "process";
        };
        Install.WantedBy = ["graphical-session.target"];
      };
    })
  ];
}
