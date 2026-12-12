#!/usr/bin/env bash
# Packs all Minecraft data of bandit-lab into one verified archive for long-term storage. Owner-run, as root
# (copied first: with the script on stdin, sudo's password prompt and the script would share one input):
#   scp tools/mc-archive.sh bandit-lab:/tmp/ && ssh -t bandit-lab sudo bash /tmp/mc-archive.sh
# Run it after the deploy with `minecraft = false` (hosts/bandit-lab/default.nix): it refuses while any
# Minecraft, Velocity, bot or Discord admin unit or a Minecraft/mcbots container is active.
# It never deletes or moves the sources. Output in /srv/archiv/minecraft/:
#   minecraft-<date>.tar.zst  (written as .part, renamed only after zstd -t, member count and sha256 passed)
#   minecraft-<date>.tar.zst.sha256, minecraft-<date>.README.txt
# Restore (before switching Minecraft back on; only needed if the originals are gone), as root:
#   cd /srv/archiv/minecraft && sha256sum -c minecraft-<date>.tar.zst.sha256
#   zstd -dc --long=27 minecraft-<date>.tar.zst | tar --numeric-owner --acls --xattrs -xpf - -C /
# Then set `minecraft = true` in hosts/bandit-lab/default.nix and deploy.
# Test: tools/mc-archive.test.sh (MC_ARCHIVE_ROOT = a fake root directory, no root needed).
set -euo pipefail
umask 077

root=${MC_ARCHIVE_ROOT:-}
fail() {
  echo "mc-archive: $*" >&2
  exit 1
}
[[ -n "$root" || $(id -u) == 0 ]] || fail "run as root (see the header)"
for tool in tar zstd sha256sum find du df systemctl docker numfmt; do
  command -v "$tool" >/dev/null || fail "missing tool: $tool"
done

# 1. Nothing of the stack may run: a live world would be archived torn.
active=$(systemctl list-units --all --no-legend --plain --state=active,activating,reloading,deactivating \
  'minecraft*' 'mc-*' 'mcbots*' 'docker-mcbots*' '*velocity*' 'discord-admin*' | awk '{print $1}')
[[ -z "$active" ]] || fail "still active, stop or switch them off first: ${active//$'\n'/ }"
containers=$(docker ps --format '{{.Names}}') || fail "cannot list Docker containers"
running=$(grep -E '^(mcbots|minecraft|velocity)' <<<"$containers" || true)
[[ -z "$running" ]] || fail "containers still running: ${running//$'\n'/ }"

# 2. Sources (paths relative to /, as stored in the archive). Docker's data root is /srv/containers/docker
#    (mcbots-state = the bots' state volume, bandit-craft mcbots/default.nix); the rcon dirs hold the
#    generated RCON passwords. /var/lib/mcbots stays out: it holds the ntfy credentials the lab still uses.
candidates=(
  srv/minecraft
  srv/containers/minecraft
  srv/containers/minecraft-sandbox
  srv/containers/velocity
  srv/containers/docker/volumes/mcbots-state
  var/lib/minecraft-rcon
  var/lib/minecraft-sandbox-rcon
)
sources=()
for s in "${candidates[@]}"; do
  if [[ -e "$root/$s" ]]; then sources+=("$s"); else echo "not present, skipped: /$s"; fi
done
((${#sources[@]})) || fail "no Minecraft data found"

dest=$root/srv/archiv/minecraft
name=minecraft-$(date +%F)
final=$dest/$name.tar.zst
part=$final.part
[[ ! -e "$final" && ! -e "$part" ]] || fail "$final (or .part) exists already; nothing overwritten"
install -d -m 0700 "$dest"

sizes=$(cd "$root/" && du -sb "${sources[@]}")
before=$(awk '{s += $1} END {print s}' <<<"$sizes")
free=$(df -B1 --output=avail "$dest" | tail -n 1 | tr -d ' ')
((free > before)) || fail "not enough space in $dest: need up to $(numfmt --to=iec "$before"), free $(numfmt --to=iec "$free")"
echo "sources: $(numfmt --to=iec "$before")"
awk '{print "  " $1 "  /" $2}' <<<"$sizes" | numfmt --field=1 --to=iec

# 3. Pack. Only our own .part file is removed on failure, never a source.
trap 'rm -f -- "$part"' EXIT
# Sockets are not archivable (tar skips them); everything else is counted.
expected=$(cd "$root/" && find "${sources[@]}" ! -type s | wc -l)
echo "packing $expected entries (zstd -19 --long=27; this takes a while)..."
tar --numeric-owner --acls --xattrs -C "$root/" -cf - "${sources[@]}" | zstd -q -19 --long=27 -T0 -o "$part"

# 4. Verify before the archive gets its real name.
zstd -q -t --long=27 "$part" || fail "zstd integrity test failed"
members=$(zstd -q -dc --long=27 "$part" | tar -tf - | wc -l)
[[ "$members" == "$expected" ]] || fail "archive has $members entries, the sources $expected"
hash=$(sha256sum "$part" | cut -d' ' -f1)
after=$(stat -c %s "$part")

printf '%s  %s\n' "$hash" "$name.tar.zst" >"$dest/$name.tar.zst.sha256"
cat >"$dest/$name.README.txt" <<EOF
Minecraft data of bandit-lab, archived $(date '+%F %T %Z') by tools/mc-archive.sh (bandit-nix).
The Minecraft stack is switched off in hosts/bandit-lab/default.nix (minecraft = false).

Contents (paths relative to /, owners kept numerically, ACLs and xattrs included):
$(awk '{print "  " $1 "  /" $2}' <<<"$sizes" | numfmt --field=1 --to=iec)
Source total:  $(numfmt --to=iec "$before") ($before bytes), $expected entries
Archive size:  $(numfmt --to=iec "$after") ($after bytes), zstd -19 --long=27
sha256:        $hash

The originals were NOT deleted or moved; they are still in place at the paths above.

Restore (as root; overwrites files at the original paths):
  cd /srv/archiv/minecraft && sha256sum -c $name.tar.zst.sha256
  zstd -dc --long=27 $name.tar.zst | tar --numeric-owner --acls --xattrs -xpf - -C /
Then set minecraft = true in hosts/bandit-lab/default.nix and deploy.
Without --long=27 zstd refuses to decompress (window too large).
EOF
mv -n -- "$part" "$final"
[[ -e "$final" && ! -e "$part" ]] || fail "rename of $part failed"
trap - EXIT

echo "archive: $final"
echo "size: $(numfmt --to=iec "$before") -> $(numfmt --to=iec "$after"), $expected entries, sha256 $hash"
echo "originals untouched; README: $dest/$name.README.txt"
