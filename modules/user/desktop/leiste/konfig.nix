# The JSON the shell reads (Konfig.qml), also while it runs. Shared by the laptop and tools/desktop-probe.
# schema: the scheme's name as in lib/repository.nix lookRoles; becomes `thema`, "" for a look the menu does not offer.
# rund: corner radius in px (config.look.rund).
# farbe: base16 slot name -> "#rrggbb"; focus: the slot of the accent (lib/repository.nix lookRoles).
# befehle: name -> argv; hin, zu, lichtSetzen, vpnAn and vpnAus get one more argument (session name, "55%", UUID).
#   data (one JSON line on stdout): sitzungen, netz, arbeit, warnungen, schritt, container, protokoll; vpnListe prints nmcli lines (logik.js vpnLesen)
#   runs while the menu of the ports is open, one JSON line per look: ports
#   run on, one line per change: netzWaechter vpnWaechter; freigabeWaechter only runs, nobody reads it
#   actions: hin zu head zielKopieren vpnKopieren streamAus fehlerZeigen ruheAn ruheAus fensterSuche tonMehr lichtSetzen
#     los schrittZeigen anordnungVor anordnungZurueck gitZeigen (gets the folder) portsZeigen
#     portKopieren (gets the address) portOeffnen (gets the URL)
#     lanKopieren tailscaleKopieren bluetoothMehr wlanMehr kalenderMehr vpnAn vpnAus sperren schlafen neustart aus abmelden
# meldungen: the shell is the notification service; false: mako is.
# pfade: a leading ~ and $VAR are expanded by Konfig.qml.
{
  schema,
  farbe,
  focus,
  schrift,
  schriftPt,
  rund,
  befehle,
  meldungen,
  pfade ? {},
}: {
  # the names `farbe` knows (tools/farbe)
  thema =
    if builtins.elem schema ["Gruvbox" "Dracula" "Catppuccin" "Bernstein" "Nachtblau" "Papier"]
    then builtins.replaceStrings ["G" "D" "C" "B" "N" "P"] ["g" "d" "c" "b" "n" "p"] schema
    else "";
  farben = {
    grund = farbe "base00";
    flaeche = farbe "base01";
    text = farbe "base05";
    leise = farbe "base04";
    akzent = farbe focus;
    achtung = farbe "base0A";
    fehler = farbe "base08";
    # what a word in the right half is about
    bedeutung = {
      netz = farbe "base0D";
      ziel = farbe "base0E";
      git = farbe "base0C";
      gut = farbe "base0B";
    };
    # one fixed colour per workspace, in turn; never red or yellow, those mean error and attention
    flaechen = map farbe ["base09" "base0B" "base0C" "base0D" "base0E"];
  };
  inherit schrift schriftPt rund befehle meldungen;
  pfade =
    {
      ki = "~/.cache/claude-hud/usage.json";
      ziel = "~/src/sec/.pentest-session";
      sitzungen = "~/.local/state/arbeit/sitzungen";
      claude = "~/.claude/sessions";
      kacheln = "$XDG_RUNTIME_DIR/kacheln.json"; # hyprland/kacheln.lua
      eigene = "~/.config/desktop/einstellungen.json"; # tools/schreibtisch
      streamAuto = "$XDG_RUNTIME_DIR/bar-stream-auto";
      streamManuell = "$XDG_RUNTIME_DIR/bar-stream-manual";
      ruhe = "$XDG_RUNTIME_DIR/bar-ruhe";
      stat = "/proc/stat";
      speicher = "/proc/meminfo";
      netzwerk = "/proc/net/dev";
      # set by the start script: the numbers in these sysfs paths change between boots
      kamera = "$LEISTE_KAMERA";
      temperatur = "$LEISTE_TEMPERATUR";
      licht = "$LEISTE_LICHT";
    }
    // pfade;
}
