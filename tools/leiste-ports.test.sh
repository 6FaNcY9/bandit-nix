#!/usr/bin/env bash
# Test for tools/leiste-ports.py with an invented /proc and stubs for ss, ip, systemctl and tailscale. Run: tools/leiste-ports.test.sh
# Its folder stays in the temp folder: nothing is deleted here.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
t=$(realpath "$(mktemp -d)")
export HOME=$t/heim LEISTE_PROC=$t/proc LEISTE_PORTS_PAUSE=0.3 T=$t PATH=$t/stub:$PATH
mkdir -p "$t/stub" "$t/proc" "$HOME/.claude/sessions" "$HOME/src/laden/.git" "$HOME/src/laden/web" "$HOME/src/sec/live/ziel" "$HOME/ohne"
ln -s "$HOME/src/sec/live" "$HOME/abkuerzung"
ist() { [[ $1 == "$2" ]] || { echo "FAIL at line ${BASH_LINENO[0]}: $1, expected $2" >&2; exit 1; }; }
stub() { { echo "#!$BASH"; cat; } >"$t/stub/$1"; chmod +x "$t/stub/$1"; }

echo 'btime 1000' >"$t/proc/stat"
takt=$(python3 -c 'import os; print(os.sysconf("SC_CLK_TCK"))')
prozess() { # prozess PID COMM TTY FOLDER ARGV...
  local p=$t/proc/$1
  mkdir -p "$p"
  echo "$1 ($2) S 1 1 1 $3 1 0 0 0 0 0 0 0 0 0 0 0 1 0 $((takt * 50)) 0" >"$p/stat"
  ln -s "$4" "$p/cwd"
  printf '%s\0' "${@:5}" >"$p/cmdline"
}
prozess 10 node 34816 "$HOME/src/laden/web" /nix/store/x/bin/node server.js
prozess 11 python3 0 "$HOME" python3 -m http.server
prozess 12 2.1.358 34816 "$HOME/src/laden" /x/claude/versions/2.1.358 --agent claude
prozess 13 claude 0 "$HOME" claude bg-pty-host
prozess 14 horcher 34816 "$HOME/abkuerzung/ziel" horcher -l 4444
mkfifo "$t/proc/14/falle" && ln -sf falle "$t/proc/14/cmdline" # reading it would hang, and `timeout` below would tell
prozess 15 .kdeconnectd-wr 0 / /nix/store/x/bin/.kdeconnectd-wrapped
prozess 16 dsh-tui 34816 "$HOME" /x/bin/node host-entry.js
prozess 17 leser 34816 "$HOME/ohne" leser laden
prozess 18 2.1.358 34816 "$HOME" "claude bg-spare --bg-spare" /tmp/x.sock # it writes its new name into the first argument
prozess 19 .uebersetzer-wr 0 "$HOME" /nix/store/x/bin/python3.14 /nix/store/x/bin/.uebersetzer-wrapped
prozess 700 sshd 0 / sshd
echo '{"name":"laden/kasse","cwd":"/x"}' >"$HOME/.claude/sessions/12.json"
echo '{"name":"0bb44758","sessionId":"0bb44758-1-2","cwd":"/x/garten"}' >"$HOME/.claude/sessions/18.json"

E='cgroup:/user.slice/user-1.slice/user@1.service/app.slice'
UID_=$(id -u)
cat >"$t/lauscher" <<EOS
LISTEN 0 5 127.0.0.1:3000 0.0.0.0:* users:(("node",pid=10,fd=3)) uid:$UID_ ino:1 sk:a1 $E/tmux-spawn-1.scope <-> x
LISTEN 0 5 [::1]:3000 [::]:* users:(("node",pid=10,fd=4)) uid:$UID_ ino:2 sk:a2 $E/tmux-spawn-1.scope <-> x
LISTEN 0 5 *:8899 *:* users:(("python3",pid=11,fd=3)) uid:$UID_ ino:3 sk:a3 $E/suche\\x2dweb.service <-> x
LISTEN 0 5 127.0.0.1:35001 0.0.0.0:* users:(("2.1.358",pid=12,fd=3)) uid:$UID_ ino:4 sk:a4 $E/tmux-spawn-1.scope <-> x
LISTEN 0 5 127.0.0.1:35002 0.0.0.0:* users:(("claude",pid=13,fd=3)) uid:$UID_ ino:5 sk:a5 $E/tmux-spawn-1.scope <-> x
LISTEN 0 5 0.0.0.0:4444 0.0.0.0:* users:(("horcher",pid=14,fd=3)) uid:$UID_ ino:6 sk:a6 $E/tmux-spawn-1.scope <-> x
LISTEN 0 5 127.0.0.1:41197 0.0.0.0:* users:(("dsh-tui",pid=16,fd=3)) uid:$UID_ ino:7 sk:a7 $E/tmux-spawn-1.scope <-> x
LISTEN 0 5 127.0.0.1:35003 0.0.0.0:* users:(("2.1.358",pid=18,fd=3)) uid:$UID_ ino:11 sk:b1 $E/tmux-spawn-1.scope <-> x
LISTEN 0 5 127.0.0.1:4100 0.0.0.0:* users:((".uebersetzer-wr",pid=19,fd=3)) uid:$UID_ ino:12 sk:b2 $E/tolk.service <-> x
LISTEN 0 5 100.64.0.1%tailscale0:22 0.0.0.0:* ino:8 sk:a8 cgroup:/system.slice/sshd.service <-> x
LISTEN 0 5 192.168.122.1:53 0.0.0.0:* ino:9 sk:a9 cgroup:/system.slice/libvirtd.service <-> x
EOS
cat >"$t/udp" <<EOS
UNCONN 0 0 0.0.0.0%virbr0:67 0.0.0.0:* ino:20 sk:b1 cgroup:/system.slice/libvirtd.service <-> x
UNCONN 0 0 *:1716 *:* users:((".kdeconnectd-wr",pid=15,fd=3)) uid:$UID_ ino:21 sk:b2 $E/kdeconnect.service <-> x
EOS
# 3000: a program here, open the whole time; 22: a device in the tailnet; 4444: of an engagement
cat >"$t/offen.1" <<EOS
ESTAB 0 0 127.0.0.1:3000 127.0.0.1:50000 users:(("node",pid=10,fd=9)) uid:$UID_ ino:30 sk:c1 $E/x.scope <-> x cubic bytes_sent:1000 bytes_acked:1000 bytes_received:100 segs_out:1
ESTAB 0 0 127.0.0.1:50000 127.0.0.1:3000 users:(("leser",pid=17,fd=9)) uid:$UID_ ino:31 sk:c2 $E/x.scope <-> x cubic bytes_sent:100 bytes_received:1000
ESTAB 0 0 100.64.0.1:22 100.64.0.2:40000 ino:32 sk:c3 cgroup:/system.slice/sshd.service <-> x cubic bytes_sent:7 bytes_received:5
ESTAB 0 0 [::ffff:192.0.2.1]:4444 [::ffff:192.0.2.9]:40001 users:(("horcher",pid=14,fd=4)) uid:$UID_ ino:33 sk:c4 $E/x.scope <-> x cubic bytes_sent:3 bytes_received:4
TIME-WAIT 0 0 127.0.0.1:3000 127.0.0.1:50009 timer:(timewait,59sec,0) ino:0 sk:c9
EOS
sed 's/bytes_received:100 /bytes_received:3100 /' "$t/offen.1" | grep -v ' sk:c3 ' >"$t/offen.2"
stub ss <<'EOS'
case "$*" in
-E*)
  sleep 0.15 # after the first look: c3 ends with its last count, c5 was never seen open
  echo 'UNCONN 0 0 100.64.0.1:22 100.64.0.2:40000 ino:0 sk:c3 cubic bytes_sent:70 bytes_received:50'
  echo 'UNCONN 0 0 127.0.0.1:3000 127.0.0.1:50001 ino:0 sk:c5 cubic bytes_sent:20000 bytes_received:6'
  echo 'UNCONN 0 0 127.0.0.1:3000 0.0.0.0:* ino:0 sk:c6 cubic'
  exec sleep 5
  ;;
-HOu*) cat "$T/udp" ;;
*)
  [[ ! -e $T/kaputt ]] || exit 1
  n=$(($(cat "$T/n" 2>/dev/null || echo 0) + 1)); echo "$n" >"$T/n"
  cat "$T/lauscher" "$T/offen.$((n > 1 ? 2 : 1))"
  ;;
esac
EOS
stub ip <<'EOS'
echo '[{"ifname":"lo","addr_info":[{"local":"127.0.0.1","prefixlen":8}]},{"ifname":"wlan0","addr_info":[{"local":"192.0.2.1","prefixlen":24}]},
  {"ifname":"tailscale0","addr_info":[{"local":"100.64.0.1","prefixlen":32}]},{"ifname":"virbr0","addr_info":[{"local":"192.168.122.1","prefixlen":24}]}]'
EOS
stub systemctl <<'EOS'
printf 'Id=libvirtd.service\nMainPID=0\n\nId=sshd.service\nMainPID=700\n'
EOS
stub tailscale <<'EOS'
echo '{"Peer":{"k":{"HostName":"labor","TailscaleIPs":["100.64.0.2"]}}}'
EOS

LEISTE_PORTS_TAKTE=2 timeout 10 python3 "$here/leiste-ports.py" >"$t/aus"
eins() { sed -n 1p "$t/aus" | jq -c "$1"; }
zwei() { sed -n 2p "$t/aus" | jq -c "$1"; }
p() { echo ".ports[] | select(.port == $1) | $2"; }

ist "$(eins '[.fehler, .ohneEreignisse, (.ports | length)]')" '["",false,12]'
ist "$(eins "$(p 3000 '[.gruppe, .name, .programm, .pid, .pidArt, .reichweite, .kopie, .seit, .ordner, .befehl]')")" \
  '["hand","laden","node",10,"socket","laptop","127.0.0.1:3000",1050,"~/src/laden/web","node server.js"]'
ist "$(eins "$(p 3000 '[.adressen[].adresse]')")" '["127.0.0.1","::1"]' # one row for both
ist "$(eins "$(p 8899 '[.gruppe, .name, .einheit, .ebene, .reichweite, .kopie]')")" '["dienst","suche-web","suche-web.service","user","alle","192.0.2.1:8899"]'
ist "$(eins "$(p 35001 '[.gruppe, .name, .programm, .comm]')")" '["sitzung","laden/kasse","claude","2.1.358"]'
ist "$(eins "$(p 35002 '[.gruppe, .name]')")" '["sitzung","Claude ohne Sitzung"]'
ist "$(eins "$(p 35003 '[.gruppe, .name, .programm, .befehl]')")" '["sitzung","garten","claude","claude bg-spare --bg-spare /tmp/x.sock"]'
ist "$(eins "$(p 4100 '[.name, .programm]')")" '["tolk","uebersetzer"]'
ist "$(eins "$(p 41197 '[.gruppe, .name]')")" '["hand","dsh-tui"]'
ist "$(eins "$(p 22 '[.gruppe, .name, .programm, .pid, .pidArt, .reichweite]')")" '["system","sshd","sshd",700,"dienst","tailscale"]'
ist "$(eins "$(p 53 '[.name, .programm, .pid, .pidArt, .reichweite]')")" '["libvirtd","",null,null,"vm"]'
# an engagement: only what ss says, not even who is connected
ist "$(zwei "$(p 4444 '[.gruppe, .name, .programm, .ordner, .befehl, .privat, .mit, .verbindungen, .summeRein]')")" '["hand","Einsatz","horcher","","",true,[],1,4]'
# UDP has no numbers
ist "$(zwei "$(p 1716 '[.name, .programm, .rein, .raus, .summeRein, .summeRaus, .verbindungen, .mit]')")" '["kdeconnect","kdeconnectd",null,null,null,null,null,[]]'
ist "$(zwei "$(p 67 '[.reichweite, .kopie]')")" '["vm","192.168.122.1:67"]'

# traffic: sums from the open connections, then the ended ones with their last count
ist "$(eins "$(p 3000 '[.rein, .raus, .summeRein, .summeRaus, .verbindungen]')")" '[null,null,100,1000,1]'
ist "$(zwei "$(p 3000 '[.summeRein, .summeRaus, .verbindungen]')")" '[3106,21000,1]'
ist "$(zwei "$(p 3000 '[.mit[] | [.wer, .art, .n, .summeRein]]')")" '[["leser","laptop",1,3100],["","laptop",0,6]]'
ist "$(zwei "$(p 22 '[.summeRein, .summeRaus, .verbindungen, .mit]')")" '[50,70,0,[{"wer":"labor","adresse":"100.64.0.2","art":"tailscale","n":0,"summeRein":50,"summeRaus":70}]]'
ist "$(jq -s '(.[1].um - .[0].um) as $s | (.[1].ports[] | select(.port == 3000) | .rein) * $s | . > 2000 and . < 4500' "$t/aus")" true # 3006 bytes; `um` has one digit

# ss fails: it says so and goes on
touch "$t/kaputt"
ist "$(LEISTE_PORTS_TAKTE=1 timeout 10 python3 "$here/leiste-ports.py" | jq -c '[.fehler, .ports]')" '["ss",[]]'
echo ok
