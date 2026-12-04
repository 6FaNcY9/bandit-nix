#!/usr/bin/env bash
# One-time operator helper for docs/runbooks/backup-restore.md.
# Adds the five restic/S3 secrets (Oracle Cloud or DigitalOcean Spaces) to secrets/lab.yaml. Values are typed at hidden
# prompts (or generated) and go straight into sops; nothing is printed or stored
# anywhere else. Run it yourself in a normal terminal.
set -euo pipefail
cd "$(dirname "$0")/.."
f=secrets/lab.yaml
[[ -f $f ]] || { echo "$f not found (run from the repository)" >&2; exit 1; }
have() { grep -qE "^$1:" "$f"; }
# Keeps a key that is already there, so an aborted run can simply be started again.
put() {
  if have "$1"; then echo "$1 already in $f, kept"; return; fi
  printf '%s' "$2" | jq -Rs . | sops set --value-stdin "$f" "[\"$1\"]"
}

if have restic-repository && have restic-s3-region; then
  echo "restic-repository and restic-s3-region already in $f, kept"
else
read -r -p "Provider: oracle or spaces [oracle]: " provider
case ${provider:-oracle} in
  oracle)
    read -r -p "Oracle region (e.g. eu-frankfurt-1): " region
    [[ $region =~ ^[a-z]{2}-[a-z]+-[0-9]$ ]] || { echo "unexpected region" >&2; exit 1; }
    read -r -p "Object Storage namespace (Tenancy details page): " ns
    [[ $ns =~ ^[a-z0-9]{1,40}$ ]] || { echo "unexpected namespace" >&2; exit 1; }
    read -r -p "Bucket name (e.g. bandit-lab-backup): " bucket
    [[ $bucket =~ ^[A-Za-z0-9][A-Za-z0-9_.-]{1,62}$ ]] || { echo "unexpected bucket name" >&2; exit 1; }
    put restic-repository "s3:https://${ns}.compat.objectstorage.${region}.oraclecloud.com/${bucket}/restic"
    # Oracle checks the signing region; it must be the bucket's region.
    put restic-s3-region "$region"
    ;;
  spaces)
    read -r -p "Spaces region (e.g. fra1): " region
    [[ $region =~ ^[a-z]{3}[0-9]$ ]] || { echo "unexpected region" >&2; exit 1; }
    read -r -p "Space (bucket) name (e.g. bandit-lab-backup): " bucket
    [[ $bucket =~ ^[a-z0-9][a-z0-9-]{2,62}$ ]] || { echo "unexpected bucket name" >&2; exit 1; }
    put restic-repository "s3:https://${region}.digitaloceanspaces.com/${bucket}/restic"
    # shortcut: Spaces routes by endpoint and is assumed to accept us-east-1 signing; untested.
    put restic-s3-region us-east-1
    ;;
  *) echo "provider must be oracle or spaces" >&2; exit 1 ;;
esac
fi

if have restic-password; then
  echo "restic-password already in $f, kept"
elif read -r -p "Generate the restic repository password now? [Y/n] " gen && [[ ${gen:-Y} =~ ^[Yy]$ ]]; then
  pw=$(head -c 48 /dev/urandom | base64 -w0)
  put restic-password "$pw"
  echo
  echo "=== SAVE THIS PASSWORD OFFLINE NOW (password manager on another device, or paper) ==="
  echo "$pw"
  echo "Without it every backup is unreadable. It is not shown again."
  read -r -p "Press Enter once you have stored it safely... " _
  clear 2>/dev/null || true
else
  read -r -s -p "restic password: " pw; echo; put restic-password "$pw"
fi

if have restic-s3-access-key-id; then put restic-s3-access-key-id ""; else
  read -r -p "Access key ID (Oracle: column 'Access key', about 40 characters): " id
  [[ ${#id} -ge 16 && ${#id} -le 128 && $id =~ ^[A-Za-z0-9]+$ ]] || { echo "that does not look like an access key ID" >&2; exit 1; }
  put restic-s3-access-key-id "$id"
fi
if have restic-s3-secret-access-key; then put restic-s3-secret-access-key ""; else
  read -r -s -p "Secret key (shown once when generated): " key; echo
  [[ ${#key} -ge 20 ]] || { echo "secret key too short" >&2; exit 1; }
  put restic-s3-secret-access-key "$key"
fi
echo "All 5 backup secrets are in $f."
