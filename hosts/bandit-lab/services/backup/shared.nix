# Data and consistent-snapshot logic shared by the Backblaze job (default.nix)
# and the peer job (peer.nix), so both back up exactly the same thing. Each job
# gets its own staging directory so they can never clobber each other.
{
  pkgs,
  inputs,
  mcEnabled, # config.bandit-lab.minecraft.enable: without the stack there is nothing to snapshot
}: let
  podman = "${pkgs.podman}/bin/podman";
  sqlite = "${pkgs.sqlite}/bin/sqlite3";
  rsync = "${pkgs.rsync}/bin/rsync";
  firma = import ../firma/backup.nix {inherit rsync sqlite;};
  minecraftSnapshot = "${(import "${inputs.bandit-craft}/hosts/bandit-lab/services/minecraft/scripts.nix" {inherit pkgs;}).snapshot}/bin/minecraft-snapshot";
  # The live Minecraft stack the snapshot reads (nix-minecraft since the phase 5.5 cutover).
  minecraft = {
    unit = "minecraft-server-paper.service";
    env = "MC_UNIT=minecraft-server-paper MC_DATA=/srv/minecraft/paper ";
  };
in {
  # Run after the containers whose databases are dumped.
  after = ["aiia-mysql.service" "aiia-create-redis.service" "vaultwarden.service"] ++ pkgs.lib.optional mcEnabled minecraft.unit;

  paths = staging: [
    staging
    # Existing local dumps from services.postgresqlBackup (03:15).
    "/var/backup/postgresql"
    # Ghost content (uploads); the database is dumped into the staging area.
    "/srv/containers/aiia/content-images"
    "/srv/containers/aiia/content-media"
    "/srv/containers/aiia/content-files"
    "/srv/containers/aiia/content-data"
    # Mrija archive mail; the SQLite index is snapshotted into staging.
    "/srv/containers/mrija-archive/maildir"
    # Owner mail archive (mbsync Maildir; the Dovecot index is rebuildable).
    "/var/lib/mail-archiv/Maildir"
    # Shared LLM memory notes (plain Markdown; the index is rebuildable).
    "/srv/containers/memory/data"
    "/srv/containers/memory-albert/data"
    "/srv/containers/memory-firma/data"
    # Firmenzentrale: nightly Paperless export; bookings and invoices go through staging.
    firma.path
    # New sounds dropped on the Eingang share (roh and sortiert can be copied again).
    "/srv/sounds/eingang"
  ];

  # Consistent snapshots, taken just before restic reads the staging area.
  # Failing here fails the whole run (and alerts) instead of backing up a
  # torn copy. No secret appears on a command line: mysqldump reads the root
  # password from the container's own environment.
  prepare = staging: ''
    set -euo pipefail
    find ${staging} -mindepth 1 -delete
    install -d -m 0700 ${staging}/vaultwarden ${staging}/mrija ${staging}/aiia

    # Vaultwarden: everything except the live SQLite files, then an online
    # SQLite snapshot (safe while the container runs).
    ${rsync} -a --exclude 'db.sqlite3*' --exclude 'icon_cache' \
      /srv/containers/vaultwarden/data/ ${staging}/vaultwarden/
    ${sqlite} /srv/containers/vaultwarden/data/db.sqlite3 \
      ".backup '${staging}/vaultwarden/db.sqlite3'"

    # Mrija archive: everything in data/ (audit log included) except the
    # live SQLite index, which is snapshotted consistently.
    ${rsync} -a --exclude 'mail_index.sqlite*' \
      /srv/containers/mrija-archive/data/ ${staging}/mrija/
    if [ -e /srv/containers/mrija-archive/data/mail_index.sqlite ]; then
      ${sqlite} /srv/containers/mrija-archive/data/mail_index.sqlite \
        ".backup '${staging}/mrija/mail_index.sqlite'"
    fi

    # AiiA / Ghost MySQL: single-transaction dump of every database.
    ${podman} exec aiia-mysql sh -c \
      'MYSQL_PWD="$MYSQL_ROOT_PASSWORD" mysqldump --single-transaction --routines --events --all-databases -uroot' \
      | ${pkgs.gzip}/bin/gzip -c > ${staging}/aiia/mysql.sql.gz

    # AiiA generator Redis (accounts, designs, later orders): a fresh RDB
    # streamed from the running server, never a copy of the live files.
    ${podman} exec aiia-create-redis redis-cli --rdb - \
      | ${pkgs.gzip}/bin/gzip -c > ${staging}/aiia/create-redis.rdb.gz

    # Grist (svc:daten): home database and every document are SQLite files,
    # so each gets an online snapshot instead of a copy of the live file.
    install -d -m 0700 ${staging}/grist/docs
    for f in /var/lib/grist-core/db.sqlite /var/lib/grist-core/docs/*.grist; do
      [ -e "$f" ] || continue
      case "$f" in */docs/*) out=${staging}/grist/docs ;; *) out=${staging}/grist ;; esac
      ${sqlite} "$f" ".backup '$out/$(basename "$f")'"
    done

    # Firmenzentrale: bookings, invoices, firma.toml.
    ${firma.prepare staging}
    # Minecraft: saves flushed and frozen while rsync copies the data
    # directory, then re-enabled (a plain copy of a live world is torn).
    # Runs last so a flush timeout cannot cancel the other dumps; it still fails the run instead of uploading an inconsistent world.
    ${pkgs.lib.optionalString mcEnabled "${minecraft.env}${minecraftSnapshot} ${staging}/minecraft"}
  '';
}
