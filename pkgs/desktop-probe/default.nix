# The desktop shell in a cage (tools/desktop-probe): photos and load without touching the running session.
{
  lib,
  writeShellApplication,
  makeFontsConf,
  nerd-fonts,
  tzdata,
  bash,
  bubblewrap,
  dbus,
  foot,
  fzf,
  coreutils,
  gawk,
  glib,
  getconf,
  git,
  gnugrep,
  gnused,
  grim,
  hyprland,
  jq,
  kitty,
  less,
  labwc,
  iproute2,
  libnotify,
  pipewire,
  python3,
  quickshell,
  rofi,
  tmux,
  util-linux,
  emptyDirectory,
  wireplumber,
  wtype,
  writeText,
  farbdatei ? ../../themes/gruvbox.yaml,
}: let
  repo = import ../../lib/repository.nix {inherit lib;};
  zeilen = lib.splitString "\n" (builtins.readFile farbdatei);
  # value of `key: "value"` in the palette file
  wert = key: lib.head (lib.concatMap (z: let m = builtins.match "[ ]*${key}: \"([^\"]*)\"" z; in lib.optionals (m != null) m) zeilen);
  python = python3.withPackages (ps: [ps.python-dbusmock ps.pygobject3]);
  hex = slot: lib.removePrefix "#" (wert slot);
  foot-ini = writeText "foot.ini" ''
    font=0xProto Nerd Font Mono:size=16
    pad=22x18
    [colors-dark]
    background=${hex "base00"}
    foreground=${hex "base05"}
    regular1=${hex "base08"}
    regular2=${hex "base0B"}
    regular3=${hex "base0A"}
  '';
  # the laptop's own rule for the window of `los`; the module needs its pkgs only for the start commands
  los-regel = lib.findFirst (r: r.name == "los") null (map (r: lib.head r._args)
    (import ../../modules/user/desktop/hyprland/rules.nix {
      inherit lib;
      pkgs = {};
    }).wayland.windowManager.hyprland.settings.window_rule);
  konfig = writeText "leiste-probe.json" (builtins.toJSON (import ../../modules/user/desktop/leiste/konfig.nix {
    schema = wert "name";
    farbe = wert;
    focus = repo.lookRoles.${wert "name"}.focus;
    schrift = "0xProto Nerd Font Mono";
    schriftPt = 16;
    rund = 4;
    meldungen = true;
    # every command is the logging stand-in of the script itself, only the VPN watcher (NetworkManager is mocked), do not disturb and the window of `los` are real
    befehle =
      {
        vpnWaechter = ["bash" "${../../tools/leiste-vpn.sh}"];
        anordnungVor = ["hyprctl" "eval" "kacheln.weiter(1)"];
        anordnungZurueck = ["hyprctl" "eval" "kacheln.weiter(-1)"];
        los = ["bash" "${../../tools/leiste-los.sh}" "/tmp/home/.local/bin/los"];
        ruheAn = ["bash" "${../../tools/leiste-ruhe.sh}" "an"];
        ruheAus = ["bash" "${../../tools/leiste-ruhe.sh}" "aus"];
      }
      // lib.genAttrs [
        "sitzungen"
        "netz"
        "arbeit"
        "warnungen"
        "schritt"
        "schrittZeigen"
        "container"
        "protokoll"
        "freigabeWaechter"
        "gitZeigen"
        "portsZeigen"
        "ports"
        "portKopieren"
        "portOeffnen"
        "netzWaechter"
        "vpnListe"
        "vpnAn"
        "vpnAus"
        "lanKopieren"
        "tailscaleKopieren"
        "bluetoothMehr"
        "wlanMehr"
        "kalenderMehr"
        "hin"
        "zu"
        "head"
        "zielKopieren"
        "vpnKopieren"
        "streamAus"
        "fehlerZeigen"
        "fensterSuche"
        "tonMehr"
        "lichtSetzen"
        "sperren"
        "schlafen"
        "neustart"
        "aus"
        "abmelden"
      ] (name: ["bash" "/desktop-probe" "_attrappe" name]);
    pfade = {
      stat = "~/falsch/stat";
      speicher = "~/falsch/meminfo";
      netzwerk = "~/falsch/netzwerk";
      kamera = "~/falsch/kamera";
    };
  }));
in
  writeShellApplication {
    name = "desktop-probe";
    # German quotes and a literal ~ are text for the photo; the $ is for awk, jq and sed.
    excludeShellChecks = ["SC1111" "SC2016" "SC2088"];
    runtimeInputs = [bash bubblewrap coreutils dbus foot fzf gawk getconf git glib gnugrep gnused grim hyprland iproute2 jq kitty labwc less libnotify pipewire python quickshell rofi tmux util-linux wireplumber wtype];
    text =
      ''
          PROBE_LEISTE=''${PROBE_LEISTE:-${../../modules/user/desktop/leiste}}
          PROBE_KONFIG=''${PROBE_KONFIG:-${konfig}}
          PROBE_FONTS=${makeFontsConf {fontDirectories = [nerd-fonts._0xproto];}}
          PROBE_ROFI=''${PROBE_ROFI:-${emptyDirectory}}
          PROBE_FARBEN="${hex "base04"} ${hex repo.lookRoles.${wert "name"}.focus} ${hex "base02"} ${hex "base10"}"
          PROBE_AKKU=${./akku.py}
          PROBE_FUNK=${./funk.py}
          PROBE_PROGRAMM=${./programm.py}
          PROBE_LOS=${lib.fileset.toSource {
          root = ../../tools;
          fileset = lib.fileset.unions [../../tools/los.py ../../tools/los.toml];
        }}
          PROBE_REGEL=${writeText "los-regel.lua" "hl.window_rule(${lib.generators.toLua {} los-regel})"}
          PROBE_MAUS=${./maus.py}
          PROBE_KACHELN=${../../modules/user/desktop/hyprland/kacheln.lua}
          PROBE_ARBEIT=${../../tools/arbeit}
          PROBE_TAFEL=${../../tools/tafel.py}
          PROBE_TMUX=${../../modules/shared/tmux.conf}
        PROBE_DBUS=${dbus}/share/dbus-1/session.conf
        export PROBE_FOOT=${foot-ini}
        PROBE_TZDIR=${tzdata}/share/zoneinfo
      ''
      + builtins.readFile ../../tools/desktop-probe;
    meta = {
      description = "Shows the laptop's desktop shell in a sandboxed Hyprland without a screen";
      platforms = lib.platforms.linux;
    };
  }
