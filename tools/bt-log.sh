#!/usr/bin/env bash
# bt-log: live Bluetooth log, one compact line per event. Sources: btmon (HCI), bluetoothd journal (BLUEZ), kernel (KERN).
#   bt-log      compact: packet headers (SEND = laptop -> controller, RECV = answer, MGMT = bluetoothd <-> kernel)
#               plus Status/Reason/Address/Name lines; "Status: Success" and scan noise (advertising, inquiry) hidden
#   bt-log -v   everything btmon prints
# Nothing is written to disk (an HCI trace holds link keys during pairing).
# $BTMON picks the btmon binary (the Nix module passes the cap_net_raw wrapper); tools/bt-log.test.sh runs this with stubs.
set -uo pipefail
verbose=0
[[ ${1:-} == -v ]] && verbose=1
color=0
[[ -t 1 || ${BT_LOG_COLOR:-} == always ]] && color=1

# fmt TAG: prefix the time and tag, filter and colour; one write per line so the three sources never mix inside a line.
fmt() {
  gawk -v tag="$1" -v verbose="$verbose" -v color="$color" '
    function c(code, s) { return color ? "\033[" code "m" s "\033[0m" : s }
    function out(s) { printf "%s %s %s\n", strftime("%H:%M:%S"), c(tagc, sprintf("%-5s", tag)), s; fflush() }
    BEGIN { tagc = tag == "HCI" ? "36" : tag == "BLUEZ" ? "34" : "35" }
    tag != "HCI" {
      if (tag == "KERN" && $0 !~ /Bluetooth|hci[0-9]/) next
      out(tolower($0) ~ /fail|error|timeout|abort|blocked|refused|host is down/ ? c("31", $0) : $0)
      next
    }
    verbose { out($0); next }
    # btmon tags lines from other processes ("bluetoothd[894]: @ MGMT ...", "btmon[12]: = Note ...").
    { sub(/^[a-z]+\[[0-9]+\]: /, "") }
    # Header lines start with a direction mark; detail lines are indented.
    /^[<>@=] / {
      held = ""; skip = 0
      if ($0 ~ /Inquiry Result|Device Found/) { skip = 1; next }
      line = $0
      # drop btmon right column (#n {0x0001} [hci0] time offset)
      sub(/ +(#[0-9]+ +)?(\{0x[0-9a-f]+\} *)?(\[hci[0-9]+\] +)?[0-9]+\.[0-9]+$/, "", line)
      sub(/ {2,}[^ ].*$/, "", line)
      dir = substr(line, 1, 1); line = substr(line, 3)
      # @ (MGMT ...) and = (Note, New Index) lines already say what they are.
      if (dir == "<") line = "SEND " line
      else if (dir == ">") line = "RECV " line
      # An LE Meta Event names its kind on the next line: hold it to drop advertising reports.
      if (line ~ /LE Meta Event/) { held = "RECV"; next }
      out(line); next
    }
    # btmon own messages (banner, "Failed to open channel: ...") are not indented: always show them.
    /^[^ ]/ { out(tolower($0) ~ /fail|denied|not permitted/ ? c("31", $0) : $0); next }
    skip { next }
    held != "" {
      if ($0 ~ /Advertising Report/) { skip = 1; held = ""; next }
      line = $0; sub(/^ +/, "", line); out(held " " line); held = ""; next
    }
    /^ +Status: Success/ { next }
    /^ +((LE |BR\/EDR )?Address|Peer address|Status|Reason|RSSI|Name[^:]*):/ {
      line = $0; sub(/^ +/, "  ", line)
      if (line ~ /Status:/) line = c("31", line)
      else if (line ~ /Reason:/) line = c("33", line)
      else line = c("90", line)
      out(line)
    }
  '
}

# Ctrl-C or closing the window ends the whole process group (btmon, journalctl, gawk); a normal end needs no kill.
trap 'trap - INT TERM HUP; kill 0' INT TERM HUP
"${BTMON:-btmon}" -P -c never 2>&1 | fmt HCI &
journalctl -f -n 0 -o cat -u bluetooth.service 2>&1 | fmt BLUEZ &
journalctl -f -n 0 -o cat -k 2>&1 | fmt KERN &
wait
