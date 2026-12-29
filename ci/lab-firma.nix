# VM test of the Firmenzentrale (hosts/bandit-lab/services/firma) with a real Paperless and invented receipts.
# Stubs: Ollama (answers of tests/test_firma.py) and ntfy. Covers intake by folder, photo and mail, proposals,
# who gets in, warnings above and below the threshold, and the restore from a restic snapshot.
{
  pkgs,
  sops-nix,
  repoConfig,
}: let
  dienst = ../hosts/bandit-lab/services/firma;
  besitzer = repoConfig.workstation.username;
  ursprung = "https://firma.${pkgs.lib.removePrefix "bandit-lab." repoConfig.lab.tailnetFqdn}";
  sicherung = import (dienst + "/backup.nix") {
    rsync = "${pkgs.rsync}/bin/rsync";
    sqlite = "${pkgs.sqlite}/bin/sqlite3";
  };
  # the receipts as files: a photo, a PDF for the mail, a PDF for the folder, a private PDF that must stay out
  belege = pkgs.runCommand "erfundene-belege" {nativeBuildInputs = [pkgs.python3 pkgs.typst pkgs.poppler-utils];} ''
    export HOME=$TMPDIR
    mkdir $out
    cp -r ${dienst}/app ${dienst}/tests .
    python3 -B ${pkgs.writeText "belege.py" ''
      import json, pathlib, sys
      sys.path.insert(0, "tests")
      import test_firma as t
      for name, text in (("bon", t.BON), ("rechnung", t.PDF), ("ausland", t.AUSLAND), ("privat", "PRIVATER BRIEF\nGeheim 77,00\n")):
          pathlib.Path(name + ".json").write_text(json.dumps(text))
          pathlib.Path(name + ".typ").write_text(
              '#set page(width: 14cm, height: 10cm)\n#set text(font: "DejaVu Sans", size: 14pt)\n'
              f'#json("{name}.json").split("\\n").map(z => [#z]).join(linebreak())\n')
    ''}
    for n in bon rechnung ausland privat; do
      typst compile --ignore-system-fonts --font-path ${pkgs.dejavu_fonts}/share/fonts/truetype $n.typ $n.pdf
    done
    pdftoppm -r 200 -png -singlefile bon.pdf $out/foto
    cp rechnung.pdf ausland.pdf privat.pdf $out/
  '';
  stub = pkgs.writeText "stub.py" ''
    import http.server, json, sys, threading
    sys.dont_write_bytecode = True
    sys.path.insert(0, "${dienst}/tests")
    import test_firma as t


    class Ollama(http.server.BaseHTTPRequestHandler):
        def do_GET(self):
            self.raus({"models": []})

        def do_POST(self):
            text = json.loads(self.rfile.read(int(self.headers["Content-Length"])))["messages"][0]["content"]
            a = t.A_BON if "PAPIERLADEN" in text else t.A_PDF if "Hosting Beispiel" in text else t.A_AUS if "Cloud Sample" in text else {}
            self.raus({"message": {"content": json.dumps(a)}})

        def raus(self, d):
            b = json.dumps(d).encode()
            self.send_response(200)
            self.send_header("Content-Length", str(len(b)))
            self.end_headers()
            self.wfile.write(b)


    class Ntfy(http.server.BaseHTTPRequestHandler):
        def do_POST(self):
            text = self.rfile.read(int(self.headers["Content-Length"])).decode()
            with open("/tmp/ntfy.log", "a") as f:
                f.write(f"{self.path} {self.headers['Title']} | {text}\n")
            self.send_response(200)
            self.send_header("Content-Length", "0")
            self.end_headers()


    threading.Thread(target=http.server.ThreadingHTTPServer(("127.0.0.1", 11434), Ollama).serve_forever, daemon=True).start()
    http.server.ThreadingHTTPServer(("127.0.0.1", 2586), Ntfy).serve_forever()
  '';
  mails = pkgs.writeText "mails.py" ''
    import pathlib
    from email.message import EmailMessage
    for ordner, datei, von in (("Firma", "rechnung", "shop@example.org"), ("INBOX", "privat", "Amt <info@svs.at>")):
        m = EmailMessage()
        m["From"], m["To"], m["Subject"], m["Message-ID"] = von, "ich@example.org", "Post", f"<{datei}@example.org>"
        m.set_content("Siehe Anhang")
        m.add_attachment(pathlib.Path("${belege}", datei + ".pdf").read_bytes(), maintype="application", subtype="pdf", filename=datei + ".pdf")
        p = pathlib.Path("/var/lib/mail-archiv/Maildir/konto", ordner, "cur")
        p.mkdir(parents=True)
        (p / "1:2,S").write_bytes(m.as_bytes())
  '';
  sichern = pkgs.writeShellScript "sichern" ''
    set -euo pipefail
    export RESTIC_REPOSITORY=/root/repo RESTIC_PASSWORD=probe
    install -d -m 0700 /root/staging
    ${sicherung.prepare "/root/staging"}
    restic init -q
    restic backup -q /root/staging ${sicherung.path}
    restic restore -q latest --verify --target /root/zurueck
  '';
  # the steps of docs/runbooks/firma-zentrale.md; the old state is moved aside, not deleted
  zurueck = pkgs.writeShellScript "zurueck" ''
    set -euo pipefail
    systemctl stop firma-web paperless-web paperless-consumer paperless-task-queue paperless-scheduler
    mv /var/lib/paperless/media/documents /root/alte-dokumente
    mv /var/lib/firma/firma.sqlite /root/alte-buchungen.sqlite
    cd /
    sudo -u postgres psql -qc 'ALTER DATABASE paperless RENAME TO paperless_alt'
    sudo -u postgres createdb -O paperless paperless
    cp -r /root/zurueck/var/backup/firma/export /var/lib/paperless/zurueck
    chown -R paperless:paperless /var/lib/paperless/zurueck
    paperless-manage migrate -v 0
    paperless-manage document_importer --no-progress-bar /var/lib/paperless/zurueck
    install -o firma -g firma -m 0600 /root/zurueck/root/staging/firma/firma.sqlite /var/lib/firma/firma.sqlite
    systemctl start paperless-scheduler paperless-web paperless-consumer paperless-task-queue
    systemctl restart firma-token firma-web  # the export holds no tokens
  '';
in
  pkgs.testers.runNixOSTest {
    name = "lab-firma";
    node.specialArgs = {inherit repoConfig;};
    nodes.lab = {
      imports = [sops-nix.nixosModules.sops dienst];
      virtualisation = {
        memorySize = 4096;
        cores = 4;
        diskSize = 8192;
      };
      time.timeZone = "Europe/Vienna";
      environment.systemPackages = [pkgs.restic pkgs.sqlite];
      users.users = {
        ${besitzer}.isNormalUser = true;
        fremd.isNormalUser = true;
        mail-archiv = {
          isSystemUser = true;
          group = "mail-archiv";
        };
      };
      users.groups.mail-archiv = {};
      systemd = {
        tmpfiles.rules = [
          "d /var/lib/mail-archiv 0700 mail-archiv mail-archiv -"
          "d /var/lib/mail-archiv/Maildir 0700 mail-archiv mail-archiv -"
          "d /var/lib/mcbots/ntfy 0700 root root -"
          "f /var/lib/mcbots/ntfy/publisher.env 0600 root root - NTFY_TOKEN=test"
        ];
        services.stub = {
          wantedBy = ["multi-user.target"];
          serviceConfig.ExecStart = "${pkgs.python3}/bin/python3 ${stub}";
        };
        # the test starts the jobs itself
        timers = pkgs.lib.genAttrs ["firma-vorschlag" "firma-post" "firma-wacht" "paperless-exporter"] (_: {enable = pkgs.lib.mkForce false;});
      };
    };
    testScript = ''
      import json

      P, F = "http://127.0.0.1:28981", "http://127.0.0.1:28990/zentrale/"
      SQL = "sqlite3 /var/lib/firma/firma.sqlite"
      ANZAHL = "cd / && sudo -u postgres psql -d paperless -tAc 'select count(*) from documents_document'"
      ORIGINALE = "find /var/lib/paperless/media/documents/originals -type f -exec sha256sum {} + | cut -d' ' -f1 | sort"


      def anmelden(name, passwort, versuch):
          jar = f"/root/{name}-{versuch}.jar"
          lab.succeed(f"curl -fsS -c {jar} -o /dev/null {P}/accounts/login/")
          token = lab.succeed(f"awk '$6 == \"csrftoken\" {{print $7}}' {jar}").strip()
          lab.succeed(f"curl -sS -b {jar} -c {jar} -o /dev/null -d csrfmiddlewaretoken={token} -d login={name} -d password={passwort} {P}/accounts/login/")
          return jar


      def status(url, extra=""):
          return lab.succeed(f"curl -s -o /dev/null -w '%{{http_code}} %{{redirect_url}}' {extra} '{url}'").strip()


      def job(name):
          lab.succeed(f"systemctl start {name}.service")


      lab.wait_for_unit("paperless-web.service")
      lab.wait_for_unit("firma-web.service")
      lab.wait_until_succeeds(f"curl -fsS -o /dev/null {P}/accounts/login/")
      lab.wait_for_open_port(28990)

      with subtest("nobody gets in without the owner's login, and nobody can sign up"):
          assert status(F).startswith("302") and "/accounts/login/" in status(F), status(F)
          assert status(P + "/").startswith("302"), status(P + "/")
          assert status(P + "/api/documents/")[:3] in ("401", "403"), status(P + "/api/documents/")
          assert "password1" not in lab.succeed(f"curl -sSL {P}/accounts/signup/")
          lab.succeed("DJANGO_SUPERUSER_PASSWORD=probe-4711 paperless-manage createsuperuser --noinput --username ${besitzer} --email a@example.org")
          lab.succeed("paperless-manage shell -v 0 -c 'from django.contrib.auth.models import User; User.objects.create_user(\"gast\", password=\"probe-4712\")'")
          ich, gast = anmelden("${besitzer}", "probe-4711", 1), anmelden("gast", "probe-4712", 1)
          assert status(F, f"-b {ich}").startswith("200"), status(F, f"-b {ich}")
          assert status(F, f"-b {gast}").startswith("302"), status(F, f"-b {gast}")
          for pfad in ["/var/lib/firma", "/var/backup/firma", "/var/lib/firma-token", "/srv/firma/eingang"]:
              lab.fail(f"sudo -u fremd ls {pfad}")
          offen = lab.succeed("ss -ltnH | awk '{print $4}' | grep -E ':(28981|28990)$'").split()
          assert offen and all(a.startswith("127.0.0.1:") for a in offen), offen

      with subtest("photo, folder and mail come in, private mail stays out"):
          lab.succeed("sudo -u ${besitzer} cp ${belege}/ausland.pdf /srv/firma/eingang/ordner/")
          # the photo comes through the web page, so the document belongs to the owner's account
          lab.succeed(f"curl -fsS -u ${besitzer}:probe-4711 -F document=@${belege}/foto.png {P}/api/documents/post_document/")
          lab.succeed("${pkgs.python3}/bin/python3 ${mails} && chown -R mail-archiv:mail-archiv /var/lib/mail-archiv/Maildir")
          job("firma-post")
          lab.wait_until_succeeds(f"test $({ANZAHL}) -eq 3", timeout=300)
          suche = json.loads(lab.succeed(f"curl -fsS -b {ich} '{P}/api/documents/?query=Druckerpapier'"))
          assert suche["count"] == 1, suche["count"]
          assert lab.succeed("find /srv/firma/eingang -type f").strip() == ""

      with subtest("three correct proposals, the foreign one stands out"):
          job("firma-vorschlag")
          v = {w["lieferant"]: w for w in (json.loads(z) for z in lab.succeed(f"{SQL} 'select werte from vorschlag'").splitlines())}
          soll = {
              "PAPIERLADEN MUSTER": ("2027-01-12", "9,90", "nein"),
              "Hosting Beispiel GmbH": ("2027-02-05", "12,00", "nein"),
              "Cloud Sample Ltd": ("2027-03-03", "25,00", "pruefen"),
          }
          assert {k: (w["zahlungsdatum"], w["brutto"], w["rc"]) for k, w in v.items()} == soll, v
          assert "PAPIERLADEN MUSTER" in lab.succeed(f"curl -fsS -b {ich} {F}")

      with subtest("a mail from an authority shows its text and its document"):
          html = lab.succeed(f"curl -fsS -b {ich} {F}")
          assert "Post von Ämtern (1)" in html and "Siehe Anhang" in html, html
          key = lab.succeed(f"{SQL} 'select schluessel from post'").strip()
          lab.succeed(f"curl -fsS -b {ich} -o /tmp/anhang.pdf '{F}anhang?post={key}&nr=0' && cmp /tmp/anhang.pdf ${belege}/privat.pdf")
          assert status(f"{F}anhang?post={key}&nr=0", f"-b {gast}").startswith("302")


      def buche(betrag):
          return lab.succeed(
              f"curl -sS -o /dev/null -w '%{{http_code}} %{{redirect_url}}' -b {ich} -H 'Origin: ${ursprung}' -d zahlungsdatum=$(date +%F) -d art=einnahme"
              f" -d brutto={betrag} -d lieferant=Testkunde -d kategorie=Leistungen -d anteil_pct=100 -d rc=nein {F}manuell")


      with subtest("warnings: quiet below the threshold, one push above it, no amounts"):
          lab.succeed("printf 'seit = \"2026-12-01\"\nbei_einnahme = \"Amt Muster melden\"\n' > /var/lib/firma/firma.toml && chown firma:firma /var/lib/firma/firma.toml")
          antwort = buche("4999,99")
          assert antwort.startswith("303") and "fehler" not in antwort, antwort
          job("firma-wacht")
          pushes = lab.succeed("cat /tmp/ntfy.log")
          assert "Gewinn" not in pushes and "Amt Muster" in pushes and "Neue Mail von SVS" in pushes, pushes
          buche("0,01")
          job("firma-wacht")
          pushes = lab.succeed("cat /tmp/ntfy.log")
          assert pushes.count("Gewinn") == 1, pushes
          assert not any(x in pushes for x in ("Testkunde", "4999", "5000", "PAPIERLADEN")), pushes
          assert all(z.startswith("/firma ") for z in pushes.splitlines()), pushes

      with subtest("the jobs do not interrupt the export, and Paperless comes back"):
          lab.succeed("systemctl start --no-block paperless-exporter.service && sleep 2 && systemctl start firma-vorschlag.service")
          lab.wait_until_succeeds("test -e /var/backup/firma/export/manifest.json && ! systemctl is-active paperless-exporter.service", timeout=180)
          assert "success" in lab.succeed("systemctl show -p Result paperless-exporter.service")
          lab.wait_until_succeeds(f"curl -fsS -o /dev/null {P}/accounts/login/", timeout=180)
          lab.succeed("systemctl is-active firma-web.service")
          lab.fail("sudo -u fremd ls /var/backup/firma/export")
          assert lab.succeed("systemctl list-units --failed --no-legend 'firma*' 'paperless*'").strip() == ""

      with subtest("restore from the backup gives the same documents and bookings"):
          vorher, buchungen = lab.succeed(ORIGINALE), lab.succeed(f"{SQL} .dump")
          assert len(vorher.split()) == 3, vorher
          lab.succeed("${sichern}")
          lab.succeed("${zurueck}")
          assert lab.succeed(ORIGINALE) == vorher
          assert lab.succeed(f"{SQL} .dump") == buchungen
          assert lab.succeed(ANZAHL).strip() == "3"
          lab.wait_until_succeeds(f"curl -fsS -o /dev/null {P}/accounts/login/", timeout=180)
          ich = anmelden("${besitzer}", "probe-4711", 2)
          assert status(F, f"-b {ich}").startswith("200"), status(F, f"-b {ich}")
          # the jobs reach Paperless with a new token
          lab.succeed("sudo -u ${besitzer} cp ${belege}/privat.pdf /srv/firma/eingang/ordner/")
          lab.wait_until_succeeds(f"test $({ANZAHL}) -eq 4", timeout=300)
          job("firma-vorschlag")
          assert lab.succeed(f"{SQL} 'select count(*) from vorschlag'").strip() == "4"
    '';
  }
