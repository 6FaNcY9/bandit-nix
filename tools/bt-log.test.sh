#!/usr/bin/env bash
# Test for tools/bt-log.sh with stub btmon/journalctl first on PATH (fixture lines in, tagged lines out).
# Run: tools/bt-log.test.sh (needs gawk on PATH)
set -euo pipefail
trap 'echo "FAIL at line $LINENO" >&2' ERR
here=$(cd "$(dirname "$0")" && pwd)
t=$(mktemp -d)
trap 'rm -rf "$t"' EXIT
mkdir "$t/stub"

cat >"$t/stub/btmon" <<'EOF'
#!/usr/bin/env bash
[[ $* == "-P -c never" ]] || { echo "btmon args: $*"; exit 1; }
cat <<'X'
Bluetooth monitor ver 5.87
= New Index: 00:00:00:00:00:00 (Primary,USB,hci0)               [hci0] 0.677433
btmon[3335484]: = Note: Bluetooth subsystem version 2.22               0.762317
bluetoothd[894]: @ MGMT Command: Add Device (0x0033) plen 8 {0x0001} [hci0] 25.959592
        LE Address: DC:2C:26:EA:35:8F (OUI DC-2C-26)
        Address type: 0x07
        Action: Auto-connect remotely (0x02)
@ MGMT Event: Command Complete (0x0001) plen 10               {0x0001} [hci0] 25.959600
        Add Device (0x0033) plen 7
        Status: Success (0x00)
< HCI Command: Create Connection (0x01|0x0005) plen 13         #1 [hci0] 12.000001
        Address: DC:2C:26:EA:35:8F (OUI DC-2C-26)
        Packet type: 0xcc18
> HCI Event: LE Meta Event (0x3e) plen 43                      #2 [hci0] 12.100000
      LE Extended Advertising Report (0x0d)
        Address: 11:22:33:44:55:66 (Resolvable)
        RSSI: -71 dBm (0xb9)
> HCI Event: Extended Inquiry Result (0x2f) plen 255           #3 [hci0] 12.200000
        Address: 22:22:33:44:55:66 (OUI 22-22-33)
        RSSI: -88 dBm (0xa8)
> HCI Event: LE Meta Event (0x3e) plen 19                      #4 [hci0] 12.300000
      LE Connection Complete (0x01)
        Status: Success (0x00)
> HCI Event: Connect Complete (0x03) plen 11                   #5 [hci0] 17.000000
        Status: Page Timeout (0x04)
        Address: DC:2C:26:EA:35:8F (OUI DC-2C-26)
X
EOF
cat >"$t/stub/journalctl" <<'EOF'
#!/usr/bin/env bash
case "$*" in
*"-u bluetooth.service"*) echo 'src/profile.c:ext_connect() Hands-Free Voice gateway replied with an error: Host is down (112)'
  echo 'Battery Provider Manager created' ;;
*" -k"*) echo 'usb 1-4: new high-speed USB device number 9'
  echo 'Bluetooth: hci0: HCI Enhanced Setup Synchronous Connection command is advertised, but not supported' ;;
*) echo "journalctl args: $*"; exit 1 ;;
esac
EOF
chmod +x "$t/stub/"*

run() { PATH="$t/stub:$PATH" bash "$here/bt-log.sh" "$@" | sed -E 's/^[0-9]{2}:[0-9]{2}:[0-9]{2} //' | sort; }

# Compact: headers become SEND/RECV/NOTE without btmon's right column, scan noise is gone, kernel lines filtered.
run >"$t/out"
cat >"$t/want" <<'EOF'
BLUEZ Battery Provider Manager created
BLUEZ src/profile.c:ext_connect() Hands-Free Voice gateway replied with an error: Host is down (112)
HCI     Address: DC:2C:26:EA:35:8F (OUI DC-2C-26)
HCI     Address: DC:2C:26:EA:35:8F (OUI DC-2C-26)
HCI     LE Address: DC:2C:26:EA:35:8F (OUI DC-2C-26)
HCI     Status: Page Timeout (0x04)
HCI   Bluetooth monitor ver 5.87
HCI   MGMT Command: Add Device (0x0033) plen 8
HCI   MGMT Event: Command Complete (0x0001) plen 10
HCI   New Index: 00:00:00:00:00:00 (Primary,USB,hci0)
HCI   Note: Bluetooth subsystem version 2.22
HCI   RECV HCI Event: Connect Complete (0x03) plen 11
HCI   RECV LE Connection Complete (0x01)
HCI   SEND HCI Command: Create Connection (0x01|0x0005) plen 13
KERN  Bluetooth: hci0: HCI Enhanced Setup Synchronous Connection command is advertised, but not supported
EOF
diff -u <(sort "$t/want") "$t/out"

# Order inside the HCI stream is kept: the held LE Meta event (named by its sub-event) comes before the next header.
PATH="$t/stub:$PATH" bash "$here/bt-log.sh" | grep -A1 'LE Connection Complete' | tail -1 | grep -q 'RECV HCI Event: Connect Complete'

# -v shows every btmon line (26 lines) unchanged.
[[ $(run -v | grep -c '^HCI ') == 26 ]]
run -v | grep -q 'HCI   > HCI Event: LE Meta Event (0x3e) plen 43                      #2 \[hci0\] 12.100000'

# Colour: a failed Status and an error journal line are red; a Success line is not shown at all.
BT_LOG_COLOR=always PATH="$t/stub:$PATH" bash "$here/bt-log.sh" >"$t/col"
grep -q $'\033\[31m  Status: Page Timeout' "$t/col"
grep -q $'\033\[31msrc/profile.c' "$t/col"
grep -q 'Status: Success' "$t/col" && exit 1

# No btmon write option, so nothing lands on disk.
grep -qE 'btmon[^|]*-w' "$here/bt-log.sh" && exit 1
echo ok
