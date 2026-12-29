"""Money, bookings, invoices, limits, deadlines and the year-end figures. No network in here."""
import base64
import calendar
import json
import re
import sqlite3
import tomllib
from datetime import date, datetime, timedelta
from decimal import ROUND_HALF_UP, Decimal
from pathlib import Path

HIER = Path(__file__).resolve().parent
# category -> (number in E 1a, number in E 1a-K)
KATEGORIEN = {
    "einnahme": {
        "Leistungen": ("9040", "9040"),
        "Übrige Einnahmen": ("9090", "9090"),
    },
    "ausgabe": {
        "Software, Cloud, KI": ("9230", "9230"),
        "Telefon, Internet": ("9230", "9230"),
        "Büro, Porto, Bank, Versicherung": ("9230", "9230"),
        "Reparatur": ("9230", "9230"),
        "Gerät bis zur GWG-Grenze": ("9130", "9130"),
        "Anlage (Abschreibung)": ("9130", "9130"),
        "Material, Waren": ("9100", "9100"),
        "Fremdleistung": ("9110", "9110"),
        "Reise, Fahrt": ("9160", "9160"),
        "Öffi-Zeitkarte (50 %)": ("9165", "9165"),
        "Miete, Leasing": ("9180", "9180"),
        "Lizenzgebühren, Provision": ("9190", "9230"),
        "Werbung": ("9200", "9230"),
        "Zinsen": ("9220", "9220"),
        "SVS (Pflichtversicherung)": ("9225", "9225"),
        "Übrige Ausgaben": ("9230", "9230"),
    },
}
ANLAGE, GWG, OEFFI = "Anlage (Abschreibung)", "Gerät bis zur GWG-Grenze", "Öffi-Zeitkarte (50 %)"
KZ_NAMEN = {
    "9040": "Erlöse aus Leistungen", "9050": "Erlöse laut Mitteilung § 109a", "9090": "Übrige Betriebseinnahmen",
    "9100": "Waren, Rohstoffe, Hilfsstoffe", "9110": "Fremdpersonal und Fremdleistungen",
    "9130": "AfA und geringwertige Wirtschaftsgüter", "9160": "Reise- und Fahrtspesen",
    "9165": "50 % Öffi-Zeitkarte", "9180": "Miete, Pacht, Leasing", "9190": "Provisionen, Lizenzgebühren",
    "9200": "Werbung, Repräsentation", "9220": "Zinsen", "9225": "Eigene Pflichtversicherung",
    "9230": "Übrige Betriebsausgaben",
}


class Fehler(Exception):
    """Something the owner can fix; the text is shown as it is."""


# ---------- money and dates ----------
def cent(text):
    """1234.56, 1234,56 and 1.234,56 -> cents. Ambiguous input such as 1.234 is an error (rule from firma-stand)."""
    t = str(text).replace("€", "").strip()
    if re.fullmatch(r"\d{1,3}(\.\d{3})+,\d{1,2}", t):
        t = t.replace(".", "")
    elif not re.fullmatch(r"\d+([.,]\d{1,2})?", t):
        raise Fehler(f"Betrag unklar: '{text}' (richtig z. B. 1234,56, ohne Minus)")
    return int(Decimal(t.replace(",", ".")) * 100)


def euro(c):
    s = f"{abs(c) // 100:,}".replace(",", ".") + f",{abs(c) % 100:02d} €"
    return "-" + s if c < 0 else s


def runde(d):
    return int(Decimal(d).quantize(Decimal(1), ROUND_HALF_UP))


def tag(text):
    try:
        if not re.fullmatch(r"\d{4}-\d{2}-\d{2}", str(text)):
            raise ValueError
        return date.fromisoformat(text)
    except ValueError:
        raise Fehler(f"Datum unklar: '{text}' (richtig: JJJJ-MM-TT)") from None


def deutsch(iso):
    d = iso if isinstance(iso, date) else date.fromisoformat(iso[:10])
    return d.strftime("%d.%m.%Y")


def monat_spaeter(d):
    j, m = (d.year + 1, 1) if d.month == 12 else (d.year, d.month + 1)
    return date(j, m, min(d.day, calendar.monthrange(j, m)[1]))


def jetzt():
    return datetime.now().isoformat(timespec="seconds")


# ---------- database and rules ----------
def oeffne(pfad):
    con = sqlite3.connect(pfad, timeout=30, isolation_level=None)  # transactions are explicit (Sperre)
    con.row_factory = sqlite3.Row
    con.execute("PRAGMA foreign_keys = ON")
    con.executescript((HIER / "schema.sql").read_text(encoding="utf-8"))
    return con


class Sperre:
    """with Sperre(con): one write transaction, rolled back on any error."""

    def __init__(self, con):
        self.con = con

    def __enter__(self):
        self.con.execute("BEGIN IMMEDIATE")

    def __exit__(self, typ, *_):
        self.con.execute("ROLLBACK" if typ else "COMMIT")


def lade_regeln(pfad):
    with open(pfad, "rb") as f:
        return tomllib.load(f)


def grenzen(regeln, jahr):
    r = regeln["jahr"].get(str(jahr))
    if r is None:
        raise Fehler(f"Für {jahr} stehen keine Grenzen in regeln.toml")
    return r


# ---------- bookings ----------
def pruefe_felder(w, regeln, heute=None):
    """Form values -> clean booking fields; raises Fehler with every problem at once."""
    heute = heute or date.today()
    out, fehler = {}, []

    def feld(name, fn):
        try:
            out[name] = fn()
        except Fehler as e:
            fehler.append(str(e))

    def datum():
        d = tag(w.get("zahlungsdatum") or "")
        if d > heute:
            raise Fehler("Zahlungsdatum liegt in der Zukunft: erst nach der Zahlung buchen")
        return d.isoformat()

    def auswahl(name, erlaubt, text):
        if w.get(name) not in erlaubt:
            raise Fehler(text)
        return w[name]

    def betrag():
        c = cent(w.get("brutto") or "")
        if c == 0:
            raise Fehler("Betrag fehlt")
        return c

    def anteil():
        t = str(w.get("anteil_pct") or "").strip()
        if not re.fullmatch(r"\d{1,3}", t) or int(t) > 100:
            raise Fehler("Beruflicher Anteil fehlt (0 bis 100)")
        return int(t)

    def lieferant():
        t = " ".join(str(w.get("lieferant") or "").split())
        if not t:
            raise Fehler("Name (Lieferant oder Kunde) fehlt")
        return t

    feld("zahlungsdatum", datum)
    feld("art", lambda: auswahl("art", KATEGORIEN, "Art fehlt (Einnahme oder Ausgabe)"))
    feld("brutto_cent", betrag)
    feld("lieferant", lieferant)
    feld("kategorie", lambda: auswahl("kategorie", KATEGORIEN.get(out.get("art"), {}), "Kategorie fehlt oder passt nicht zur Art"))
    feld("anteil_pct", anteil)
    feld("rc", lambda: auswahl("rc", ("nein", "dienst", "ware_eu"), "Auslandsrechnung: bitte entscheiden, ob Umsatzsteuer anfällt"))
    out["leistungsdatum"] = out["nutzungsdauer"] = None
    if out.get("rc", "nein") != "nein":
        feld("leistungsdatum", lambda: tag(w.get("leistungsdatum") or "").isoformat())
        if not out["leistungsdatum"]:
            fehler[-1] = "Auslandsrechnung: Leistungsdatum fehlt (sonst das Rechnungsdatum nehmen)"
    if out.get("kategorie") == OEFFI and out.get("anteil_pct", 0) > 50:
        fehler.append("Öffi-Zeitkarte: höchstens 50 %")
    if out.get("art") == "einnahme" and out.get("anteil_pct", 100) != 100:
        fehler.append("Einnahmen zählen immer zu 100 %")
    if out.get("kategorie") == ANLAGE:
        n = str(w.get("nutzungsdauer") or "")
        if re.fullmatch(r"[1-9]\d?", n):
            out["nutzungsdauer"] = int(n)
        else:
            fehler.append("Nutzungsdauer in Jahren fehlt (Computer: mindestens 3)")
    if out.get("kategorie") == GWG and "brutto_cent" in out and "zahlungsdatum" in out:
        g = grenzen(regeln, int(out["zahlungsdatum"][:4]))["gwg_grenze"]
        if out["brutto_cent"] > cent(g):
            fehler.append(f"Über {euro(cent(g))}: Kategorie „{ANLAGE}“ nehmen")
    out["notiz"] = str(w.get("notiz") or "").strip()
    if fehler:
        raise Fehler("; ".join(fehler))
    return out


def _einfuegen(con, f, paperless_id=None, storno_von=None):
    jahr = int(f["zahlungsdatum"][:4])
    lfd = con.execute("SELECT coalesce(max(lfd), 0) + 1 FROM buchung WHERE jahr = ?", (jahr,)).fetchone()[0]
    return con.execute(
        "INSERT INTO buchung (jahr, lfd, paperless_id, zahlungsdatum, art, brutto_cent, anteil_pct, lieferant, kategorie,"
        " rc, leistungsdatum, nutzungsdauer, notiz, storno_von, bestaetigt_am) VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)",
        (jahr, lfd, paperless_id, f["zahlungsdatum"], f["art"], f["brutto_cent"], f["anteil_pct"], f["lieferant"],
         f["kategorie"], f["rc"], f["leistungsdatum"], f["nutzungsdauer"], f["notiz"], storno_von, jetzt())).lastrowid


def buche(con, felder, paperless_id=None):
    with Sperre(con):
        return _einfuegen(con, felder, paperless_id)


def bestaetige(con, vorschlag_id, felder):
    with Sperre(con):
        v = con.execute("SELECT * FROM vorschlag WHERE id = ?", (vorschlag_id,)).fetchone()
        if v is None or v["status"] not in ("offen", "wartet-ki"):
            raise Fehler("Dieser Vorschlag ist schon erledigt")
        bid = _einfuegen(con, felder, v["paperless_id"])
        con.execute("UPDATE vorschlag SET status = 'bestaetigt' WHERE id = ?", (vorschlag_id,))
        return bid


def storniere(con, buchung_id):
    """Reversal row; the document goes back to the open proposals so that it can be booked correctly."""
    with Sperre(con):
        b = con.execute("SELECT * FROM buchung WHERE id = ?", (buchung_id,)).fetchone()
        if b is None or b["storno_von"] or con.execute("SELECT 1 FROM buchung WHERE storno_von = ?", (buchung_id,)).fetchone():
            raise Fehler("Diese Buchung ist schon storniert")
        f = dict(b)
        f["brutto_cent"] = -b["brutto_cent"]
        f["notiz"] = f"Storno zu {b['jahr']}-{b['lfd']}"
        neu = _einfuegen(con, f, b["paperless_id"], buchung_id)
        if b["paperless_id"]:
            con.execute("UPDATE vorschlag SET status = 'offen' WHERE paperless_id = ?", (b["paperless_id"],))
        con.execute("UPDATE rechnung SET status = 'offen', buchung_id = NULL WHERE buchung_id = ? AND status = 'bezahlt'", (buchung_id,))
        return neu


def wirksam(b, jahr):
    """What a booking counts in a business year, in cents (assets are spread, half a year for the second half)."""
    gesamt = Decimal(b["brutto_cent"]) * b["anteil_pct"] / 100
    if b["art"] == "einnahme" or not b["nutzungsdauer"]:
        return runde(gesamt) if b["jahr"] == jahr else 0
    n, halb = b["nutzungsdauer"], int(b["zahlungsdatum"][5:7]) > 6
    i = jahr - b["jahr"]

    def bis(k):  # share written off after k business years
        teile = 2 * k - 1 if halb and k else 2 * k
        return Decimal(min(max(teile, 0), 2 * n)) / (2 * n)

    # cumulative rounding: the yearly parts add up to the whole
    return runde(gesamt * bis(i + 1)) - runde(gesamt * bis(i)) if i >= 0 else 0


def stand(con, jahr):
    ein = aus = 0
    for b in con.execute("SELECT * FROM buchung WHERE jahr <= ?", (jahr,)):
        w = wirksam(b, jahr)
        if b["art"] == "einnahme":
            ein += w
        else:
            aus += w
    return {"umsatz": ein, "ausgaben": aus, "gewinn": ein - aus}


def reverse_charge(con, jahr):
    """{quarter: (net, tax)} for services from foreign businesses; the tax is 20 % and not deductible.

    The month of the service counts, or the payment if that came first (UStG § 19 Abs 2), not the payment as in the
    income tax."""
    out = {}
    for b in con.execute("SELECT *, min(leistungsdatum, zahlungsdatum) AS steuertag FROM buchung WHERE rc = 'dienst'"
                         " AND substr(min(leistungsdatum, zahlungsdatum), 1, 4) = ?", (str(jahr),)):
        q = (int(b["steuertag"][5:7]) + 2) // 3
        n, _ = out.get(q, (0, 0))
        out[q] = (n + b["brutto_cent"], 0)
    return {q: (n, runde(Decimal(n) / 5)) for q, (n, _) in sorted(out.items()) if n}


# ---------- invoices ----------
def parse_posten(text):
    """One line per item: description | quantity | single price."""
    posten = []
    for zeile in filter(None, (z.strip() for z in text.splitlines())):
        teile = [t.strip() for t in zeile.split("|")]
        if len(teile) != 3 or not teile[0]:
            raise Fehler(f"Posten unklar: '{zeile}' (richtig: Text | Menge | Einzelpreis)")
        menge = teile[1].replace(",", ".")
        if not re.fullmatch(r"\d+(\.\d{1,2})?", menge) or Decimal(menge) == 0:
            raise Fehler(f"Menge unklar: '{teile[1]}'")
        posten.append([teile[0], menge, cent(teile[2])])
    if not posten:
        raise Fehler("Rechnung ohne Posten")
    return posten


def summe(posten):
    return sum(runde(Decimal(m) * p) for _, m, p in posten)


def rechnung_entwurf(con, kunde, leistung, posten):
    kunde, leistung = "\n".join(z.strip() for z in kunde.splitlines() if z.strip()), leistung.strip()
    if kunde.count("\n") < 2:
        raise Fehler("Kunde: Name, Straße und Ort in je einer Zeile")
    if not leistung:
        raise Fehler("Leistungszeitraum fehlt")
    if summe(posten) <= 0:
        raise Fehler("Rechnungssumme ist 0")
    return con.execute("INSERT INTO rechnung (status, kunde, leistung, posten, summe_cent) VALUES ('entwurf', ?, ?, ?, ?)",
                       (kunde, leistung, json.dumps(posten, ensure_ascii=False), summe(posten))).lastrowid


def _nummer(con, jahr):
    con.execute("INSERT OR IGNORE INTO nummernkreis VALUES (?, 0)", (jahr,))
    con.execute("UPDATE nummernkreis SET letzte = letzte + 1 WHERE jahr = ?", (jahr,))
    return f"{jahr}-{con.execute('SELECT letzte FROM nummernkreis WHERE jahr = ?', (jahr,)).fetchone()[0]:03d}"


def rechnung_fest(con, rid, setze, ziel_tage=14, heute=None):
    """Gives the draft its number. `setze(row)` writes the PDF inside the transaction: if it fails, the number is not used."""
    heute = heute or date.today()
    with Sperre(con):
        r = con.execute("SELECT * FROM rechnung WHERE id = ?", (rid,)).fetchone()
        if r is None or r["status"] != "entwurf":
            raise Fehler("Diese Rechnung hat schon eine Nummer")
        con.execute("UPDATE rechnung SET status = 'offen', nummer = ?, datum = ?, faellig_am = ? WHERE id = ?",
                    (_nummer(con, heute.year), heute.isoformat(), (heute + timedelta(days=ziel_tage)).isoformat(), rid))
        neu = con.execute("SELECT * FROM rechnung WHERE id = ?", (rid,)).fetchone()
        setze(neu)
        return neu


def rechnung_storno(con, rid, setze, heute=None):
    """A cancellation is an invoice of its own with the next number and negative amounts."""
    heute = heute or date.today()
    with Sperre(con):
        r = con.execute("SELECT * FROM rechnung WHERE id = ?", (rid,)).fetchone()
        if r is None or r["status"] != "offen":
            raise Fehler("Nur offene Rechnungen lassen sich stornieren (bezahlte: zuerst die Buchung stornieren)")
        posten = [[t, m, -p] for t, m, p in json.loads(r["posten"])]
        sid = con.execute(
            "INSERT INTO rechnung (status, nummer, kunde, leistung, posten, summe_cent, datum, storno_zu) VALUES ('storno',?,?,?,?,?,?,?)",
            (_nummer(con, heute.year), r["kunde"], r["leistung"], json.dumps(posten, ensure_ascii=False), -r["summe_cent"],
             heute.isoformat(), rid)).lastrowid
        con.execute("UPDATE rechnung SET status = 'storniert' WHERE id = ?", (rid,))
        neu = con.execute("SELECT * FROM rechnung WHERE id = ?", (sid,)).fetchone()
        setze(neu)
        return neu


def rechnung_bezahlt(con, rid, zahlungsdatum, heute=None):
    d = tag(zahlungsdatum)
    if d > (heute or date.today()):
        raise Fehler("Zahlungsdatum liegt in der Zukunft")
    with Sperre(con):
        r = con.execute("SELECT * FROM rechnung WHERE id = ?", (rid,)).fetchone()
        if r is None or r["status"] != "offen":
            raise Fehler("Diese Rechnung ist nicht offen")
        bid = _einfuegen(con, {"zahlungsdatum": d.isoformat(), "art": "einnahme", "brutto_cent": r["summe_cent"], "anteil_pct": 100,
                               "lieferant": r["kunde"].splitlines()[0], "kategorie": "Leistungen", "rc": "nein", "leistungsdatum": None,
                               "nutzungsdauer": None, "notiz": f"Rechnung {r['nummer']}"})
        con.execute("UPDATE rechnung SET status = 'bezahlt', buchung_id = ? WHERE id = ?", (bid, rid))
        return bid


# ---------- deadlines ----------
def fristen(con, regeln, heute, seit):
    """Open deadlines, oldest first: yearly ones from regeln.toml plus single ones. seit = start of the business."""
    fertig = {r[0] for r in con.execute("SELECT schluessel FROM erledigt")}
    out = []
    for r in regeln["frist"]:
        for jahr in range(seit.year, heute.year + 1):
            for t in r["tage"]:
                faellig = date.fromisoformat(f"{jahr + r.get('jahr_plus', 0)}-{t}")
                if faellig < seit:
                    continue
                steuer = ""
                if r.get("nur_wenn") == "reverse_charge":
                    rc = reverse_charge(con, jahr)
                    # payment day -> quarter it belongs to; the yearly return covers all four
                    quartal = {"05-15": 1, "08-15": 2, "11-15": 3, "02-15": 4}.get(t)
                    if not (rc if quartal is None else quartal in rc):
                        continue
                    # part of the key: a receipt that comes in later brings a finished deadline back
                    steuer = f"/{sum(s for q, (_, s) in rc.items() if quartal in (None, q))}"
                out.append({"schluessel": f"{r['name']}/{jahr}/{t}{steuer}", "name": f"{r['name']} ({jahr})", "faellig_am": faellig.isoformat(),
                            "quelle": regeln["quellen"][r["quelle"]]})
    # the first version kept mails from authorities here; with their content they are in post
    out += [dict(r) for r in con.execute("SELECT * FROM frist WHERE schluessel NOT IN (SELECT schluessel FROM post)")]
    return sorted((f for f in out if f["schluessel"] not in fertig), key=lambda f: f["faellig_am"])


def neue_frist(con, schluessel, name, faellig, quelle=""):
    con.execute("INSERT OR IGNORE INTO frist VALUES (?, ?, ?, ?)", (schluessel, name, faellig.isoformat(), quelle))


# ---------- mails from authorities ----------
def post_rein(con, hinweise, ablage):
    """Takes over what the mail job left behind."""
    for h in sorted(hinweise.glob("*.json")):
        n = json.loads(h.read_text())
        if "betreff" in n:  # else a note of the first version, the mail job brings it again with its content
            ablage.mkdir(mode=0o700, exist_ok=True)
            n["schluessel"] = "amt-" + n["schluessel"]
            dateien = []
            for i, (name, inhalt) in enumerate(n["anhaenge"]):
                dateien.append([name, f"{n['schluessel']}-{i}{Path(name).suffix}"])
                (ablage / dateien[-1][1]).write_bytes(base64.b64decode(inhalt))
            n["anhaenge"] = json.dumps(dateien, ensure_ascii=False)
            con.execute("INSERT OR IGNORE INTO post VALUES (:schluessel, :amt, :absender, :konto, :betreff, :datum, :art, :tun, :text, :anhaenge)", n)
        h.unlink()


def post(con, fertig=False):
    """Mails from authorities, newest first: the open ones, or the done ones."""
    return con.execute(f"SELECT * FROM post WHERE schluessel {'' if fertig else 'NOT'} IN (SELECT schluessel FROM erledigt) ORDER BY datum DESC, schluessel").fetchall()


def post_meldungen(con):
    return [(p["schluessel"], f"Neue Mail von {p['amt']}", "In der Firmenzentrale steht, was zu tun ist.") for p in post(con) if p["art"] == "tun"]


# ---------- warnings ----------
def stufe(wert, warnung, grenze):
    """Same rule as firma-stand on the phone: from the warning value on, and above the limit."""
    return "grenze" if wert > grenze else "warnung" if wert >= warnung else None


def warnungen(con, regeln, heute, seit, bei_einnahme=""):
    """[(key, title, text)]. The texts go to ntfy, so they name no amounts, numbers or customers.

    bei_einnahme: the owner's own reminder for every income, from firma.toml."""
    out = []
    for jahr in (heute.year - 1, heute.year):
        if jahr < seit.year:
            continue
        s = stand(con, jahr)
        try:
            g = grenzen(regeln, jahr)
        except Fehler as e:
            out.append((f"regeln-{jahr}", "Grenzen fehlen", str(e)))
            continue
        zusatz = "" if g["status"] == "ok" else f" Grenzen für {jahr}: {g['status']}."
        for name, wert, w, gr in (("Gewinn", s["gewinn"], g["svs_gewinn_warnung"], g["svs_gewinn_grenze"]),
                                  ("Umsatz", s["umsatz"], g["umsatz_warnung"], g["umsatz_grenze"])):
            st = stufe(wert, cent(w), cent(gr))
            if st == "warnung":
                out.append((f"{name}-warnung-{jahr}", f"{name} {jahr} nähert sich der Grenze", f"Die SVS-Ausnahme ist in Gefahr.{zusatz}"))
            elif st == "grenze":
                neue_frist(con, f"svs-meldung-{jahr}", f"SVS: Überschreitung {jahr} melden (binnen 1 Monat)", monat_spaeter(heute),
                           regeln["quellen"]["svs_meldung"])
                out.append((f"{name}-grenze-{jahr}", f"{name} {jahr} über der Grenze", f"Binnen eines Monats der SVS melden.{zusatz}"))
        if s["umsatz"] > cent(g["ust_toleranz_grenze"]):
            out.append((f"ust-{jahr}", f"Kleinunternehmer {jahr}: Toleranz überschritten", "Ab diesem Umsatz fällt Umsatzsteuer an."))
        eu = con.execute("SELECT coalesce(sum(brutto_cent), 0) FROM buchung WHERE jahr = ? AND rc = 'ware_eu'", (jahr,)).fetchone()[0]
        if eu > cent(g["erwerbsschwelle"]):
            out.append((f"erwerb-{jahr}", f"Einkäufe in der EU {jahr} über der Erwerbsschwelle", "Umsatzsteuer für Erwerbe prüfen."))
    for r in con.execute("SELECT * FROM rechnung WHERE status = 'offen' AND faellig_am < ?", (heute.isoformat(),)):
        out.append((f"offen-{r['id']}", "Rechnung überfällig", "Eine Rechnung ist nach dem Zahlungsziel noch offen."))
    if bei_einnahme:  # due today, so the loop over the deadlines below reports it once
        for b in con.execute("SELECT id, zahlungsdatum FROM buchung b WHERE art = 'einnahme' AND storno_von IS NULL"
                             " AND NOT EXISTS (SELECT 1 FROM buchung s WHERE s.storno_von = b.id)").fetchall():
            neue_frist(con, f"einnahme-{b['id']}", f"{bei_einnahme} (Einnahme vom {deutsch(b['zahlungsdatum'])})", heute)
    for f in fristen(con, regeln, heute, seit):
        rest = (date.fromisoformat(f["faellig_am"]) - heute).days
        for grenze in (0, 3, 14):
            if rest <= grenze:
                wann = "überfällig" if rest < 0 else "heute" if rest == 0 else f"bis {deutsch(f['faellig_am'])}"
                out.append((f"frist-{f['schluessel']}-{grenze}", f"Frist {wann}", f["name"]))
                break
    return out


def melde_neue(con, liste, sende):
    """Sends every warning once. sende(title, text) raises on failure; then it stays unsent and is tried again."""
    n = 0
    for schluessel, titel, text in liste:
        if con.execute("SELECT 1 FROM meldung WHERE schluessel = ?", (schluessel,)).fetchone():
            continue
        sende(titel, text)
        con.execute("INSERT INTO meldung VALUES (?, ?)", (schluessel, jetzt()))
        n += 1
    return n


# ---------- year end ----------
def abschluss(con, regeln, jahr):
    """Figures for the income tax return: full account (E 1a or E 1a-K) next to the flat rate (E 1a-K)."""
    g, s = grenzen(regeln, jahr), stand(con, jahr)
    kz = {"E 1a": {}, "E 1a-K": {}}
    svs = oeffi = 0
    for b in con.execute("SELECT * FROM buchung WHERE jahr <= ?", (jahr,)):
        w = wirksam(b, jahr)
        nummern = KATEGORIEN[b["art"]][b["kategorie"]]
        for form, nr in zip(kz, nummern):
            kz[form][nr] = kz[form].get(nr, 0) + w
        svs += w if nummern[0] == "9225" else 0
        oeffi += w if nummern[0] == "9165" else 0
    for form in kz:
        # 9040 and 9050 are mandatory fields, 0 is fine
        kz[form] = {n: v for n, v in sorted(({"9040": 0, "9050": 0} | kz[form]).items()) if v or n in ("9040", "9050")}

    def freibetrag(gewinn):
        return max(0, min(runde(Decimal(gewinn) * int(g["grundfreibetrag_satz"]) / 100), cent(g["grundfreibetrag_max"])))

    pauschale = min(runde(Decimal(s["umsatz"]) * int(g["pauschale_satz"]) / 100), cent(g["pauschale_max"]))
    gewinn_p = s["umsatz"] - pauschale - svs - oeffi
    # 55,000 is the stricter of the two E 1a-K limits (net and gross system)
    k_erlaubt = s["umsatz"] <= cent(g["umsatz_grenze"])
    return {
        "jahr": jahr, "status": g["status"], "stand": s, "kz": kz, "beilage_voll": "E 1a-K" if k_erlaubt else "E 1a",
        "voll": {"gewinn": s["gewinn"], "freibetrag": freibetrag(s["gewinn"])},
        "pauschal": {"erlaubt": k_erlaubt, "pauschale": pauschale, "gewinn": gewinn_p, "freibetrag": freibetrag(gewinn_p),
                     "kz": {"9027": s["umsatz"], "9028": svs, "9165": oeffi}},
        "reverse_charge": reverse_charge(con, jahr),
    }
