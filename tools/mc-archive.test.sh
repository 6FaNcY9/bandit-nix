#!/usr/bin/env bash
# Test for tools/mc-archive.sh on a fake root directory with fake systemctl/docker.
# Run: tools/mc-archive.test.sh
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
t=$(mktemp -d)
trap 'chmod -R u+w "$t"; rm -rf "$t"' EXIT
mkdir -p "$t/bin"
# Fake units/containers come from files, so each case sets what is "running".
cat >"$t/bin/systemctl" <<'EOF'
#!/usr/bin/env bash
cat "$FAKE/units" 2>/dev/null || true
EOF
cat >"$t/bin/docker" <<'EOF'
#!/usr/bin/env bash
cat "$FAKE/containers" 2>/dev/null || true
EOF
chmod +x "$t/bin/"*
export PATH=$t/bin:$PATH FAKE=$t MC_ARCHIVE_ROOT=$t/root
r=$t/root
mkdir -p "$r/srv/minecraft/paper/world/region" "$r/srv/containers/minecraft/backups" "$r/srv/containers/velocity" \
  "$r/srv/containers/docker/volumes/mcbots-state/_data" "$r/var/lib/minecraft-rcon" "$r/srv/containers/aiia"
head -c 200000 /dev/urandom >"$r/srv/minecraft/paper/world/region/r.0.0.mca"
echo 'motd=x' >"$r/srv/minecraft/paper/server.properties"
ln "$r/srv/minecraft/paper/server.properties" "$r/srv/minecraft/paper/hardlink"
ln -s server.properties "$r/srv/minecraft/paper/link"
echo bak >"$r/srv/containers/minecraft/backups/b.tgz"
echo pw >"$r/var/lib/minecraft-rcon/password"
echo state >"$r/srv/containers/docker/volumes/mcbots-state/_data/bots.json"
echo other >"$r/srv/containers/aiia/keep"
# Directory mtimes are left out: creating /srv/archiv touches /srv.
tree_sum() { (cd "$r" && find srv var -path srv/archiv -prune -o ! -type d -print0 | sort -z | xargs -0 stat -c '%n %s %Y %h' && find srv var -path srv/archiv -prune -o -type f -print0 | sort -z | xargs -0 sha256sum); }
before=$(tree_sum)
fail() {
  echo "FAIL: $*" >&2
  exit 1
}
out=$r/srv/archiv/minecraft/minecraft-$(date +%F)

# Refuses while a unit or a container runs, and writes nothing.
echo 'minecraft-server-paper.service loaded active running x' >"$t/units"
! "$here/mc-archive.sh" >"$t/log" 2>&1 || fail "ran with an active unit"
grep -q 'still active' "$t/log" || fail "no unit message: $(cat "$t/log")"
rm "$t/units"
echo mcbots-worker-2 >"$t/containers"
! "$here/mc-archive.sh" >"$t/log" 2>&1 || fail "ran with a running container"
grep -q 'containers still running' "$t/log" || fail "no container message"
[[ ! -e "$r/srv/archiv" ]] || fail "wrote output while refusing"
echo vaultwarden >"$t/containers"

# Happy path: verified archive, sha256, README, no .part, sources unchanged.
"$here/mc-archive.sh" >"$t/log" 2>&1 || fail "archive run failed: $(cat "$t/log")"
[[ -f "$out.tar.zst" && ! -e "$out.tar.zst.part" ]] || fail "archive missing or .part left"
(cd "$(dirname "$out")" && sha256sum -c --quiet "$(basename "$out").tar.zst.sha256") || fail "sha256 mismatch"
grep -q 'NOT deleted' "$out.README.txt" || fail "README lacks the originals note"
grep -q 'tar --numeric-owner' "$out.README.txt" || fail "README lacks the restore command"
grep -q 'not present, skipped: /srv/containers/minecraft-sandbox' "$t/log" || fail "missing source not reported"
[[ "$(tree_sum)" == "$before" ]] || fail "sources changed"
mkdir "$t/x"
zstd -q -dc --long=27 "$out.tar.zst" | tar -xpf - -C "$t/x"
diff -r --no-dereference "$r/srv/minecraft" "$t/x/srv/minecraft" || fail "restored world differs"
diff -r "$r/srv/containers/docker/volumes/mcbots-state" "$t/x/srv/containers/docker/volumes/mcbots-state" || fail "bot state differs"
[[ ! -e "$t/x/srv/containers/aiia" ]] || fail "archived unrelated data"

# Never overwrites an existing archive.
! "$here/mc-archive.sh" >"$t/log" 2>&1 || fail "overwrote an existing archive"
grep -q 'exists already' "$t/log" || fail "no exists message"
echo "ok: mc-archive refuses while running, archives, verifies, keeps sources, never overwrites"
