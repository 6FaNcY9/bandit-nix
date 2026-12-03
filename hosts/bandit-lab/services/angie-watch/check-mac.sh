# Read-only health check, piped over ssh into `sh -s` on Angie's Mac (no sudo).
# Prints PROBLEM/HINWEIS lines; angie-watch sends them over ntfy.
T=/Applications/Tailscale.app/Contents/MacOS/Tailscale
F=/usr/libexec/ApplicationFirewall/socketfilterfw
W="$HOME/Library/Application Support/ts-wache"

$F --getglobalstate 2>/dev/null | grep -qi enabled || echo "PROBLEM Firewall ist aus"
$F --getstealthmode 2>/dev/null | grep -qiE 'is on|enabled' || echo "PROBLEM Tarnmodus ist aus"
fdesetup status 2>/dev/null | grep -q 'is On' || echo "PROBLEM FileVault ist aus"
launchctl print "gui/$(id -u)/de.vino.ts-wache" >/dev/null 2>&1 || echo "PROBLEM ts-wache laeuft nicht"

if [ "$(cat "$W/modus" 2>/dev/null)" = pause ]; then
  echo "HINWEIS VPN/Werbefilter gerade pausiert (WLAN-Anmeldung oder Lab weg)"
else
  $T status 2>/dev/null | grep -q 'exit node;' || echo "PROBLEM VPN (Mullvad) ist aus"
  [ "$(dig +short +time=3 +tries=1 doubleclick.net | head -1)" = 0.0.0.0 ] || echo "PROBLEM Werbefilter greift nicht"
fi

free=$(df -g / | awk 'NR==2{print $4}')
[ "${free:-0}" -ge 10 ] || echo "PROBLEM nur noch ${free} GB frei"

up=$(softwareupdate -l 2>&1 | grep -E '^\s*\* Label' | sed 's/.*Label: //' | head -3 | tr '\n' ',')
[ -z "$up" ] || echo "PROBLEM macOS-Updates offen: $up"

lsof -nP -iTCP -sTCP:LISTEN 2>/dev/null | grep -qE ':(5000|7000) ' && echo "HINWEIS AirPlay-Empfaenger ist an"
[ -d "$HOME/Desktop/DuckDuckGo.app" ] && echo "HINWEIS DuckDuckGo liegt noch auf dem Schreibtisch"
echo "CHECK fertig"
