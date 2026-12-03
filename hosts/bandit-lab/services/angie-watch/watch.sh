# angie-watch: runs every minute on bandit-lab. When Angie's Mac (tag:angie,
# host angie-mac) comes online in the tailnet, it
#   1. runs queued tasks from $STATE_DIR/aufgaben/*.sh on the Mac (moved to erledigt/ or fehlgeschlagen/),
#   2. runs the read-only health check ($CHECK_SCRIPT) on the Mac,
# and sends ntfy only when a task ran or the check found a PROBLEM.
# A Mac that stays online is re-checked once every RECHECK_SECONDS.
NTFY_URL=${NTFY_URL:-http://127.0.0.1:2586}
NTFY_TOPIC=${NTFY_TOPIC:-mcbots}
STATE_DIR=${STATE_DIR:-/var/lib/angie-watch}
MAC_HOST=${MAC_HOST:-angie-mac}
MAC_USER=${MAC_USER:-andjin00}
RECHECK_SECONDS=${RECHECK_SECONDS:-86400}
KEY="$STATE_DIR/id_ed25519"
TASKS="$STATE_DIR/aufgaben"
DONE="$STATE_DIR/erledigt"
FAILED="$STATE_DIR/fehlgeschlagen"

send() {
  "${CURL:-curl}" -fsS -H "Authorization: Bearer ${NTFY_TOKEN:-}" -H "Title: $1" \
    --data-raw "$2" "$NTFY_URL/$NTFY_TOPIC" >/dev/null || echo "angie-watch: ntfy POST failed" >&2
}

mkdir -p "$TASKS" "$DONE" "$FAILED"
if [ ! -f "$KEY" ]; then
  ssh-keygen -q -t ed25519 -N "" -C "angie-watch@bandit-lab" -f "$KEY"
  chmod 0644 "$KEY.pub"
  echo "angie-watch: new key, add to the Mac: $(cat "$KEY.pub")" >&2
fi

# Online state and tailnet IP from tailscaled (read-only status call).
peer=$("${TAILSCALE:-tailscale}" status --json 2>/dev/null |
  jq -c --arg h "$MAC_HOST" '[.Peer[]? | select(.HostName == $h)][0] // empty') || peer=""
online=$(printf '%s' "$peer" | jq -r '.Online // false' 2>/dev/null || true)
online=${online:-false}
ip=$(printf '%s' "$peer" | jq -r '.TailscaleIPs[0] // empty' 2>/dev/null || true)

was=$(cat "$STATE_DIR/online" 2>/dev/null || echo false)
echo "$online" > "$STATE_DIR/online"
if [ "$online" != true ] || [ -z "$ip" ]; then exit 0; fi

now=$(date +%s)
last=$(cat "$STATE_DIR/last-check" 2>/dev/null || echo 0)
if [ "$was" = true ] && [ $((now - last)) -lt "$RECHECK_SECONDS" ] && [ -z "$(ls -A "$TASKS")" ]; then
  exit 0
fi

mac() {
  "${SSH:-ssh}" -i "$KEY" -o BatchMode=yes -o ConnectTimeout=10 \
    -o StrictHostKeyChecking=accept-new -o UserKnownHostsFile="$STATE_DIR/known_hosts" \
    "$MAC_USER@$ip" sh -s
}

# Mac just woke up: give Wi-Fi and Tailscale a moment.
if [ "$was" != true ]; then sleep "${WAKE_DELAY:-20}"; fi

if ! echo true | mac >/dev/null 2>&1; then
  echo "angie-watch: ssh to $ip failed, next run tries again" >&2
  echo false > "$STATE_DIR/online"   # retry as a fresh wake-up
  exit 0
fi

report=""
for t in "$TASKS"/*.sh; do
  [ -e "$t" ] || continue
  name=$(basename "$t" .sh)
  if out=$(mac < "$t" 2>&1); then
    mv "$t" "$DONE/$(date +%Y%m%d-%H%M)-$name.sh"
    report="${report}Aufgabe $name erledigt: $(printf '%s' "$out" | tail -3)
"
  else
    # moved out, else it reruns and pings every minute while the Mac is online
    mv "$t" "$FAILED/$(date +%Y%m%d-%H%M)-$name.sh"
    report="${report}Aufgabe $name FEHLGESCHLAGEN (liegt in fehlgeschlagen/): $(printf '%s' "$out" | tail -3)
"
  fi
done

check=$(mac < "$CHECK_SCRIPT" 2>&1) || true
echo "$now" > "$STATE_DIR/last-check"
printf '%s\n' "$check" > "$STATE_DIR/letzter-check"
problems=$(printf '%s\n' "$check" | grep -E '^(PROBLEM|HINWEIS)' || true)

if [ -n "$report$problems" ]; then
  send "Angies Mac" "$report$problems"
fi
