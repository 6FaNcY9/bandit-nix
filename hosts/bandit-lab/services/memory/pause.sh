# memory-pause: root helper of tools/gedaechtnis. While the flag file exists the store `memory` stays stopped and
# svc:memory is not advertised here; when the flag is gone both come back. Started by memory-pause.path, also after a
# reboot with the flag present. It only tests that the flag exists and never reads its content.
# usage: pause.sh FLAG ADVERTISE     ADVERTISE = script that advertises svc:memory again (tailnet-https.nix)
set -uo pipefail
flag=$1 advertise=$2
ready=${MEMORY_PAUSE_READY:-/run/memory-pause/ready}
units=(memory-web.service memory-summarise.service memory-mirror.service memory-index.service memory.service)

cleared() {
  local status
  status=$(timeout 30 tailscale serve status --json) || return 1
  [[ $status != *'"svc:memory"'* ]]
}
advertised() {
  local status
  status=$(timeout 30 tailscale serve status --json) && [[ $status == *'"svc:memory"'* ]]
}
stopped() {
  local unit state
  for unit in "${units[@]}"; do
    state=$(systemctl show -p ActiveState --value "$unit") || return 1
    # failed counts as stopped: a container that exits non-zero on SIGTERM ends there
    [[ $state == inactive || $state == failed ]] || return 1
  done
}

# Exiting while the flag exists would make the path unit start this again at once: errors are retried in here.
while [ -e "$flag" ]; do
  if [ ! -e "$ready" ]; then
    timeout 30 tailscale serve clear svc:memory
    sleep "${MEMORY_PAUSE_DRAIN:-5}"
    systemctl --no-ask-password stop "${units[@]}"
    if cleared && stopped; then
      echo "memory is paused"
      (umask 022 && : >"$ready")
    else
      echo "WARNING: memory is not fully paused yet, trying again" >&2
    fi
  fi
  sleep "${MEMORY_PAUSE_POLL:-2}"
done

rm -f "$ready"
systemctl --no-ask-password start memory.service memory-web.service
until "$advertise"; advertised; do
  # the path unit starts this again for a new pause
  [ ! -e "$flag" ] || exit 0
  echo "WARNING: svc:memory is not advertised yet, trying again" >&2
  sleep "${MEMORY_PAUSE_RETRY:-10}"
done
echo "memory is back"
