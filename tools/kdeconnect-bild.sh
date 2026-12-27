#!/usr/bin/env bash
# kdeconnect-bild: run by wl-paste --watch for each file URL in the clipboard, the URL on stdin (user/desktop/kdeconnect.nix).
# A received clipboard image lands as a file URL pointing into /tmp/kdeconnect.daemon-*/. Offer it again as image/png, so
# Ctrl+V pastes the picture and cliphist stores it. KDE Connect then sends it back to the other device, which should keep it (slayerpc: bild-umwandler.ps1).
# When that one returns it too, it went round every 3 s and filled /tmp (2026-12-27: 136 times). So the same image is offered
# once; again only after 30 s in which it did not come.
set -euo pipefail

url=$(head -n1 | tr -d '\r')
case $url in
file:///tmp/kdeconnect.daemon-*/*.png | file:///tmp/kdeconnect.daemon-*/*.PNG) ;;
*) exit 0 ;;
esac
f=${url#file://}
[[ -f $f ]] || exit 0
summe=$(md5sum <"$f")
marke=$XDG_RUNTIME_DIR/kdeconnect-bild-${summe%% *}
zuletzt=$(stat -c %Y "$marke" 2>/dev/null) || zuletzt=0
touch "$marke"
(($(date +%s) - zuletzt >= 30)) || exit 0
exec wl-copy --type image/png <"$f"
