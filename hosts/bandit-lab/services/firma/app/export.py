"""Year-end package: all bookings and invoices as CSV, every document as original, checksums for all files."""
import csv
import hashlib
import io
import json
import re
import zipfile

import kern


def _csv(kopf, zeilen):
    s = io.StringIO()
    w = csv.writer(s, delimiter=";")
    w.writerow(kopf)
    w.writerows(zeilen)
    return s.getvalue().encode("utf-8-sig")


def paket(con, regeln, jahr, papier, rechnungen, ziel):
    """Writes the zip to the file object `ziel`; a missing document is an error, not a gap in the package."""
    summen = {}
    with zipfile.ZipFile(ziel, "w", zipfile.ZIP_DEFLATED) as z:
        def rein(name, inhalt):
            z.writestr(name, inhalt)
            summen[name] = hashlib.sha256(inhalt).hexdigest()

        zeilen = []
        # assets of earlier years still count this year, so their documents belong in the package
        for b in con.execute("SELECT * FROM buchung WHERE jahr = ? OR (jahr < ? AND nutzungsdauer IS NOT NULL) ORDER BY jahr, lfd", (jahr, jahr)):
            w = kern.wirksam(b, jahr)
            if b["jahr"] != jahr and not w:
                continue
            datei = ""
            if b["paperless_id"]:
                endung = {b"%PDF": "pdf", b"\x89PNG": "png", b"\xff\xd8\xff\xe0": "jpg", b"\xff\xd8\xff\xe1": "jpg"}
                inhalt = papier.original(b["paperless_id"])
                name = re.sub(r"[^\w\-]+", "_", b["lieferant"])[:40]
                datei = f"belege/{b['jahr']}-{b['lfd']:03d}_{b['zahlungsdatum']}_{name}.{endung.get(inhalt[:4], 'bin')}"
                rein(datei, inhalt)
            nr = kern.KATEGORIEN[b["art"]][b["kategorie"]]
            zeilen.append([f"{b['jahr']}-{b['lfd']:03d}", b["zahlungsdatum"], b["art"], kern.euro(b["brutto_cent"]), b["anteil_pct"], kern.euro(w),
                           b["lieferant"], b["kategorie"], *nr, b["rc"], b["notiz"], datei])
        rein("buchungen.csv", _csv(["Nr", "Zahlungsdatum", "Art", "Brutto", "Beruflich %", f"Zählt {jahr}", "Name", "Kategorie", "KZ E 1a", "KZ E 1a-K",
                                    "Auslandsrechnung", "Notiz", "Datei"], zeilen))
        reihen = []
        for r in con.execute("SELECT * FROM rechnung WHERE nummer LIKE ? ORDER BY nummer", (f"{jahr}-%",)):
            rein(f"rechnungen/{r['nummer']}.pdf", (rechnungen / f"{r['nummer']}.pdf").read_bytes())
            reihen.append([r["nummer"], r["datum"], r["kunde"].splitlines()[0], kern.euro(r["summe_cent"]), r["status"]])
        rein("rechnungen.csv", _csv(["Nummer", "Datum", "Kunde", "Summe", "Status"], reihen))
        rein("werte.json", json.dumps(kern.abschluss(con, regeln, jahr), ensure_ascii=False, indent=1).encode())
        z.writestr("SHA256SUMS", "".join(f"{s}  {n}\n" for n, s in sorted(summen.items())))
    return len(summen)
