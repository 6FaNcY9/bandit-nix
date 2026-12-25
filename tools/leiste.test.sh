#!/usr/bin/env bash
# Test for tools/leiste-*.sh with stub commands first on PATH.
# Run: tools/leiste.test.sh
set -euo pipefail
trap 'echo "FAIL at line $LINENO" >&2' ERR
here=$(cd "$(dirname "$0")" && pwd)
t=$(mktemp -d); trap 'rm -rf "$t"' EXIT

# Steered per call by env vars: V4/V6=1|0 (default route), VPN, ZIEL, SYS/USR (failed units, "kaputt" = systemctl fails),
# PLATTE, DNS=ok|off|none|kaputt.
mkdir "$t/stub"
stub() { cat >"$t/stub/$1"; chmod +x "$t/stub/$1"; } # stub <name>: stdin is the script
ist() { [[ $1 == "$2" ]] || { echo "FAIL at line ${BASH_LINENO[0]}: $1, expected $2" >&2; exit 1; }; }
stub ip <<'EOF'
#!/usr/bin/env bash
case "$1 $3 ${6:-}" in
"-4 addr wlan0") echo '[{"addr_info":[{"local":"192.0.2.17"}]}]'; exit ;;
"-4 addr tailscale0") [[ -z ${TS:-} ]] || echo "[{},{\"addr_info\":[{\"local\":\"$TS\"}]}]"; exit ;;
*" addr "*) echo '[]'; exit ;;
esac
case $1 in -4) on=${V4:-1} ;; -6) on=${V6:-0} ;; esac
wege='[{"dst":"default","dev":"wlan0"}]'
if [[ $on == 1 ]]; then echo "${WEGE:-$wege}"; else echo '[]'; fi
EOF
stub wl-copy <<'EOF'
#!/usr/bin/env bash
cat >"$KOPIE"
EOF
stub gdbus <<'EOF'
#!/usr/bin/env bash
[[ $* == "monitor --system --dest org.freedesktop.NetworkManager" ]] || exit 1
n=/org/freedesktop/NetworkManager
echo "Monitoring signals from all objects owned by org.freedesktop.NetworkManager"
echo "The name org.freedesktop.NetworkManager is owned by :1.5"
echo "$n/AccessPoint/7: org.freedesktop.DBus.Properties.PropertiesChanged ('org.freedesktop.NetworkManager.AccessPoint', {'Strength': <byte 0x46>}, @as [])"
echo "$n/ActiveConnection/3: org.freedesktop.NetworkManager.Connection.Active.StateChanged (uint32 2, uint32 1)"
echo "$n/Settings: org.freedesktop.NetworkManager.Settings.NewConnection (objectpath '$n/Settings/4',)"
echo "$n/Settings/4: org.freedesktop.NetworkManager.Settings.Connection.Updated ()"
echo "$n/Settings: org.freedesktop.NetworkManager.Settings.ConnectionRemoved (objectpath '$n/Settings/4',)"
EOF
stub waybar-target <<'EOF'
#!/usr/bin/env bash
[[ $1 == get ]] && printf '%s\n%s\n' "${VPN:-}" "${ZIEL:-}"
EOF
stub systemctl <<'EOF'
#!/usr/bin/env bash
if [[ $1 == --user ]]; then u=${USR:-}; else u=${SYS:-}; fi
[[ $u != kaputt ]] || exit 1
for n in $u; do echo "$n loaded failed failed Beispiel"; done
EOF
stub df <<'EOF'
#!/usr/bin/env bash
printf 'Use%%\n %s%%\n' "${PLATTE:-41}"
EOF
stub waybar-dns <<'EOF'
#!/usr/bin/env bash
case ${DNS:-ok} in none) echo '{"text":""}' ;; kaputt) exit 1 ;; *) echo "{\"text\":\"DNS\",\"class\":\"$DNS\"}" ;; esac
EOF
export PATH=$t/stub:$PATH DNS=ok
netz() { bash "$here/leiste-netz.sh"; }
warn() { bash "$here/leiste-warnungen.sh"; }

lan='"lan":"192.0.2.17","tailscale":""'
ist "$(netz)" '{"vpn":"","ziel":"","netz":true,'"$lan}"
ist "$(VPN=198.51.100.7 ZIEL=192.0.2.42 netz)" '{"vpn":"198.51.100.7","ziel":"192.0.2.42","netz":true,'"$lan}"
ist "$(ZIEL=192.0.2.42 TS=198.51.100.23 netz)" '{"vpn":"","ziel":"192.0.2.42","netz":true,"lan":"192.0.2.17","tailscale":"198.51.100.23"}'
ist "$(V4=0 V6=1 netz)" '{"vpn":"","ziel":"","netz":true,"lan":"","tailscale":""}'
ist "$(V4=0 netz)" '{"vpn":"","ziel":"","netz":false,"lan":"","tailscale":""}'
# the LAN IP never comes from a tunnel, and from the route that wins
tunnel='{"dst":"default","dev":"tun0"}'
ist "$(WEGE="[$tunnel]" netz | jq -r .lan)" ""
ist "$(WEGE="[$tunnel,{\"dev\":\"usb0\",\"metric\":700},{\"dev\":\"wlan0\",\"metric\":600}]" netz | jq -r .lan)" 192.0.2.17

export KOPIE=$t/kopie
kopiere() { bash "$here/leiste-netz.sh" kopieren "$1" && cat "$KOPIE"; }
ist "$(kopiere lan)" 192.0.2.17
ist "$(TS=198.51.100.23 kopiere tailscale)" 198.51.100.23
rm "$KOPIE"
if kopiere tailscale || kopiere ziel 2>/dev/null; then echo "FAIL: copied nothing" >&2; exit 1; fi
[[ ! -e $KOPIE ]]

# start, new, changed, gone: yes; the strength of a network: no
ist "$(bash "$here/leiste-vpn.sh" | wc -l)" 5
# the bar is killed: its watcher goes too, all of it
mkdir "$t/stumm"
printf '#!/bin/sh\nexec sleep 9753\n' >"$t/stumm/gdbus"
chmod +x "$t/stumm/gdbus"
PATH=$t/stumm:$PATH bash -c 'bash "$1" >/dev/null & echo $! >"$2"; wait' leiste "$here/leiste-vpn.sh" "$t/waechter" &
leiste=$!
lebt() { [[ $(ps -o stat= -p "$1") == [!Z]* ]]; }
for _ in {1..100}; do
  w=$(cat "$t/waechter" 2>/dev/null) && g=$(pgrep -P "$w") && [[ $(ps -o comm= -p "$w,$g" | sort | tr '\n' ' ') == "grep sleep " ]] && break
  sleep 0.05
done
lebt "$w"
lebt "$g"
kill -9 "$leiste"
for _ in {1..100}; do lebt "$w" || lebt "$g" || break; sleep 0.05; done
if lebt "$w" || lebt "$g"; then kill "$w" "$g"; echo "FAIL: watcher left" >&2; exit 1; fi

export XDG_RUNTIME_DIR=$t/rt
mkdir "$XDG_RUNTIME_DIR"
ruhe() { bash "$here/leiste-ruhe.sh" "$@"; }
ruhe_ist() { local s=aus; if ruhe status; then s=an; fi; ist "$s" "$1"; }
ruhe_ist aus
ruhe an; ruhe an; ruhe_ist an
ruhe aus; ruhe aus; ruhe_ist aus
ruhe toggle; ruhe_ist an
ruhe toggle; ruhe_ist aus
rc=0; ruhe quatsch 2>/dev/null || rc=$?
ist "$rc" 2

ist "$(warn)" '{"fehler":0,"platte":41,"dns":"ok"}'
ist "$(SYS="a.service b.service" USR=c.service PLATTE=92 DNS=off warn)" '{"fehler":3,"platte":92,"dns":"offen"}'
ist "$(USR=kaputt DNS=none warn)" '{"fehler":null,"platte":41,"dns":""}'
ist "$(DNS=kaputt warn)" '{"fehler":0,"platte":41,"dns":""}'

# closing from the bar: the "j" goes to arbeit with the name as one argument; a refusal is told, in stream mode without its text
stub arbeit <<'EOS'
#!/usr/bin/env bash
read -r ans; printf '%s|' "$ans" "$@" >"$RUF"
[[ -z ${NEIN:-} ]] || { echo "arbeit: keine Sitzung »$2«" >&2; exit 2; }
echo "Geschlossen: $2"
EOS
stub notify-send <<'EOS'
#!/usr/bin/env bash
printf '%s|' "$@" >"$MELDUNG"
EOS
stub waybar-stream <<'EOS'
#!/usr/bin/env bash
exit "${STREAM:-1}"
EOS
export RUF=$t/ruf MELDUNG=$t/meldung
zu() { rm -f "$MELDUNG"; bash "$here/leiste-zu.sh" "$t/stub/arbeit" "$t/stub/waybar-stream" "$1"; cat "$MELDUNG" 2>/dev/null || true; }
ist "$(zu "un'fug \$(x) y")" ""
ist "$(cat "$RUF")" "j|zu|un'fug \$(x) y|"
ist "$(NEIN=1 zu laden/kasse)" '-a|arbeit|--|Sitzung nicht geschlossen|keine Sitzung »laden/kasse«|'
for x in 0 2 127; do # on, or nobody can tell
  ist "$(NEIN=1 STREAM=$x zu laden/kasse)" '-a|arbeit|--|Sitzung nicht geschlossen|Grund: im Terminal »arbeit zu« aufrufen|'
done

echo ok
