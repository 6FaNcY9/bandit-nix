# Launcher (Super+Space) entries for the tools in ~/.local/bin.
# Ids match the hand-made files in ~/.local/share/applications, which shadow these until deleted.
{
  config,
  lib,
  pkgs,
  ...
}: let
  bin = "${config.home.homeDirectory}/.local/bin";
  gui = id: name: icon: comment: {
    inherit name icon comment;
    exec = "${bin}/${id}";
    terminal = false;
    categories = ["Utility"];
    settings.Keywords = "${id};";
  };
  term = id: name: comment:
    gui id name "utilities-terminal" comment
    // {exec = "${pkgs.kitty}/bin/kitty --title ${id} -e ${bin}/${id}";};
in {
  xdg.desktopEntries = lib.mapAttrs' (id: v:
    lib.nameValuePair (
      if id == "handy-schirm"
      then id
      else "vino-${id}"
    )
    v) {
    handy-schirm =
      gui "handy-schirm" "Handy-Schirm" "phone" "Bildschirm vom Handy pong groß im Fenster"
      // {settings.Keywords = "handy;pong;phone;scrcpy;schirm;";};
    cockpit-browser = gui "cockpit-browser" "Cockpit-Browser" "web-browser" "Browser im Cockpit";
    keybinds-menu = gui "keybinds-menu" "Tastenkürzel" "preferences-desktop-keyboard" "Alle Tastenkürzel zeigen";
    mc-keys = gui "mc-keys" "Minecraft-Tasten" "input-gaming" "Minecraft-Tastenhilfe";
    net-menu = gui "net-menu" "Netzwerk-Menü" "network-wireless" "WLAN und Netz";
    powermenu = gui "powermenu" "Power-Menü" "system-shutdown" "Sperren, Abmelden, Neustart";
    hypr-screenshot = gui "hypr-screenshot" "Screenshot" "camera-photo" "Bildschirmfoto";
    vorlesen-stopp = gui "vorlesen-stopp" "Vorlesen stoppen" "media-playback-stop" "Vorlesen sofort beenden";
    claude-sprich = gui "claude-sprich" "Claude sprechen (Factorio)" "audio-input-microphone" "Push-to-talk an/aus";
    werkbank = gui "werkbank" "Werkbank" "applications-development" "Werkbank öffnen";
    # cockpit opens its own kitty
    cockpit = gui "cockpit" "Cockpit" "utilities-terminal" "Claude-Cockpit in tmux";
    ki = term "ki" "KI (Claude)" "Claude im Terminal";
    lage = term "lage" "Lage" "Was macht die Claude-Session gerade";
    claude-lokal = term "claude-lokal" "Claude lokal (Qwen)" "Claude mit lokalem Qwen";
    freecode = term "freecode" "Freecode" "Coding ohne Abo";
    hermes = term "hermes" "Hermes" "Hermes-Agent";
    factorio-server = term "factorio-server" "Factorio-Server" "Lokaler Factorio-Server";
    slayer = term "slayer" "Slayer (SSH)" "SSH zu slayerpc";
  };
}
