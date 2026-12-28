# What the restic jobs take from the Firmenzentrale. Used by services/backup/shared.nix and by the VM test
# ci/lab-firma.nix, which rehearses the restore with invented receipts.
{
  rsync,
  sqlite,
}: {
  # nightly Paperless export: originals plus a manifest with checksums, for document_importer
  path = "/var/backup/firma/export";
  # invoices, firma.toml and the taken-over old files, plus an online snapshot of the bookings
  prepare = staging: ''
    install -d -m 0700 ${staging}/firma
    ${rsync} -a --exclude 'firma.sqlite*' /var/lib/firma/ ${staging}/firma/
    if [ -e /var/lib/firma/firma.sqlite ]; then
      ${sqlite} /var/lib/firma/firma.sqlite ".backup '${staging}/firma/firma.sqlite'"
    fi
  '';
}
