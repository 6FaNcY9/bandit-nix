"""Unit tests with invented receipts only. Run: python3 -B tests/test_firma.py (typst in PATH for the PDF test)."""
import base64
import hashlib
import http.server
import io
import json
import re
import shutil
import sqlite3
import sys
import tempfile
import threading
import unittest
import urllib.error
import urllib.request
import zipfile
from datetime import date, datetime, timedelta, timezone
from email.message import EmailMessage
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent / "app"))
import databox  # noqa: E402
import export  # noqa: E402
import kern  # noqa: E402
import ki  # noqa: E402
import post  # noqa: E402
import rechnung  # noqa: E402
import web  # noqa: E402

REGELN = kern.lade_regeln(kern.HIER / "regeln.toml")
SEIT, HEUTE = date(2026, 12, 1), date(2027, 6, 1)
KUNDE = "Muster GmbH\nTestgasse 1\n1010 Wien"

BON = "PAPIERLADEN MUSTER\nTestgasse 5, 1010 Wien\n12.01.2027 14:03\nDruckerpapier 9,90\nSumme EUR 9,90\nBankomat 9,90\nATU12345678\n"
PDF = ("Hosting Beispiel GmbH\nUID: ATU87654321\nRechnungsdatum: 03.02.2027\nWebhosting Februar 10,00\nUSt 20% 2,00\nGesamtbetrag 12,00 €\n"
       "Zahlbar bis 17.02.2027\nBezahlt am 05.02.2027 per Kreditkarte\n")
AUSLAND = ("Cloud Sample Ltd\nDublin, Ireland  VAT IE1234567X\nInvoice date: March 3, 2027\nAmount due 25.00 EUR\n"
           "Paid on March 3, 2027\nReverse charge\n")


def antwort(beleg, lieferant, rd, zd, brutto, kategorie="", art="ausgabe"):
    f = lambda p: {"wert": p[0], "zitat": p[1]}
    return {"beleg": beleg, "art": art, "kategorie": kategorie, "lieferant": f(lieferant), "rechnungsdatum": f(rd), "zahlungsdatum": f(zd), "brutto": f(brutto)}


LEER = ("", "")
A_BON = antwort("rechnung", ("PAPIERLADEN MUSTER",) * 2, ("2027-01-12", "12.01.2027"), LEER, ("9.90", "Summe EUR 9,90"))
A_PDF = antwort("rechnung", ("Hosting Beispiel GmbH",) * 2, ("2027-02-03", "Rechnungsdatum: 03.02.2027"),
                ("2027-02-05", "Bezahlt am 05.02.2027"), ("12.00", "Gesamtbetrag 12,00 €"), "Software, Cloud, KI")
A_AUS = antwort("rechnung", ("Cloud Sample Ltd",) * 2, ("2027-03-03", "Invoice date: March 3, 2027"),
                ("2027-03-03", "Paid on March 3, 2027"), ("25.00", "Amount due 25.00 EUR"), "Software, Cloud, KI")


def felder(**k):
    w = {"zahlungsdatum": "2027-01-12", "art": "ausgabe", "brutto": "10,00", "lieferant": "Test", "kategorie": "Übrige Ausgaben",
         "anteil_pct": "100", "rc": "nein"} | k
    if w["rc"] == "dienst":
        w.setdefault("leistungsdatum", w["zahlungsdatum"])
    return kern.pruefe_felder(w, REGELN, k.pop("heute", HEUTE))


def einnahme(betrag, tag="2027-01-12"):
    return felder(art="einnahme", kategorie="Leistungen", brutto=betrag, zahlungsdatum=tag)


class Papier:
    """Paperless stand-in."""
    url = ""

    def __init__(self, texte=(), tags=None):
        self.texte, self.marken, self.hoch = dict(enumerate(texte, 1)), tags or {}, []

    def neue(self, bekannt):
        return [{"id": i, "title": f"Beleg {i}", "tags": self.marken.get(i, [])} for i in self.texte if i not in bekannt]

    def tags(self):
        return {1: "Archiv"}

    def dokument(self, i):
        return {"content": self.texte[i]}

    def original(self, i):
        return b"%PDF" + self.texte[i].encode()

    def hochladen(self, name, inhalt, titel, tag, typ="application/pdf"):
        self.hoch.append((name, inhalt, tag))


class Basis(unittest.TestCase):
    def setUp(self):
        self.t = Path(tempfile.mkdtemp())
        self.addCleanup(shutil.rmtree, self.t)
        self.con = kern.oeffne(self.t / "firma.sqlite")
        self.addCleanup(self.con.close)
        self.gesendet = []

    def sende(self, titel, text):
        self.gesendet.append((titel, text))


class Kern(Basis):
    def test_betraege(self):
        for t, c in (("1234.56", 123456), ("1234,56", 123456), ("1.234,56", 123456), ("7", 700), ("0,5", 50)):
            self.assertEqual(kern.cent(t), c)
        for t in ("1.234", "-5", "1,234.56", "", "abc"):
            self.assertRaises(kern.Fehler, kern.cent, t)
        self.assertEqual([kern.euro(c) for c in (123456789, 5, -1250)], ["1.234.567,89 €", "0,05 €", "-12,50 €"])

    def test_pflichtfelder(self):
        for k in ("zahlungsdatum", "art", "brutto", "lieferant", "kategorie", "anteil_pct", "rc"):
            self.assertRaises(kern.Fehler, felder, **{k: ""})
        self.assertRaises(kern.Fehler, felder, rc="pruefen")
        self.assertRaises(kern.Fehler, felder, zahlungsdatum="2027-06-02")  # not paid yet
        self.assertRaises(kern.Fehler, felder, art="einnahme", kategorie="Leistungen", anteil_pct="50")
        self.assertRaises(kern.Fehler, felder, kategorie=kern.GWG, brutto="1000,01")
        self.assertRaises(kern.Fehler, felder, kategorie=kern.ANLAGE, brutto="1500")

    def test_unveraenderlich_und_storno(self):
        b = kern.buche(self.con, felder())
        for sql in ("UPDATE buchung SET brutto_cent = 1", "DELETE FROM buchung"):
            self.assertRaises(sqlite3.IntegrityError, self.con.execute, sql)
        kern.storniere(self.con, b)
        self.assertRaises(kern.Fehler, kern.storniere, self.con, b)
        self.assertEqual(kern.stand(self.con, 2027)["ausgaben"], 0)
        self.assertEqual([r[0] for r in self.con.execute("SELECT lfd FROM buchung")], [1, 2])

    def test_zahlungsjahr_und_anteil(self):
        kern.buche(self.con, felder(zahlungsdatum="2026-12-30", brutto="99,99", anteil_pct="60"))
        self.assertEqual(kern.stand(self.con, 2026)["ausgaben"], 5999)
        self.assertEqual(kern.stand(self.con, 2027)["ausgaben"], 0)

    def test_abschreibung(self):
        for tag, erwartet in (("2027-03-01", [50000, 50000, 50001, 0]), ("2026-12-20", None)):
            f = felder(kategorie=kern.ANLAGE, brutto="1500,01", nutzungsdauer="3", zahlungsdatum=tag)
            f = {**f, "jahr": int(tag[:4])}
            teile = [kern.wirksam(f, f["jahr"] + i) for i in range(5)]
            self.assertEqual(sum(teile), 150001)
            if erwartet:
                self.assertEqual([round(x, -1) for x in teile[:3]], [50000] * 3)
            else:  # second half of the year: half, full, full, half
                self.assertAlmostEqual(teile[0], 25000, delta=1)
                self.assertAlmostEqual(teile[3], 25000, delta=1)
        self.assertEqual(kern.wirksam(f, 2020), 0)


class Warnungen(Basis):
    def schluessel(self):
        return {w[0] for w in kern.warnungen(self.con, REGELN, HEUTE, SEIT)}

    def test_schwellen(self):
        kern.buche(self.con, einnahme("4999,99"))
        self.assertFalse({k for k in self.schluessel() if k.startswith(("Gewinn", "Umsatz"))})
        kern.buche(self.con, einnahme("0,01"))
        self.assertIn("Gewinn-warnung-2027", self.schluessel())
        kern.buche(self.con, einnahme("1613,20"))  # exactly the limit is still fine
        self.assertNotIn("Gewinn-grenze-2027", self.schluessel())
        kern.buche(self.con, einnahme("0,01"))
        self.assertIn("Gewinn-grenze-2027", self.schluessel())
        self.assertIn("2027-07-01", [f["faellig_am"] for f in kern.fristen(self.con, REGELN, HEUTE, SEIT) if f["schluessel"].startswith("svs-meldung")])

    def test_umsatz(self):
        kern.buche(self.con, einnahme("44999,99"))
        kern.buche(self.con, felder(brutto="44000"))
        self.assertFalse({k for k in self.schluessel() if k.startswith(("Gewinn", "Umsatz"))})
        kern.buche(self.con, einnahme("0,01"))
        self.assertIn("Umsatz-warnung-2027", self.schluessel())

    def test_einmal_ohne_betraege(self):
        kern.buche(self.con, einnahme("6000"))
        for _ in range(2):
            kern.melde_neue(self.con, kern.warnungen(self.con, REGELN, HEUTE, SEIT, "Amt Muster melden"), self.sende)
        self.assertEqual(len([g for g in self.gesendet if "Gewinn" in g[0]]), 1)
        self.assertEqual(len([g for g in self.gesendet if "Amt Muster" in g[1]]), 1)
        self.assertIn("noch prüfen", str(self.gesendet))
        self.assertNotRegex(str(self.gesendet), r"6\.?000|Test")

    def test_ohne_eigene_erinnerung(self):
        kern.buche(self.con, einnahme("100"))
        self.assertFalse([k for k in self.schluessel() if "einnahme-" in k])

    def test_ntfy_aus(self):
        def kaputt(*_):
            raise OSError
        kern.buche(self.con, einnahme("6000"))
        w = kern.warnungen(self.con, REGELN, HEUTE, SEIT)
        self.assertRaises(OSError, kern.melde_neue, self.con, w, kaputt)
        self.assertGreater(kern.melde_neue(self.con, w, self.sende), 0)

    def test_fristen(self):
        namen = lambda: [f["name"] for f in kern.fristen(self.con, REGELN, HEUTE, SEIT)]
        self.assertIn("Einkommensteuererklärung elektronisch (E 1 mit Beilage) (2026)", namen())
        self.assertFalse([n for n in namen() if "Umsatzsteuer" in n])
        kern.buche(self.con, felder(rc="dienst", brutto="25"))
        self.assertEqual(kern.reverse_charge(self.con, 2027), {1: (2500, 500)})
        self.assertEqual(len([n for n in namen() if "Umsatzsteuer" in n]), 2)  # quarter 1 and the yearly return
        # a finished quarter comes back when a later receipt raises the tax
        q1 = lambda: next(f["schluessel"] for f in kern.fristen(self.con, REGELN, HEUTE, SEIT) if "2027-05-1" in f["faellig_am"] and "Umsatzsteuer" in f["name"])
        alt = q1()
        kern.buche(self.con, felder(rc="dienst", brutto="500", zahlungsdatum="2027-03-30"))
        self.assertNotEqual(alt, q1())
        # nothing from before the start of the business
        self.assertGreaterEqual(min(f["faellig_am"] for f in kern.fristen(self.con, REGELN, HEUTE, SEIT)), SEIT.isoformat())


class Auslandssteuer(Basis):
    def test_monat_der_leistung(self):
        kern.buche(self.con, felder(rc="dienst", brutto="100", zahlungsdatum="2027-04-02", leistungsdatum="2027-03-31"))
        self.assertEqual(kern.reverse_charge(self.con, 2027), {1: (10000, 2000)})
        kern.buche(self.con, felder(rc="dienst", brutto="50", zahlungsdatum="2027-01-05", leistungsdatum="2026-12-31"))
        self.assertEqual(kern.reverse_charge(self.con, 2026), {4: (5000, 1000)})
        kern.buche(self.con, felder(rc="dienst", brutto="10", zahlungsdatum="2027-03-20", leistungsdatum="2027-05-01"))  # paid in advance
        self.assertEqual(kern.reverse_charge(self.con, 2027), {1: (11000, 2200)})
        self.assertEqual(kern.stand(self.con, 2027)["ausgaben"], 16000)  # the income tax still goes by payment
        self.assertRaises(kern.Fehler, felder, rc="dienst", leistungsdatum="")


class Rechnungen(Basis):
    def neu(self):
        return kern.rechnung_entwurf(self.con, KUNDE, "Mai 2027", kern.parse_posten("IT-Hilfe | 1,5 | 50,00\nAnfahrt | 1 | 10"))

    def test_luckenlos(self):
        def kaputt(_):
            raise kern.Fehler("typst")
        a, b = self.neu(), self.neu()
        self.assertRaises(kern.Fehler, kern.rechnung_fest, self.con, a, kaputt, 14, HEUTE)
        self.assertEqual(kern.rechnung_fest(self.con, a, lambda r: None, 14, HEUTE)["nummer"], "2027-001")
        self.assertRaises(kern.Fehler, kern.rechnung_fest, self.con, a, lambda r: None, 14, HEUTE)
        self.assertEqual(kern.rechnung_fest(self.con, b, lambda r: None, 14, HEUTE)["nummer"], "2027-002")
        self.assertRaises(sqlite3.IntegrityError, self.con.execute, "DELETE FROM rechnung")
        self.assertRaises(sqlite3.IntegrityError, self.con.execute, "UPDATE rechnung SET summe_cent = 1")

    def test_gleichzeitig(self):
        ids = [self.neu() for _ in range(8)]

        def lauf(i):
            con = kern.oeffne(self.t / "firma.sqlite")
            kern.rechnung_fest(con, i, lambda r: None, 14, HEUTE)
            con.close()
        ts = [threading.Thread(target=lauf, args=(i,)) for i in ids]
        [t.start() for t in ts], [t.join() for t in ts]
        self.assertEqual(sorted(r[0] for r in self.con.execute("SELECT nummer FROM rechnung")), [f"2027-{i:03d}" for i in range(1, 9)])

    def test_bezahlt_offen_storno(self):
        a, b = self.neu(), self.neu()
        for i in (a, b):
            kern.rechnung_fest(self.con, i, lambda r: None, 14, date(2027, 5, 1))
        self.assertIn(f"offen-{a}", {w[0] for w in kern.warnungen(self.con, REGELN, HEUTE, SEIT)})
        buchung = kern.rechnung_bezahlt(self.con, a, "2027-05-20", HEUTE)
        self.assertEqual(kern.stand(self.con, 2027)["umsatz"], 8500)
        kern.storniere(self.con, buchung)
        self.assertEqual(self.con.execute("SELECT status FROM rechnung WHERE id = ?", (a,)).fetchone()[0], "offen")
        s = kern.rechnung_storno(self.con, b, lambda r: None, HEUTE)
        self.assertEqual((s["nummer"], s["summe_cent"]), ("2027-003", -8500))

    def test_iban(self):
        p = self.t / "firma.toml"
        kopf = 'name="A"\nfach="B"\nstrasse="C"\nort="D"\nmail="e@example.org"\n'
        for iban, ok in (("AT611904300234573201", True), ("AT611904300234573202", False), ("AT__ ____", False), ("", False)):
            p.write_text(kopf + f'iban="{iban}"\n')
            if ok:
                self.assertEqual(rechnung.firma(p)["iban"], "AT61 1904 3002 3457 3201")
            else:
                self.assertRaises(kern.Fehler, rechnung.firma, p)

    @unittest.skipUnless(shutil.which("typst"), "typst fehlt")
    def test_pdf(self):
        (self.t / "firma.toml").write_text('name="Erika #Muster"\nfach="IT"\nstrasse="Weg 1"\nort="1010 Wien"\nmail="e@example.org"\niban="AT611904300234573201"\n')
        r = kern.rechnung_fest(self.con, self.neu(), rechnung.setzer(self.t / "firma.toml", self.t / "rechnungen"), 14, HEUTE)
        self.assertEqual((self.t / "rechnungen" / f"{r['nummer']}.pdf").read_bytes()[:4], b"%PDF")


class Vorschlaege(Basis):
    def test_drei_belege(self):
        p = Papier([BON, PDF, AUSLAND])
        antworten = {BON: A_BON, PDF: A_PDF, AUSLAND: A_AUS}
        self.assertEqual(ki.lauf(self.con, p, "", self.sende, lambda _, t: antworten[t]), 3)
        w = [json.loads(r[0]) for r in self.con.execute("SELECT werte FROM vorschlag ORDER BY id")]
        self.assertEqual([(x["zahlungsdatum"], x["brutto"], x["lieferant"], x["rc"]) for x in w], [
            ("2027-01-12", "9,90", "PAPIERLADEN MUSTER", "nein"),
            ("2027-02-05", "12,00", "Hosting Beispiel GmbH", "nein"),
            ("2027-03-03", "25,00", "Cloud Sample Ltd", "pruefen")])
        self.assertEqual(ki.lauf(self.con, p, "", self.sende, lambda _, t: self.fail("schon erledigt")), 0)

    def test_nie_raten(self):
        for feld, wert, zitat in (("brutto", "99.00", "Summe EUR 9,90"), ("brutto", "99.00", "Summe EUR 99,00"), ("lieferant", "Erfunden AG", "Erfunden AG"),
                                  ("rechnungsdatum", "2027-01-13", "12.01.2027"), ("brutto", "9.90", "")):
            w, u, _ = ki.pruefe(A_BON | {feld: {"wert": wert, "zitat": zitat}}, BON)
            self.assertIsNone(w[feld], (feld, wert))
            self.assertIn(feld, u)

    def test_faelligkeit_ist_keine_zahlung(self):
        text = PDF.replace("Bezahlt am 05.02.2027 per Kreditkarte\n", "")
        w, u, _ = ki.pruefe(A_PDF | {"zahlungsdatum": {"wert": "2027-02-17", "zitat": "Zahlbar bis 17.02.2027"}}, text)
        self.assertIsNone(w["zahlungsdatum"])
        self.assertIn("zahlungsdatum", u)

    def test_bezahlt_zeilen(self):
        for text, zitat, ok in (("Bezahlt am\n05.02.2027", "05.02.2027", True), ("Fällig am\n05.02.2027", "05.02.2027", False),
                                ("Zahlbar bis 05.02.2027\nBezahlt am 05.02.2027", "Bezahlt am 05.02.2027", True),
                                ("Bezahlt wird per Bank\nFällig: 05.02.2027", "05.02.2027", False), ("Datum 05.02.2027", "05.02.2027", False)):
            self.assertEqual(ki.ist_bezahlt(text, zitat), ok, text)

    def test_fremdwaehrung(self):
        w, u, _ = ki.pruefe(A_AUS | {"brutto": {"wert": "25.00", "zitat": "Amount due $25.00"}}, AUSLAND.replace("25.00 EUR", "$25.00"))
        self.assertIsNone(w["brutto"])
        self.assertIn("Fremdwährung", u["brutto"])

    def test_inland_nur_mit_beweis(self):
        ohne = PDF.replace("UID: ATU87654321\n", "")
        for text, rc in ((PDF, "nein"), (ohne, "pruefen"), (ohne + "USt-IdNr. DE 812 871 812\n", "pruefen"), (ohne + "Larnaca, Cyprus\n", "pruefen"),
                         (ohne + "Kunde: 1010 Wien, Austria\n", "pruefen")):
            w, u, _ = ki.pruefe(A_PDF, text)
            self.assertEqual((w["rc"], "rc" in u), (rc, rc != "nein"), text)

    def test_netto_faellt_auf(self):
        text = "Hosting Beispiel GmbH\nSumme netto 10,00\nUSt 20% 2,00\nGesamtbetrag 12,00\n"
        for wert, zitat, sicher in (("10.00", "Summe netto 10,00", False), ("12.00", "Gesamtbetrag 12,00", True)):
            self.assertEqual("brutto" not in ki.pruefe(A_PDF | {"brutto": {"wert": wert, "zitat": zitat}}, text)[1], sicher)

    def test_ein_beleg_haelt_die_anderen_nicht_auf(self):
        class Weg(Papier):
            def dokument(self, i):
                if i == 1:
                    raise urllib.error.HTTPError("", 404, "", {}, None)
                return super().dokument(i)

        def fragen(_, text):
            if text == PDF:
                raise ValueError
            return A_BON
        self.assertEqual(ki.lauf(self.con, Weg([BON, PDF, BON]), "", self.sende, fragen), 2)
        self.assertEqual([r[0] for r in self.con.execute("SELECT status FROM vorschlag ORDER BY id")], ["abgelegt", "offen", "offen"])

    def test_vorbuchung(self):
        kern.buche(self.con, felder(lieferant="hosting beispiel gmbh", anteil_pct="70", kategorie="Werbung"))
        ki.lauf(self.con, Papier([PDF]), "", self.sende, lambda *_: A_PDF)
        w, u = (json.loads(x) for x in self.con.execute("SELECT werte, unsicher FROM vorschlag").fetchone())
        self.assertEqual((w["anteil_pct"], w["kategorie"]), ("70", "Werbung"))
        self.assertIn("letzten Buchung", u["anteil_pct"])

    def test_ki_weg_und_archiv(self):
        def weg(*_):
            raise OSError
        ki.lauf(self.con, Papier([BON, PDF], {2: [1]}), "", self.sende, weg)
        self.assertEqual([r[0] for r in self.con.execute("SELECT status FROM vorschlag")], ["wartet-ki", "abgelegt"])
        ki.lauf(self.con, Papier([BON, PDF], {2: [1]}), "", self.sende, lambda *_: None)  # card busy
        self.assertEqual(ki.lauf(self.con, Papier([BON, PDF], {2: [1]}), "", self.sende, lambda *_: A_BON), 1)

    def test_kaputte_antwort(self):
        for a in ({}, {"brutto": None}, {"brutto": "12"}, {"kategorie": 5}):
            w, u, _ = ki.pruefe(a, BON)
            self.assertIsNone(w["brutto"])


class Post(Basis):
    def mail(self, ordner, name, von="a@example.org", an="x@example.org", anhang=None, text="Hallo", mid=None, betreff="Test", tage=0, **kopf):
        m = EmailMessage()
        m["From"], m["To"], m["Subject"] = von, an, betreff
        m["Date"] = datetime.now(timezone.utc) - timedelta(days=tage)
        if mid != "":
            m["Message-ID"] = mid or f"<{name}@example.org>"
        for k, v in kopf.items():
            m[k.replace("_", "-")] = v
        m.set_content(text)
        if anhang:
            m.add_attachment(anhang[1], maintype="application", subtype="octet-stream", filename=anhang[0])
        p = self.t / "Maildir" / (ordner if "/" in ordner else "konto/" + ordner) / "cur"
        p.mkdir(parents=True, exist_ok=True)
        (p / f"{name}:2,S").write_bytes(m.as_bytes())

    def lauf(self):
        for d in ("eingang", "hinweise", "tmp"):
            (self.t / d).mkdir(exist_ok=True)
        post.lauf(self.t / "Maildir", self.t / "eingang", self.t / "hinweise", self.t / "tmp", self.t / "stand", self.t / "mail.toml")
        return sorted(re.sub(r"^[0-9a-f]{12}-", "", p.name) for p in (self.t / "eingang").iterdir()), len(list((self.t / "hinweise").iterdir()))

    def test_nur_firma(self):
        self.mail("Firma", "1", anhang=("../../böse rechnung.pdf", b"%PDF-1"))
        self.mail("Firma", "2", text="Ihre Zahlung über 12,00 €")
        self.mail("INBOX", "3", anhang=("privat.pdf", b"%PDF-2"))
        self.mail("Freunde", "4", anhang=("privat2.pdf", b"%PDF-3"))
        self.mail("Firma", "5", anhang=("virus.exe", b"MZ"))
        self.assertEqual(self.lauf(), (["böse rechnung.pdf", "mail.txt", "mail.txt"], 0))
        for p in (self.t / "eingang").iterdir():
            p.unlink()  # consumed by Paperless
        self.assertEqual(self.lauf()[0], [])

    def test_adresse_und_behoerde(self):
        (self.t / "mail.toml").write_text('empfaenger = ["Office@example.at"]')
        self.mail("INBOX", "1", an="office@example.at", anhang=("rechnung.pdf", b"%PDF-1"))
        self.mail("INBOX", "2", von="Amt <noreply@news.svs.at>")
        self.mail("INBOX", "3", von="x@svs.at.example.org")
        self.mail("INBOX", "4", von="x@notbmf.gv.at")
        self.assertEqual(self.lauf(), (["rechnung.pdf"], 1))
        self.assertEqual(self.lauf()[1], 1)

    def rein(self):
        """Mail job, then the intake of the page: {subject: row}."""
        self.lauf()
        kern.post_rein(self.con, self.t / "hinweise", self.t / "post")
        self.assertEqual(list((self.t / "hinweise").iterdir()), [])
        return {r["betreff"]: dict(r) for r in self.con.execute("SELECT * FROM post")}

    def test_eine_mail_ein_eintrag(self):
        amt = "Amt Muster <post@amt.wien.gv.at>"
        for ordner in ("INBOX", "zweites/INBOX"):
            self.mail(ordner, "1", von=amt, mid="<gleich@wien.gv.at>", betreff="Bescheid", tage=3)
            self.mail(ordner, "2", von=amt, mid="", betreff="Ohne Kennung", tage=3)
        # the two copies without an id left the sender in the same second
        kopie = next((self.t / "Maildir/konto/INBOX/cur").glob("2:*"))
        (self.t / "Maildir/zweites/INBOX/cur" / kopie.name).write_bytes(kopie.read_bytes())
        for _ in range(2):
            p = self.rein()
            self.assertEqual(self.con.execute("SELECT count(*) FROM post").fetchone()[0], 2)
        self.assertEqual(sorted(p), ["Bescheid", "Ohne Kennung"])
        self.assertEqual((p["Bescheid"]["datum"], p["Bescheid"]["konto"], p["Bescheid"]["art"]),
                         ((date.today() - timedelta(days=3)).isoformat(), "konto", "tun"))

    def test_einordnen(self):
        postkorb = "Verständigung\n\n   Absender\n\n     Amt Muster\n\n   Ende der Abholfrist\n\n   01.03.2027 um 24.00 Uhr\n"
        self.mail("INBOX", "1", von="noreply_meinpostkorb@brz.gv.at", betreff="Postkorb", text=postkorb, anhang=("Formular.pdf", b"%PDF-F"))
        self.mail("INBOX", "2", von="a@amt.wien.gv.at", betreff="AW: Antrag", Auto_Submitted="auto-generated", X_Auto_Response_Suppress="All")
        self.mail("INBOX", "3", von="a@amt.wien.gv.at", betreff="Automatische Antwort: Antrag")
        self.mail("INBOX", "4", von="Stadt Wien Formularserver <noreply@wien.gv.at>", betreff="Antrag Muster")
        self.mail("INBOX", "5", von="Mein Wien <noreply@wien.gv.at>", betreff="Neue Nachricht für Sie")
        self.mail("INBOX", "6", von="FinanzOnline@bmf.gv.at", betreff="Sicherheitsbenachrichtigung FinanzOnline")
        self.mail("INBOX", "7", von="FinanzOnline@bmf.gv.at", betreff="Zustellung", Auto_Submitted="auto-generated")
        p = self.rein()
        self.assertEqual({k: v["art"] for k, v in p.items()}, {
            "Postkorb": "tun", "AW: Antrag": "ruhig", "Automatische Antwort: Antrag": "ruhig", "Antrag Muster": "ruhig",
            "Neue Nachricht für Sie": "tun", "Sicherheitsbenachrichtigung FinanzOnline": "tun", "Zustellung": "tun"})
        self.assertIn("Dokument von Amt Muster, abholbar bis 01.03.2027", p["Postkorb"]["tun"])
        self.assertIn("DataBox", p["Zustellung"]["tun"])
        (name, datei), = json.loads(p["Postkorb"]["anhaenge"])
        self.assertEqual((name, (self.t / "post" / datei).read_bytes()), ("Formular.pdf", b"%PDF-F"))

    def test_alte_mail(self):
        """The archive gives every file the day of the sync, so only the date inside the mail counts."""
        (self.t / "mail.toml").write_text('empfaenger = ["office@example.at"]')
        self.mail("INBOX", "1", von="a@svs.at", betreff="Uralt", tage=300, an="office@example.at", anhang=("alt.pdf", b"%PDF-1"))
        self.assertEqual(self.lauf(), ([], 0))

    def test_alte_eintraege_bekommen_inhalt(self):
        """Notes of the first version held no subject: they get it once, keep their key and stay open."""
        self.mail("INBOX", "1", von="a@svs.at", betreff="Alt mit Kennung", tage=300)
        self.mail("INBOX", "2", von="a@svs.at", betreff="Alt ohne Kennung", tage=300, mid="")
        k = [hashlib.sha256(x.encode()).hexdigest() for x in ("<1@example.org>", "konto/INBOX/2")]
        (self.t / "stand").write_text("".join(f"amtid:{x}\n" for x in k) + "konto/INBOX/1\nkonto/INBOX/2\n")
        for x in k:
            kern.neue_frist(self.con, "amt-" + x[:16], "Neue Mail von SVS: Bescheid prüfen", HEUTE)
        kern.neue_frist(self.con, "amt-ohne-mail", "Neue Mail von SVS: Bescheid prüfen", HEUTE)
        p = self.rein()
        self.assertEqual({r["schluessel"]: r["art"] for r in p.values()}, {"amt-" + x[:16]: "alt" for x in k})
        offen = [f["schluessel"] for f in kern.fristen(self.con, REGELN, HEUTE, SEIT) if f["schluessel"].startswith("amt-")]
        self.assertEqual(offen, ["amt-ohne-mail"])  # nothing disappears without a row that replaces it
        self.assertEqual(self.con.execute("SELECT count(*) FROM erledigt").fetchone()[0], 0)

    def test_kaputter_zeichensatz(self):
        self.mail("INBOX", "1", von="a@svs.at", betreff="Kaputt", text="Grüße")
        d = next((self.t / "Maildir/konto/INBOX/cur").iterdir())
        d.write_bytes(d.read_bytes().replace(b'charset="utf-8"', b'charset="gibtsnicht"'))
        self.assertIn("Kaputt", self.rein())

    def test_push_nur_wenn_was_zu_tun_ist(self):
        self.mail("INBOX", "1", von="Geheimer Name <a@svs.at>", betreff="Geheimer Betreff")
        self.mail("INBOX", "2", von="a@svs.at", betreff="Automatische Antwort: x")
        self.rein()
        for _ in range(2):
            kern.melde_neue(self.con, kern.post_meldungen(self.con), self.sende)
        self.assertEqual([t for t, _ in self.gesendet], ["Neue Mail von SVS"])
        self.assertNotIn("Geheim", str(self.gesendet))


class Soap(http.server.BaseHTTPRequestHandler):
    rufe, login_rc, eintraege = [], "0", []

    def do_POST(self):
        k = self.rfile.read(int(self.headers["Content-Length"])).decode()
        a = self.headers["SOAPAction"].strip('"')
        type(self).rufe.append((a, k))
        ns = databox.SESSION_NS if a in ("login", "logout") else databox.DATABOX_NS
        innen = f"<rc>{self.login_rc if a == 'login' else 0}</rc><msg>Test</msg>"
        if a == "login":
            innen = "<id>SITZUNG0001</id>" + innen
        if a == "getDatabox":
            innen += "".join(f"<result><stnr/><name>x</name><anbringen>B</anbringen><fileart>PDF</fileart><ts_zust>2027-05-30T08:00:00.000+02:00</ts_zust>"
                             f"<applkey>{i}</applkey><filebez>f</filebez><status/><betreff>Testbescheid</betreff></result>" for i in self.eintraege)
        if a == "getDataboxEntry":
            innen += f"<result>{base64.b64encode(b'%PDF-test').decode()}</result>"
        out = f'<s:Envelope xmlns:s="{databox.SOAP}"><s:Body><{a}Response xmlns="{ns}">{innen}</{a}Response></s:Body></s:Envelope>'.encode()
        self.send_response(200)
        self.send_header("Content-Length", str(len(out)))
        self.end_headers()
        self.wfile.write(out)

    def log_message(self, *_):
        pass


def server(handler):
    s = http.server.ThreadingHTTPServer(("127.0.0.1", 0), handler)
    threading.Thread(target=s.serve_forever, daemon=True).start()
    return s, f"http://127.0.0.1:{s.server_port}"


class DataBox(Basis):
    def setUp(self):
        super().setUp()
        Soap.rufe, Soap.login_rc, Soap.eintraege = [], "0", ["k1", "k2"]
        s, url = server(Soap)
        self.addCleanup(s.server_close)
        self.addCleanup(s.shutdown)
        self.box = databox.Databox({"tid": "t", "benid": "b", "pin": "p&<", "herstellerid": "h"}, url, url)

    def test_liste_und_klick(self):
        jetzt = datetime(2027, 6, 1, 7)
        self.assertEqual([databox.lauf(self.con, self.box, self.sende, jetzt) for _ in range(2)], [2, 0])
        self.assertEqual({a for a, _ in Soap.rufe}, {"login", "getDatabox", "logout"})  # nothing fetched, nothing marked as read
        k = next(k for a, k in Soap.rufe if a == "getDatabox")
        self.assertIn("2027-05-25T07:00:00", k)
        self.assertEqual(len(self.gesendet), 1)
        p = Papier()
        databox.hole(self.con, self.box, "k1", self.sende, self.t / "databox")
        weg = Papier()
        weg.hochladen = lambda *_: (_ for _ in ()).throw(OSError())
        self.assertRaises(OSError, databox.lade_hoch, self.con, weg, self.t / "databox")
        for _ in range(2):
            databox.lade_hoch(self.con, p, self.t / "databox")
        self.assertEqual(len(p.hoch), 1)
        self.assertEqual(p.hoch[0][1:], (b"%PDF-test", "Behörde"))
        self.assertEqual(next((self.t / "databox").iterdir()).read_bytes(), b"%PDF-test")
        self.assertRaises(kern.Fehler, databox.hole, self.con, self.box, "k1", self.sende, self.t / "databox")

    def test_luecke_nach_pause(self):
        databox.lauf(self.con, self.box, self.sende, datetime(2027, 6, 1, 7))
        Soap.rufe = []
        databox.lauf(self.con, self.box, self.sende, datetime(2027, 6, 18, 7))
        von = [re.search(r"ts_zust_von>([^<]+)", k)[1][:10] for a, k in Soap.rufe if a == "getDatabox"]
        self.assertEqual(von, ["2027-05-31", "2027-06-07", "2027-06-14"])

    def test_fehler_stoppt(self):
        Soap.login_rc = "-4"
        for _ in range(3):
            databox.lauf(self.con, self.box, self.sende)
        self.assertEqual([a for a, _ in Soap.rufe], ["login"])  # one try, no lock-out
        self.assertEqual(len(self.gesendet), 1)


class Abschluss(Basis):
    def test_werte_und_export(self):
        kern.buche(self.con, einnahme("10000"))
        kern.buche(self.con, felder(brutto="1000", anteil_pct="60", kategorie="Reparatur"), 1)
        kern.buche(self.con, felder(brutto="160", kategorie="SVS (Pflichtversicherung)"))
        kern.buche(self.con, felder(brutto="100", kategorie="Werbung"))
        a = kern.abschluss(self.con, REGELN, 2027)
        self.assertEqual(a["kz"]["E 1a"], {"9040": 1000000, "9050": 0, "9200": 10000, "9225": 16000, "9230": 60000})
        self.assertEqual(a["kz"]["E 1a-K"], {"9040": 1000000, "9050": 0, "9225": 16000, "9230": 70000})
        self.assertEqual((a["beilage_voll"], a["voll"]["gewinn"], a["voll"]["freibetrag"]), ("E 1a-K", 914000, 137100))
        self.assertEqual((a["pauschal"]["pauschale"], a["pauschal"]["gewinn"]), (200000, 784000))
        kern.buche(self.con, felder(brutto="1300", kategorie=kern.OEFFI, anteil_pct="50"))
        self.assertRaises(kern.Fehler, felder, kategorie=kern.OEFFI, anteil_pct="100")
        a = kern.abschluss(self.con, REGELN, 2027)["pauschal"]
        self.assertEqual((a["kz"]["9165"], a["gewinn"]), (65000, 719000))
        z = io.BytesIO()
        export.paket(self.con, REGELN, 2027, Papier([PDF]), self.t, z)
        with zipfile.ZipFile(z) as p:
            self.assertEqual(len([n for n in p.namelist() if n.startswith("belege/")]), 1)
            self.assertIn("600,00 €", p.read("buchungen.csv").decode("utf-8-sig"))
            self.assertEqual(len(p.read("SHA256SUMS").decode().splitlines()), len(p.namelist()) - 1)

    def test_alle_kategorien_haben_namen(self):
        self.assertLessEqual({n for ks in kern.KATEGORIEN.values() for p in ks.values() for n in p}, set(kern.KZ_NAMEN))


class Login(http.server.BaseHTTPRequestHandler):
    """Paperless stand-in for the session check."""

    def do_GET(self):
        wer = {"sessionid=gut": "chefin", "sessionid=fremd": "gast"}.get(self.headers.get("Cookie"))
        out = json.dumps({"user": {"username": wer}}).encode()
        self.send_response(200 if wer else 401)
        self.send_header("Content-Length", str(len(out)))
        self.end_headers()
        self.wfile.write(out)

    def log_message(self, *_):
        pass


class Bleib(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, *_):
        return None


class Seite(Basis):
    def setUp(self):
        super().setUp()
        s, url = server(Login)
        p = Papier([BON])
        p.url = url
        z = web.Zentrale(lambda: kern.oeffne(self.t / "firma.sqlite"), REGELN, p, self.t, "chefin", "https://firma.test", self.sende)
        self.z = z
        w, self.url = server(web.macher(z))
        for x in (s, w):
            self.addCleanup(x.server_close)
            self.addCleanup(x.shutdown)
        ki.lauf(self.con, p, "", self.sende, lambda *_: A_BON)

    def hole(self, pfad, cookie="sessionid=gut", daten=None, ursprung="https://firma.test"):
        req = urllib.request.Request(self.url + pfad, data=None if daten is None else urllib.parse.urlencode(daten).encode(),
                                     headers={"Cookie": cookie, "Origin": ursprung})
        try:
            with urllib.request.build_opener(Bleib).open(req) as r:
                return r.status, r.read().decode(), ""
        except urllib.error.HTTPError as f:
            return f.code, "", f.headers.get("Location")

    def test_nur_besitzer(self):
        for cookie in ("", "sessionid=fremd", "sessionid=falsch"):
            for pfad in ("/zentrale/", "/", "/zentrale/export?jahr=2027", "/zentrale/gibtsnicht"):
                self.assertEqual(self.hole(pfad, cookie)[::2], (302, "/accounts/login/?next=/zentrale/"))
            self.assertEqual(self.hole("/zentrale/manuell", cookie, {"art": "ausgabe"})[0], 302)
        self.assertEqual(self.hole("/zentrale/ablegen", daten={"id": 1}, ursprung="https://boese.test")[0], 403)

    def test_ein_klick(self):
        html = self.hole("/zentrale/")[1]
        self.assertIn("PAPIERLADEN MUSTER", html)
        w = json.loads(self.con.execute("SELECT werte FROM vorschlag").fetchone()[0])
        w = {k: v for k, v in w.items() if v} | {"id": 1}
        code, _, ort = self.hole("/zentrale/bestaetigen", daten=w)  # share and category are still empty
        self.assertEqual(code, 303)
        self.assertIn("Anteil", urllib.parse.unquote_plus(ort))
        # the clock of the test host decides whether the payment day is in the past
        w |= {"anteil_pct": "50", "kategorie": "Material, Waren", "zahlungsdatum": "2026-12-20"}
        self.assertEqual(self.hole("/zentrale/bestaetigen", daten=w)[2], "/zentrale/")
        self.assertEqual(self.hole("/zentrale/bestaetigen", daten=w)[2].partition("?")[0], "/zentrale/")  # double click
        self.assertEqual([tuple(r) for r in self.con.execute("SELECT brutto_cent, anteil_pct, paperless_id FROM buchung")], [(990, 50, 1)])

    def test_post(self):
        (self.t / "post").mkdir()
        (self.t / "post/a.pdf").write_bytes(b"%PDF-a")
        for k, art, betreff in (("amt-1", "tun", "Bitte <b>antworten</b>"), ("amt-2", "ruhig", "Auto 1"), ("amt-3", "ruhig", "Auto 2"), ("amt-4", "alt", "Von früher")):
            self.con.execute("INSERT INTO post VALUES (?, 'SVS', 'Amt', 'konto', ?, '2026-12-21', ?, 'Mail lesen.', 'Text der <i>Mail</i>', ?)",
                             (k, betreff, art, json.dumps([["Brief.pdf", "a.pdf"]] if k == "amt-1" else [])))
        html = self.hole("/zentrale/")[1]
        for x in ("Post von Ämtern (1)", "Bitte &lt;b&gt;antworten&lt;/b&gt;", "21.12.2026", "konto", "Mail lesen.", "Text der &lt;i&gt;Mail&lt;/i&gt;",
                  "Nichts zu tun (2)", "Ältere Mails (1)", "Brief.pdf"):
            self.assertIn(x, html)
        self.assertEqual(self.hole("/zentrale/anhang?post=amt-1&nr=0")[1], "%PDF-a")
        for q in ("post=amt-1&nr=1", "post=amt-1&nr=-1", "post=amt-9&nr=0", "post=amt-1&nr=x", ""):
            self.assertEqual(self.hole("/zentrale/anhang?" + q)[0], 404, q)
        self.assertEqual(self.hole("/zentrale/anhang?post=amt-1&nr=0", "sessionid=fremd")[0], 302)
        self.hole("/zentrale/post-fertig", daten={"schluessel": "amt-2 amt-3"})  # both of the group, with one click
        html = self.hole("/zentrale/")[1]
        self.assertIn("Post von Ämtern (1)", html)
        self.assertNotIn("Nichts zu tun (", html)
        self.assertIn("Erledigte Mails (2)", html)
        self.hole("/zentrale/post-doch", daten={"schluessel": "amt-2"})
        self.assertIn("Nichts zu tun (1)", self.hole("/zentrale/")[1])

    def test_weggelegt_kommt_zurueck(self):
        self.hole("/zentrale/ablegen", daten={"id": 1})
        self.assertNotIn("PAPIERLADEN", self.hole("/zentrale/")[1])
        self.assertIn("Doch buchen", self.hole("/zentrale/buchungen")[1])
        self.hole("/zentrale/doch", daten={"id": 1})
        self.assertIn("PAPIERLADEN", self.hole("/zentrale/")[1])

    def test_tippfehler_in_firma_toml(self):
        p = self.t / "firma.toml"
        for text in ('seit = "19.12.2026"', 'seit = "2026-12-19', "name = 5"):
            p.write_text(text)
            code, html, _ = self.hole("/zentrale/")
            self.assertEqual(code, 200)
            self.assertIn("firma.toml", html)
            self.assertIn("firma.toml prüfen", {w[1] for w in self.z.warnungen(self.con)})
        p.write_text('seit = "2026-12-19"\nbei_einnahme = "Amt Muster"')
        self.assertEqual(self.z.konfig(), (date(2026, 12, 19), "Amt Muster", ""))
        self.assertNotIn("firma.toml", self.hole("/zentrale/")[1])

    def test_eingabe_bleibt_und_ist_harmlos(self):
        self.hole("/zentrale/bestaetigen", daten={"id": 1, "lieferant": '"><script>x</script>'})
        html = self.hole("/zentrale/")[1]
        self.assertNotIn("<script>x", html)
        self.assertIn("&lt;script&gt;x", html)

    def test_alle_seiten(self):
        for p in ("", "buchungen", "rechnungen", "jahr?jahr=2026", "buchungen?jahr=2026"):
            self.assertEqual(self.hole("/zentrale/" + p)[0], 200, p)
        self.assertEqual(self.hole("/zentrale/jahr?jahr=2035")[0], 400)


if __name__ == "__main__":
    unittest.main()
