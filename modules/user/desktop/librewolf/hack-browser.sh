# hack-browser: starts the LibreWolf profile "hack" and manages its proxy certificate.
# hack.nix sets $profil and wraps this file with writeShellApplication (strict mode, shellcheck).
name_vorn="hack-browser CA" # nickname prefix in the profile's NSS db; ca-weg removes only these

hilfe() {
  cat <<'EOF'
hack-browser - LibreWolf für Web-Tests. Alles läuft über den Proxy 127.0.0.1:8080, sonst lädt nichts.
  hack-browser [adresse]    Browser starten (roter Rand, Taste Super+Strg+W)
  hack-browser ca <datei>   Zertifikat vom Proxy eintragen (PEM oder DER), nur in diesem Profil
  hack-browser ca-weg       eingetragene Proxy-Zertifikate wieder entfernen
Beispiel: hack-browser ca ~/.mitmproxy/mitmproxy-ca-cert.pem
So bekommst du die Datei:
  Burp:      Proxy > Proxy settings > Proxy listeners > "Import / export CA certificate" > Export in DER
  Caido:     Konto-Knopf oben rechts > "CA Certificate" > Download, das gibt ca.crt
  mitmproxy: einmal starten, dann liegt sie in ~/.mitmproxy/mitmproxy-ca-cert.pem
Für "ca" und "ca-weg" muss der Hack-Browser zu sein.
EOF
}

# A desktop start has no terminal: say it as a notification too.
melde() {
  echo "hack-browser: $1" >&2
  [ -t 2 ] || notify-send -a hack-browser "Hack-Browser" "$1" 2>/dev/null || true
}

ende() {
  melde "$1"
  exit 1
}

# Firefox keeps "lock" -> <ip>:+<pid> while a profile is open; after a crash the pid is stale.
laeuft() {
  local ziel
  ziel=$(readlink "$profil/lock") || return 1
  [[ $(readlink "/proc/${ziel##*+}/exe") == *librewolf* ]]
}

# Nicknames of the certificates this tool imported.
eigene() {
  [ -e "$profil/cert9.db" ] || return 0
  certutil -L -d "sql:$profil" | { grep -oE "^$name_vorn [0-9A-F]{16}" || true; }
}

# Nickname of the certificate with this SHA-256 (no colons) in the profile's NSS db.
name_von() {
  local name
  certutil -L -d "sql:$profil" | sed -nE 's/ +[A-Za-z]*,[A-Za-z]*,[A-Za-z]* *$//p' | while read -r name; do
    [ "$(certutil -L -a -d "sql:$profil" -n "$name" | openssl x509 -noout -fingerprint -sha256 | tr -d : | cut -d= -f2)" != "$1" ] ||
      { echo "$name" && break; }
  done
}

# Files in the Nix store all have the same date, so LibreWolf misses a new version of an extension
# (new manifest, new permissions). When the linked files changed, drop its extension registry: the
# next start reads every extension again. Data of the extensions stays. Only links count: add-ons
# LibreWolf installed itself are plain files, and it tracks those on its own.
erweiterungen_neu() {
  local stand merker="$profil/.hack-erweiterungen"
  [ -d "$profil/extensions" ] || return 0
  stand=$(find "$profil/extensions" -maxdepth 1 -name '*.xpi' -type l -exec readlink -f {} + | sort)
  [ "$stand" != "$(cat "$merker" 2>/dev/null)" ] || return 0
  rm -f "$profil/extensions.json" "$profil/addonStartup.json.lz4"
  printf '%s\n' "$stand" >"$merker"
}

ca() {
  local datei=$1 form pem finger antwort name
  [ -r "$datei" ] || ende "Datei nicht lesbar: $datei"
  [ -d "$profil" ] || ende "Das Hack-Profil fehlt: $profil"
  laeuft && ende "Der Hack-Browser läuft noch. Erst schließen, dann nochmal."
  # Only the certificate is read; a private key in the same file is ignored.
  for form in PEM DER ""; do
    [ -n "$form" ] || ende "Das ist kein Zertifikat in PEM oder DER: $datei"
    pem=$(openssl x509 -inform "$form" -in "$datei" 2>/dev/null) && break
  done
  openssl x509 -noout -ext basicConstraints <<<"$pem" 2>/dev/null | grep -q "CA:TRUE" ||
    ende "Das ist kein CA-Zertifikat. Du brauchst das CA-Zertifikat vom Proxy."
  finger=$(openssl x509 -noout -fingerprint -sha256 <<<"$pem" | cut -d= -f2)
  echo "Zertifikat:  $(openssl x509 -noout -subject -nameopt utf8,sep_comma_plus <<<"$pem" | sed 's/^subject= *//')"
  echo "Gültig bis:  $(openssl x509 -noout -enddate <<<"$pem" | cut -d= -f2)"
  echo "SHA-256:     $finger"
  echo "Ziel:        nur $profil"
  read -rp "Eintragen? Wer den Schlüssel dazu hat, kann in diesem Profil alles mitlesen. [j/N] " antwort || true
  [[ $antwort == [jJ]* ]] || ende "Nichts geändert."
  [ -e "$profil/cert9.db" ] || certutil -N --empty-password -d "sql:$profil"
  finger=${finger//:/}
  name="$name_vorn ${finger:0:16}"
  certutil -A -a -d "sql:$profil" -n "$name" -t C,, <<<"$pem"
  # certutil also reports success when the certificate is already there; it then keeps the old name.
  eigene | grep -qxF "$name" ||
    ende "Das Zertifikat war schon da, unter dem Namen \"$(name_von "$finger")\". Es gilt jetzt, aber \"ca-weg\" entfernt es nicht. Löschen: im Hack-Browser unter Einstellungen > Zertifikate anzeigen > Zertifizierungsstellen."
  echo "Fertig. Starte jetzt: hack-browser"
}

ca_weg() {
  local namen name
  laeuft && ende "Der Hack-Browser läuft noch. Erst schließen, dann nochmal."
  namen=$(eigene)
  [ -n "$namen" ] || ende "Es ist kein Proxy-Zertifikat eingetragen."
  while read -r name; do
    certutil -D -d "sql:$profil" -n "$name"
    echo "Entfernt: $name"
  done <<<"$namen"
}

case "${1:-}" in
  --hilfe | --help | -h) hilfe ;;
  ca)
    [ $# -eq 2 ] || ende "So geht es: hack-browser ca <datei>"
    ca "$2"
    ;;
  ca-weg) ca_weg ;;
  *)
    laeuft && ende "Der Hack-Browser läuft schon."
    (: <>/dev/tcp/127.0.0.1/8080) 2>/dev/null ||
      melde "Auf 127.0.0.1:8080 läuft kein Proxy. Seiten laden erst, wenn Burp, Caido oder mitmproxy läuft."
    erweiterungen_neu
    exec librewolf -P hack --no-remote --name librewolf-hack "$@"
    ;;
esac
