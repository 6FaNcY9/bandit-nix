#!/usr/bin/env bash
# Test for tools/leiste-*.sh with stub commands first on PATH.
# Run: tools/leiste.test.sh
set -euo pipefail
trap 'echo "FAIL at line $LINENO" >&2' ERR
here=$(cd "$(dirname "$0")" && pwd)
t=$(mktemp -d); trap 'rm -rf "$t"' EXIT

# Steered per call by env vars: V4/V6=1|0|kaputt (default route, ip fails), VPN, ZIEL, SYS/USR (failed units, "kaputt" = systemctl fails),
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
[[ $on != kaputt ]] || exit 1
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
[[ ${PLATTE:-} != kaputt ]] || exit 1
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
# ip fails: unknown is not offline, no line and the bar keeps what it had; no IPv6 at all says nothing about IPv4
ist "$(V4=kaputt V6=kaputt netz || echo "rc $?")" "rc 1"
ist "$(V4=kaputt V6=1 netz | jq -r .netz)" true
ist "$(V6=kaputt netz | jq -r .netz)" true
ist "$(V4=0 V6=kaputt netz | jq -r .netz)" false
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
ist "$(SYS="a.service" PLATTE=kaputt warn)" '{"fehler":1,"platte":null,"dns":"ok"}'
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

# the button Los: a click opens the window, the next one closes it, and so on
mkdir "$t/los"
cat >"$t/los/kitty" <<'EOS'
#!/usr/bin/env bash
printf '%s|' "$@" >>"$RUF"; echo >>"$RUF"
echo $$ >"$XDG_RUNTIME_DIR/fenster"
exec sleep 60
EOS
cat >"$t/los/hyprctl" <<'EOS'
#!/usr/bin/env bash
printf '%s|' "$@" >"$HYPR"
kill "$(cat "$XDG_RUNTIME_DIR/fenster")"
EOS
chmod +x "$t/los/"*
export HYPR=$t/hypr
los() { PATH=$t/los:$PATH bash "$here/leiste-los.sh" /x/los 2>/dev/null; }
rm -f "$RUF"
for n in 1 2; do
  rm -f "$XDG_RUNTIME_DIR/fenster" "$HYPR"
  los & fenster=$!
  for _ in {1..100}; do [[ -s $XDG_RUNTIME_DIR/fenster ]] && break; sleep 0.05; done
  los
  wait "$fenster" || true
  ist "$(cat "$HYPR")" 'dispatch|hl.dsp.window.close({ window = "class:^(los)$" })|'
  ist "$(wc -l <"$RUF")" "$n"
done
ist "$(tail -n 1 "$RUF")" "--class|los|--title|Los|-o|remember_window_size=no|-o|initial_window_width=130c|-o|initial_window_height=36c|/x/los|"

# work: hyprctl, tmux, ps, ss and pgrep are stand-ins, git is the real one in an invented folder
mkdir -p "$t/arbeit"
cp "$t/stub/"* "$t/arbeit/"
astub() { cat >"$t/arbeit/$1"; chmod +x "$t/arbeit/$1"; }
astub hyprctl <<'EOS'
#!/usr/bin/env bash
[[ $* == "activewindow -j" ]] && printf '{"class":"%s","pid":70,"title":"%s"}' "${KLASSE:-kitty}" "${TITEL:-zsh}"
EOS
astub tmux <<'EOS'
#!/usr/bin/env bash
case "$*" in
has-session*"=laden/kasse") exit 0 ;;
display-message*"=laden/kasse:"*) echo "$DORT" ;;
*) exit 1 ;;
esac
EOS
astub pgrep <<'EOS'
#!/usr/bin/env bash
[[ $* == "-o -P 70" ]] && echo "$HIER"
EOS
astub ps <<'EOS'
#!/usr/bin/env bash
if [[ $* == *tpgid* ]]; then echo " $HIER"; else printf '%s\n' "${PROZESSE:-1 ? 9 init init}"; fi
EOS
astub ss <<'EOS'
#!/usr/bin/env bash
printf '%s\n' "${LAUSCHER:-}"
EOS
arbeit() { HOME=$t/heim PATH=$t/arbeit:$PATH bash "$here/leiste-arbeit.sh"; }
g() { git -c user.name=x -c user.email=x -c commit.gpgsign=false -C "$1" "${@:2}" >/dev/null 2>&1; }
repo() { mkdir -p "$1" && g "$1" init -b "$2" && echo a >"$1/a" && g "$1" add a && g "$1" commit -m a; }
(cd "$t" && exec sleep 60) & # a program whose folder is no repository
HIER=$!
export HIER DORT=$t/heim/src/laden
repo "$DORT" kasse
ist "$(TITEL=laden/kasse arbeit | jq -c .git)" "{\"ordner\":\"$DORT\",\"zweig\":\"kasse\",\"geaendert\":0,\"vor\":0,\"nach\":0}"
echo b >"$DORT/b"; echo c >"$DORT/a"
ist "$(TITEL=laden/kasse arbeit | jq -c .git.geaendert)" 2
g "$DORT" clone -b kasse . "$t/heim/src/klon"
echo d >"$t/heim/src/klon/d"; g "$t/heim/src/klon" add d; g "$t/heim/src/klon" commit -m d
ist "$(DORT=$t/heim/src/klon TITEL=laden/kasse arbeit | jq -c '[.git.vor, .git.nach]')" "[1,0]"
(cd "$DORT" && exec sleep 60) &
vorn=$!
sleep 0.2
ist "$(HIER=$vorn arbeit | jq -r .git.zweig)" kasse # without tmux: the folder of the program in front
ist "$(HIER=$vorn KLASSE=firefox arbeit | jq -c .git)" null
ist "$(arbeit | jq -c .git)" null
kill "$vorn" "$HIER"
# an engagement stays unread
for x in src/sec/live/a pentest pentest/b; do
  repo "$t/heim/$x" geheim
  ist "$(DORT=$t/heim/$x TITEL=laden/kasse arbeit | jq -c .git)" null
done
repo "$t/heim/src/sec" labor
echo geheim >"$t/heim/src/sec/live/notiz"; echo b >"$t/heim/src/sec/b"
g "$t/heim/src/sec" add -f live/notiz # also what is tracked there
ist "$(DORT=$t/heim/src/sec TITEL=laden/kasse arbeit | jq -c '[.git.zweig, .git.geaendert]')" '["labor",1]'
ln -s "$t/heim/pentest/b" "$t/heim/src/link"
ist "$(DORT=$t/heim/src/link TITEL=laden/kasse arbeit | jq -c .git)" null
mv "$t/heim/pentest" "$t/heim/anderswo"; ln -s "$t/heim/anderswo" "$t/heim/pentest"
ist "$(DORT=$t/heim/anderswo/b TITEL=laden/kasse arbeit | jq -c .git)" null
repo "$t/heim/pentestlab" frei
ist "$(DORT=$t/heim/pentestlab TITEL=laden/kasse arbeit | jq -r .git.zweig)" frei
ist "$(KLASSE=firefox arbeit)" '{"git":null,"ports":[],"bau":null}'
ist "$(KLASSE=firefox PROZESSE='15 pts/5 7 nix nix flake check' arbeit | jq .bau)" 7
P=$'10 pts/1 50 python3 python3 -m x\n11 pts/2 9 nc nc -l\n12 ? 900 kdeconnectd kdeconnectd\n13 pts/3 80 claude claude\n14 pts/4 7 node node dev'
P+=$'\n15 pts/5 125 nix nix build .#x\n16 pts/5 600 nix nix-shell -p x\n17 ? 30 make make -j4'
P+=$'\n18 pts/6 40 2.1.358 /opt/bin/claude bg-pty-host\n19 pts/6 9 2.1.358 /x/claude/versions/2.1.358 --agent claude' # Claude can be named after its version
S=$'tcp LISTEN 0 5 127.0.0.1:3000 *:* users:(("node",pid=14,fd=3))\ntcp LISTEN 0 5 *:8000 *:* users:(("python3",pid=10,fd=3))'
S+=$'\ntcp LISTEN 0 1 *:4444 *:* users:(("nc",pid=11,fd=3))\ntcp LISTEN 0 1 [::1]:4444 *:* users:(("nc",pid=11,fd=4))\ntcp LISTEN 0 1 *:1716 *:* users:(("kdeconnectd",pid=12,fd=4))'
S+=$'\ntcp LISTEN 0 1 127.0.0.1:9 *:* users:(("claude",pid=13,fd=4))\ntcp LISTEN 0 1 127.0.0.1:35493 *:* users:(("2.1.358",pid=18,fd=4))\ntcp LISTEN 0 1 127.0.0.1:45665 *:* users:(("2.1.358",pid=19,fd=4))\ntcp LISTEN 0 128 *:22 *:*'
ist "$(KLASSE=firefox PROZESSE=$P LAUSCHER=$S arbeit)" \
  '{"git":null,"ports":[{"port":4444,"offen":true},{"port":8000,"offen":true},{"port":3000,"offen":false}],"bau":125}'

echo ok
