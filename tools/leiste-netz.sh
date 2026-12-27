#!/usr/bin/env bash
# Data for the desktop bar (modules/user/desktop/leiste), one JSON line: VPN IP and pt target, LAN and Tailscale IP (all
# raw, the bar hides them in stream mode) and whether a default route exists. `kopieren lan|tailscale` puts one on the clipboard.
set -euo pipefail

adresse() { timeout 2 ip -4 -j addr show dev "$1" scope global 2>/dev/null | jq -r '[.[].addr_info[]?.local][0] // empty' 2>/dev/null || true; }
lan() { # the address of the device with the default route, never that of a tunnel
  local dev
  dev=$(timeout 2 ip -4 -j route show default 2>/dev/null |
    jq -r '[.[] | select((.dev // "") | test("^(tun|tap|wg|ppp|tailscale)") | not)] | sort_by(.metric // 0)[0].dev // empty' 2>/dev/null || true)
  if [[ -n $dev ]]; then adresse "$dev"; fi
}

if [[ ${1:-} == kopieren ]]; then
  case ${2:-} in
    lan) wert=$(lan) ;;
    tailscale) wert=$(adresse tailscale0) ;;
    *) echo "usage: leiste-netz [kopieren lan|tailscale]" >&2; exit 2 ;;
  esac
  [[ -n $wert ]] || exit 1
  printf '%s' "$wert" | wl-copy
  exit 0
fi

{ IFS= read -r vpn || true; IFS= read -r ziel || true; } < <(timeout 2 waybar-target get 2>/dev/null)
netz=false
for v in -4 -6; do
  if wege=$(timeout 2 ip "$v" -j route show default 2>/dev/null); then
    if jq -e 'length > 0' >/dev/null 2>&1 <<<"$wege"; then netz=true; fi
  elif [[ $v == -4 ]]; then netz=unbekannt; fi
done
[[ $netz != unbekannt ]] || exit 1 # no line: the bar keeps what it had instead of saying "Netz weg"
jq -cn --arg vpn "${vpn:-}" --arg ziel "${ziel:-}" --argjson netz "$netz" --arg lan "$(lan)" --arg tailscale "$(adresse tailscale0)" \
  '{vpn: $vpn, ziel: $ziel, netz: $netz, lan: $lan, tailscale: $tailscale}'
