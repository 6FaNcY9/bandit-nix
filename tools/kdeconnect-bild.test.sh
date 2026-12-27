#!/usr/bin/env bash
# Test for tools/kdeconnect-bild.sh with a stub wl-copy.
# Run: tools/kdeconnect-bild.test.sh
set -euo pipefail
trap 'echo "FAIL at line $LINENO" >&2' ERR
here=$(cd "$(dirname "$0")" && pwd)
t=$(mktemp -d)
d=$(mktemp -d /tmp/kdeconnect.daemon-XXXXXX) # the folder name KDE Connect uses, the script looks at it
trap 'rm -rf "$t" "$d"' EXIT
export XDG_RUNTIME_DIR=$t/run LOG=$t/log
mkdir "$t/bin" "$t/run"
printf '#!/usr/bin/env bash\necho "$* $(cat)" >>"$LOG"\n' >"$t/bin/wl-copy"
chmod +x "$t/bin/wl-copy"
export PATH=$t/bin:$PATH
die() { echo "FAIL: $*" >&2; exit 1; }
n=0
kommt() { # kommt CONTENT: KDE Connect receives this image, each time as a new file
  n=$((n + 1))
  printf '%s' "$1" >"$d/$n.PNG"
  printf 'file://%s\r\n' "$d/$n.PNG" | bash "$here/kdeconnect-bild.sh"
}
kopien() { # the images offered since the last look
  [[ ! -f $LOG ]] || paste -sd'|' "$LOG"
  rm -f "$LOG"
}
spaeter() { find "$XDG_RUNTIME_DIR" -type f -exec touch -d "$1 seconds ago" {} +; }

kommt A
[[ $(kopien) == "--type image/png A" ]] || die "a received image is not offered"

# the loop of 2026-12-27: the other device sends the same image back every 3 s. Longer than 30 s in all, it must not start again
for _ in {1..20}; do spaeter 3; kommt A; done
[[ -z $(kopien) ]] || die "the same image again and again"

# two images taking turns, as at its end
kommt B; kommt A; kommt B; kommt A
[[ $(kopien) == "--type image/png B" ]] || die "two images in turns"

# copied once more on purpose, later
spaeter 31; kommt A
[[ $(kopien) == "--type image/png A" ]] || die "the same image after a while"

# anything else in the clipboard is not touched
printf 'file:///home/x/a.png\n' | bash "$here/kdeconnect-bild.sh"
printf 'file:///tmp/kdeconnect.daemon-weg/fehlt.png\n' | bash "$here/kdeconnect-bild.sh"
printf 'file://%s\n' "$d/a.pdf" | bash "$here/kdeconnect-bild.sh"
printf '' | bash "$here/kdeconnect-bild.sh"
[[ -z $(kopien) ]] || die "touched something else"
echo "kdeconnect-bild: ok"
