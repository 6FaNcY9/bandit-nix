# Firmenzentrale (`svc:firma`)

Ein Ort für alle Unterlagen und die Einnahmen-Ausgaben-Rechnung. Code:
`hosts/bandit-lab/services/firma`. Dieses Repo ist öffentlich: hier stehen nur
Code und Gesetzeswerte. Belege, Beträge und `firma.toml` liegen auf dem Lab.

| Adresse | Was |
| --- | --- |
| `https://firma.<tailnet>/zentrale/` | Vorschläge bestätigen, Rechnungen, Fristen, Jahresabschluss |
| `https://firma.<tailnet>/` | Paperless-ngx: alle Unterlagen, Suche, Foto hochladen |

## Einmal einrichten

1. Tailscale-Konsole, Access controls: in die Policy einfügen, vorhandene Einträge behalten.
   `<ich>` ist der eigene Login, `<andere>` ein Mitglied von `group:trusted`.

   ```json
   "tagOwners": { "tag:lab-firma": ["autogroup:admin"] },
   "autoApprovers": { "services": { "tag:lab-firma": ["tag:lab"] } },
   "grants": [ { "src": ["<ich>"], "dst": ["svc:firma"], "ip": ["tcp:443"] } ],
   "tests": [
     { "src": "<ich>", "accept": ["svc:firma:443"] },
     { "src": "<andere>", "deny": ["svc:firma:443"] }
   ]
   ```

   Schlägt der zweite Test fehl, lässt eine breitere Regel (`*`) andere hinein: zuerst diese Regel einengen.
2. Nach dem Deploy, Laptop: `ssh -t bandit-lab sudo paperless-manage createsuperuser`, Benutzername genau `vino`.
   Andere Konten kommen nicht auf `/zentrale/`.
3. Tailscale-Konsole, Services: `firma`, `tcp:443`, `tag:lab-firma`. Dann Laptop:
   `ssh -t bandit-lab sudo systemctl restart lab-services`.
4. Handy, ntfy-App: Thema `firma` auf dem vorhandenen Server abonnieren.
5. Alte Unterlagen kopieren: `tools/firma-uebernahme.sh ORDNER...` (vergleicht Prüfsummen, löscht nichts).
6. `firma.toml` ablegen, Laptop:
   `ssh -t bandit-lab sudo -u firma nano /var/lib/firma/firma.toml`
   Pflicht für Rechnungen: `name fach strasse ort mail iban`. Dazu `seit = "JJJJ-MM-TT"` (Gewerbebeginn), ab dann zählen Fristen.
   Wer jede Einnahme irgendwo melden muss: `bei_einnahme = "Text der Erinnerung"`. Der Text steht nur dort, nie im Repo.
   Danach: `ssh -t bandit-lab sudo systemctl restart firma-web`.
7. Postfächer: Ordner (Gmail: Label) `Firma` anlegen und Rechnungen per Filter hinein. Nur dieser Ordner wird gelesen.
   Soll alles an eine Firmenadresse mitkommen: `/srv/firma/mail.toml` mit `empfaenger = ["adresse"]`.

## Belege hineinbringen

- Foto: `https://firma.<tailnet>/` öffnen, hochladen, Kamera wählen.
- Mail: in den Ordner `Firma` legen, nach höchstens 20 Minuten ist sie da.
- Datei: `scp rechnung.pdf bandit-lab:/srv/firma/eingang/ordner/`.

Danach liest Paperless den Text, die KI am Lab macht einen Vorschlag, ntfy meldet ihn. Ein Wert zählt nur, wenn
seine Fundstelle im Beleg steht. Gelbe Felder brauchen einen Blick, leere eine Eingabe. Gebucht wird erst mit
dem Klick. Eine Buchung ändert man nie: stornieren, dann neu bestätigen.
„Nur ablegen“ lässt sich unter Buchungen mit „Doch buchen“ zurückholen.

## Post von Ämtern

`app/post.py` sieht alle 5 Minuten in jeden Posteingang des Mail-Archivs. Eine Mail mit Absender aus `BEHOERDEN`, die
höchstens 45 Tage alt ist, kommt mit Text und Dokumenten auf den Überblick. Es zählt das Datum in der Mail: das
Datei-Datum im Archiv ist der Tag des Abgleichs. Dieselbe Mail in zwei Postfächern ergibt einen Eintrag (Message-ID,
sonst Absender, Datum und Betreff).

- Offen: Es ist etwas zu tun, der Satz unter dem Betreff sagt was. ntfy meldet es um 8:00 einmal, ohne Namen und Betreff.
- „Nichts zu tun“: automatische Antworten und Bestätigungen eigener Eingaben, feste Regeln in `einordnen()`.
- „Ältere Mails“: Einträge der ersten Fassung, die es nach dem Datum nicht gegeben hätte.

„Erledigt“ löscht nichts, „Doch offen“ holt die Mail zurück. Die Texte liegen in `firma.sqlite`, die Dokumente in
`/var/lib/firma/post`, beides ist im Backup.

## Grenzen und Fristen

`app/regeln.toml`, ein Abschnitt pro Jahr, jede Zahl mit Quelle. Fehlt ein Jahr, warnt ntfy. Neues Jahr:
Abschnitt kopieren, Werte an den Quellen prüfen, `status = "ok"` setzen.

## DataBox (ausgeschaltet)

Der Webservice des BMF verlangt einen Webservice-Benutzer und als `herstellerid` die UID des Softwareherstellers.
Ob es ohne UID geht, steht in keiner BMF-Unterlage. Bis das geklärt ist, meldet das Mail-Archiv jede Mail von
`bmf.gv.at`, `svs.at`, `oesterreich.gv.at`, `brz.gv.at` („Mein Postkorb“) und `wien.gv.at`; dafür muss in FinanzOnline die E-Mail-Verständigung an sein.

Einschalten: sops-Schlüssel `firma-databox-tid`, `-benid`, `-pin`, `-herstellerid` in `secrets/lab.yaml`, dann
`bandit-lab.firma.databox.enable = true;`. Einmal am Tag wird nur die Liste gelesen. „Abholen“ holt ein Dokument und
setzt es in FinanzOnline auf gelesen. Nach jedem Fehler pausiert der Abruf, bis er auf der Seite freigegeben wird
(falsche PINs sperren den Benutzer).

## Wiederherstellen

Im restic-Backup: `/var/backup/firma/export` (alle Originale mit Prüfsummen) und im Zwischenlager `firma/`
(Buchungen, Rechnungen, `firma.toml`, Altbestand). `ci/lab-firma.nix` spielt genau diese Schritte mit erfundenen
Belegen durch. Auf dem Lab, `Z` ist der Ordner mit dem zurückgeholten Snapshot, `S` sein Zwischenlager:

```bash
systemctl stop firma-web paperless-web paperless-consumer paperless-task-queue paperless-scheduler
mv /var/lib/paperless/media/documents /root/alte-dokumente
mv /var/lib/firma/firma.sqlite /root/alte-buchungen.sqlite
sudo -u postgres psql -c 'ALTER DATABASE paperless RENAME TO paperless_alt'
sudo -u postgres createdb -O paperless paperless
cp -r $Z/var/backup/firma/export /var/lib/paperless/zurueck && chown -R paperless:paperless /var/lib/paperless/zurueck
paperless-manage migrate && paperless-manage document_importer /var/lib/paperless/zurueck
install -o firma -g firma -m 0600 $S/firma/firma.sqlite /var/lib/firma/firma.sqlite
systemctl start paperless-scheduler paperless-web paperless-consumer paperless-task-queue
systemctl restart firma-token firma-web   # der Export enthält keine Tokens
```

## Prüfen

```bash
nix build .#checks.x86_64-linux.test-firma .#checks.x86_64-linux.lab-firma --no-link
ssh bandit-lab 'systemctl list-units "firma*" "paperless*" --no-legend; tailscale serve status | grep -A3 firma'
```
