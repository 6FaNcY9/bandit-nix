#!/usr/bin/env bash
# Copies the old company papers to the lab (services/firma) and compares checksums. Nothing is changed or deleted
# at the old places. Runs on the laptop as the owner, after the deploy. Safe to repeat.
#   firma-uebernahme.sh ORDNER...            e.g. ~/Ablage/firmengruendung and the copy of the phone folder
# 1. Every file goes byte for byte to /var/lib/firma/altbestand/<ordner>/ (sudo on the lab asks for the password).
# 2. PDFs and pictures also go to Paperless with the tag "archiv": searchable, but without a booking proposal.
set -euo pipefail
LAB=${LAB:-bandit-lab}
(($#)) || { sed -n '2,7p' "$0"; exit 2; }
for d; do [[ -d $d ]] || { echo "Ordner fehlt: $d" >&2; exit 1; }; done
work=$(mktemp -d)
trap 'rm -r -- "$work"' EXIT
stand=$(date +%Y%m%d-%H%M%S)
for d; do
  d=$(realpath "$d")
  name=$(basename "$d")
  [[ $name =~ ^[A-Za-z0-9._-]+$ ]] || { echo "Ordnername mit Sonderzeichen: $name" >&2; exit 1; }
  mkdir -p "$work/$stand/$name"
  cp -a "$d/." "$work/$stand/$name/"
  (cd "$d" && find . -type f -print0 | sort -z | xargs -0r sha256sum) >"$work/$stand/$name.sha256"
done
echo "$(cat "$work/$stand"/*.sha256 | wc -l) Dateien werden kopiert"
tar -C "$work" -cf "$work/alt.tar" "$stand"
# shellcheck disable=SC2029  # $stand is meant to expand here
ssh "$LAB" "umask 077; mkdir -p ~/firma-uebernahme && cat > ~/firma-uebernahme/$stand.tar" <"$work/alt.tar"
# -t: sudo asks for the password
ssh -t "$LAB" "sudo sh -euc '
  install -d -o firma -g firma -m 0700 /var/lib/firma/altbestand
  tar -C /var/lib/firma/altbestand --no-same-owner -xf /home/$USER/firma-uebernahme/$stand.tar
  cd /var/lib/firma/altbestand/$stand
  for s in *.sha256; do (cd \"\${s%.sha256}\" && sha256sum --quiet -c \"../\$s\"); done
  chown -R firma:firma /var/lib/firma/altbestand
  rm /home/$USER/firma-uebernahme/$stand.tar
  echo \"Prüfsummen am Lab stimmen: \$(cat *.sha256 | wc -l) Dateien\"
'"
# one name per content, so that the same paper from two places arrives once
mkdir "$work/papier"
while IFS= read -r -d '' f; do
  s=$(sha256sum "$f" | cut -c1-12)
  compgen -G "$work/papier/$s-*" >/dev/null || cp "$f" "$work/papier/$s-$(basename "$f")"
done < <(find "$work/$stand" -type f \( -iname '*.pdf' -o -iname '*.png' -o -iname '*.jpg' -o -iname '*.jpeg' \) -print0 | sort -z)
if compgen -G "$work/papier/*" >/dev/null; then
  chmod 0644 "$work"/papier/*
  scp -q "$work"/papier/* "$LAB:/srv/firma/eingang/archiv/"
  echo "$(find "$work/papier" -type f | wc -l) Dokumente an Paperless übergeben (Tag archiv)"
fi
echo "Fertig. Die alten Orte sind unverändert."
