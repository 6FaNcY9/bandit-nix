#!/usr/bin/env bash
# Do not disturb of the desktop bar: the flag file bar-ruhe in $XDG_RUNTIME_DIR, on while it exists. The bar watches it.
# With mako as the notification service this is unused (makoctl mode -t dnd).
set -euo pipefail
datei=${XDG_RUNTIME_DIR:?}/bar-ruhe

case ${1:-} in
  status) [[ -e $datei ]] ;;
  an) : >"$datei" ;;
  aus) rm -f "$datei" ;;
  toggle) if [[ -e $datei ]]; then rm -f "$datei"; else : >"$datei"; fi ;;
  *) echo "usage: leiste-ruhe status | an | aus | toggle" >&2; exit 2 ;;
esac
