#!/usr/bin/env bash
# Super+D launcher: rofi apps (drun) plus the "werkzeuge" tab (Tab key) with pentest/RE tools and quick actions.
# Only launches: a CLI tool opens its --help in kitty, a GUI opens empty. Nothing here starts a scan or sends packets.
# Called without ROFI_RETV it starts rofi; rofi then calls it again as the script mode (ROFI_RETV set).
# Env: L_<TAG> pango colours per tag (SCHNELL RECON WEB RE NETZ NOTIZ), L_DIM, L_SECLISTS (folder),
#      LAUNCHER_THEME (rofi theme name or .rasi path). Commands: rofi kitty pcmanfm setsid nvim.
set -euo pipefail
PATH=$PATH:$HOME/.local/bin # Hyprland's PATH lacks it; appended so Nix inputs and test stubs win

if [[ -z ${ROFI_RETV:-} ]]; then
  exec rofi -show drun -modi "drun,werkzeuge:$0" -theme "${LAUNCHER_THEME:-retro-launcher}" -no-show-icons
fi

run() { setsid -f "$@" >/dev/null 2>&1 </dev/null; } # detach, so rofi can close

if ((ROFI_RETV == 1)); then
  read -r kind arg <<<"${ROFI_INFO:-}"
  case $kind in
    help) run kitty --title "$arg" --hold "$arg" --help ;;
    gui) run "$arg" ;;
    edit) run kitty --title "${arg##*/}" "${EDITOR:-nvim}" "$arg" ;;
    dir) run pcmanfm "$arg" ;;
    term) read -ra cmd <<<"$arg"; run kitty --title "${cmd[0]}" --hold "${cmd[@]}" ;;
  esac
  exit 0
fi

dim=${L_DIM:-#848488}
printf '\0markup-rows\x1ftrue\n\0no-custom\x1ftrue\n'
# row <TAG> <action> <label> <hint>: the tag is a coloured column; rofi filters on the plain text
row() {
  local c="L_$1" t=$1
  while ((${#t} < 7)); do t+=' '; done
  printf '%s %s  %s\0display\x1f<span color="%s"><b>%s</b></span> %s  <span color="%s">%s</span>\x1finfo\x1f%s\n' \
    "$t" "$3" "$4" "${!c:-$dim}" "$t" "$3" "$dim" "$4" "$2"
}
# tool <TAG> help|gui <binary> <hint>: only listed when installed
tool() { if command -v "$3" >/dev/null 2>&1; then row "$1" "$2 $3" "$3" "$4"; fi; }

row SCHNELL "edit $HOME/src/scope.md" scope.md "Was ist freigegeben"
row SCHNELL "term lage --full" lage "Lage-Board der Sitzung"
row SCHNELL "dir $HOME/pentest/heimnetz/loot" loot "Heimnetz-Loot im Dateimanager"
row SCHNELL "term pult" pult "Was wartet, was läuft"
tool RECON help nmap "Ports und Dienste"
tool RECON help arp-scan "Geräte im LAN"
tool RECON help dig "DNS abfragen"
tool RECON help whois "Wem gehört die Domain"
tool RECON help theHarvester "Mails und Subdomains (OSINT)"
tool RECON help maigret "Konten zu einem Namen"
tool RECON help sherlock "Social-Konten suchen"
tool RECON help shodan "Shodan-Suche"
tool WEB gui cockpit-browser "Browser mit DevTools :9222"
tool WEB help hydra "Logins prüfen"
if [[ -n ${L_SECLISTS:-} ]]; then row WEB "dir $L_SECLISTS" seclists "Wortlisten"; fi
tool RE help objdump "Maschinencode ansehen"
tool RE help readelf "ELF-Kopf und Sektionen"
tool RE help strace "Systemaufrufe verfolgen"
tool RE help ltrace "Bibliotheksaufrufe verfolgen"
tool RE help exiftool "Metadaten lesen"
tool RE help pspy "Prozesse ohne root sehen"
tool NETZ gui wireshark "Pakete ansehen"
tool NETZ help tcpdump "Pakete mitschneiden"
tool NETZ help socat "Ports verbinden, Pivot"
tool NETZ help wg "WireGuard"
tool NETZ help openvpn "VPN (HTB, THM)"
tool NETZ help aircrack-ng "WLAN-Schlüssel"
tool NETZ help wifite "WLAN-Prüfung"
tool NETZ help hcxpcapngtool "WLAN-Mitschnitt umwandeln"
tool NOTIZ gui obsidian "Notizen"
