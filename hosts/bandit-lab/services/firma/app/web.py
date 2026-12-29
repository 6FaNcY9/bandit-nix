"""The page of the Firmenzentrale at /zentrale/. Login is the Paperless session: only the owner's account gets in."""
import html
import json
import mimetypes
import re
import tempfile
import tomllib
import urllib.error
import urllib.parse
import urllib.request
from datetime import date
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

import databox
import export
import kern
import rechnung

e = html.escape
STIL = """
:root{--bg:#1c1c1c;--fl:#262626;--li:#3a3a3a;--tx:#d0d0d0;--sw:#8a8a8a;--ok:#87af87;--gelb:#d7af5f;--rot:#d75f5f}
*{box-sizing:border-box}body{margin:0 auto;padding:12px;max-width:900px;background:var(--bg);color:var(--tx);font:16px/1.5 "JetBrains Mono",monospace}
a{color:var(--tx)}nav{display:flex;flex-wrap:wrap;gap:16px;padding-bottom:8px;border-bottom:1px solid var(--li)}nav a[aria-current]{color:var(--ok)}
h1{font-size:18px}h2{font-size:16px;margin:24px 0 8px}section h2{margin-top:0}section,form.karte{background:var(--fl);border:1px solid var(--li);padding:12px;margin:8px 0}
table{width:100%;border-collapse:collapse}td,th{padding:4px 6px;text-align:left;border-bottom:1px solid var(--li);vertical-align:top}.z{text-align:right;white-space:nowrap}
label{display:block;margin:8px 0}input,select,textarea,button{font:inherit;color:var(--tx);background:var(--bg);border:1px solid var(--li);padding:8px;width:100%}
input:focus-visible,select:focus-visible,textarea:focus-visible,button:focus-visible,a:focus-visible{outline:2px solid var(--ok)}
button{width:auto;min-height:44px;cursor:pointer}button.ja{background:var(--ok);color:#111}.unsicher input,.unsicher select{border-color:var(--gelb)}
small{color:var(--sw);display:block;overflow-wrap:anywhere}.unsicher small,.gelb{color:var(--gelb)}.rot{color:var(--rot)}.gruen{color:var(--ok)}
details{margin:4px 0}summary{cursor:pointer;padding:8px 0}pre{white-space:pre-wrap;overflow-wrap:anywhere;font:inherit;border-left:2px solid var(--li);padding-left:12px}
.reihe{display:grid;grid-template-columns:repeat(auto-fit,minmax(220px,1fr));gap:0 12px}.breit{overflow-x:auto}form.klein{display:inline}
"""
RC = {"nein": "nein (Inland, oder österr. USt steht drauf)", "dienst": "ja, Dienst aus dem Ausland (Reverse Charge)", "ware_eu": "Ware aus der EU"}

FELDER = ("zahlungsdatum", "art", "brutto", "lieferant", "kategorie", "anteil_pct", "rc", "leistungsdatum", "nutzungsdauer", "notiz")


class Zentrale:
    """Everything a request needs. con is a function: every request thread opens its own connection."""

    def __init__(self, con, regeln, papier, ordner, besitzer, ursprung, sende, box=None):
        self.con, self.regeln, self.papier, self.ordner, self.besitzer = con, regeln, papier, ordner, besitzer
        self.ursprung, self.sende, self.box = ursprung, sende, box

    def konfig(self):
        """(start of the business, reminder for every income, problem) from firma.toml, read anew each time.

        A typo in that file must not take the page or the warnings down: it is shown instead."""
        try:
            f = tomllib.loads((self.ordner / "firma.toml").read_text(encoding="utf-8"))
            return kern.tag(str(f.get("seit", ""))), str(f.get("bei_einnahme", "")), ""
        except FileNotFoundError:
            grund = "firma.toml fehlt"
        except (ValueError, OSError) as f:
            grund = f"firma.toml ist nicht lesbar: {f}"
        except kern.Fehler as f:
            grund = f"firma.toml, seit (Gewerbebeginn): {f}"
        return date.today(), "", grund

    @property
    def seit(self):
        return self.konfig()[0]

    def warnungen(self, con):
        seit, bei_einnahme, grund = self.konfig()
        return kern.warnungen(con, self.regeln, date.today(), seit, bei_einnahme) + (
            [(f"firma-toml-{date.today()}", "firma.toml prüfen", "Fristen und Erinnerungen sind unvollständig.")] if grund else [])

    def ist_besitzer(self, cookie):
        if not cookie:
            return False
        req = urllib.request.Request(self.papier.url + "/api/ui_settings/", headers={"Cookie": cookie, "Accept": "application/json"})
        try:
            with urllib.request.urlopen(req, timeout=15) as r:
                return json.load(r).get("user", {}).get("username") == self.besitzer
        except urllib.error.HTTPError as f:
            if f.code in (401, 403):
                return False
            raise

    def warne(self, con):
        """Limits right after a booking; an unreachable ntfy must not undo the booking, the daily run tries again."""
        try:
            kern.melde_neue(con, self.warnungen(con), self.sende)
        except OSError as f:
            print(f"ntfy: {type(f).__name__}", flush=True)


# ---------- small HTML helpers ----------
def seite(titel, inhalt, pfad="", meldung=""):
    nav = "".join(f'<a href="/zentrale/{p}"{" aria-current=page" if p == pfad else ""}>{n}</a>' for p, n in (
        ("", "Überblick"), ("buchungen", "Buchungen"), ("rechnungen", "Rechnungen"), ("jahr", "Jahresabschluss")))
    m = f'<section class="rot" role="alert">{e(meldung)}</section>' if meldung else ""
    return (f'<!doctype html><html lang="de"><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">'
            f'<title>{e(titel)}</title><style>{STIL}</style><nav>{nav}<a href="/dashboard">Belege</a></nav><h1>{e(titel)}</h1>{m}{inhalt}</html>')


def eingabe(name, text, wert="", typ="text", grund=None, extra=""):
    return (f'<label{" class=unsicher" if grund else ""}>{e(text)}<input name="{name}" type="{typ}" value="{e(str(wert or ""), quote=True)}" {extra}>'
            f'{f"<small>{e(grund)}</small>" if grund else ""}</label>')


def auswahl(name, text, werte, wert=None, grund=None):
    o = '<option value="">bitte wählen</option>' + "".join(
        f'<option value="{e(k, quote=True)}"{" selected" if k == wert else ""}>{e(v)}</option>' for k, v in werte)
    return f'<label{" class=unsicher" if grund else ""}>{e(text)}<select name="{name}">{o}</select>{f"<small>{e(grund)}</small>" if grund else ""}</label>'


def knopf(aktion, text, art="", **felder):
    f = "".join(f'<input type="hidden" name="{k}" value="{e(str(v), quote=True)}">' for k, v in felder.items())
    return f'<form class="klein" method="post" action="/zentrale/{aktion}">{f}<button class="{art}">{e(text)}</button></form>'


def buchungsfelder(w, u, kurz=False):
    """All booking fields. kurz: only those that need a look stay open, the certain ones fold away."""
    kat = [(k, f"{k} ({art.capitalize()})") for art, ks in kern.KATEGORIEN.items() for k in ks]
    f = {
        "zahlungsdatum": eingabe("zahlungsdatum", "Zahlungsdatum", w.get("zahlungsdatum"), "date", u.get("zahlungsdatum")),
        "art": auswahl("art", "Art", (("ausgabe", "Ausgabe"), ("einnahme", "Einnahme")), w.get("art"), u.get("art")),
        "brutto": eingabe("brutto", "Betrag brutto in €", w.get("brutto"), grund=u.get("brutto"), extra='inputmode="decimal"'),
        "lieferant": eingabe("lieferant", "Lieferant oder Kunde", w.get("lieferant"), grund=u.get("lieferant")),
        "kategorie": auswahl("kategorie", "Kategorie", kat, w.get("kategorie"), u.get("kategorie")),
        "anteil_pct": eingabe("anteil_pct", "Beruflicher Anteil in %", w.get("anteil_pct"), grund=u.get("anteil_pct"), extra='inputmode="numeric"'),
        "rc": auswahl("rc", "Auslandsrechnung", RC.items(), w.get("rc"), u.get("rc")),
        "leistungsdatum": eingabe("leistungsdatum", "Leistungsdatum (nur Auslandsrechnung)", w.get("leistungsdatum"), "date", u.get("leistungsdatum")),
        "nutzungsdauer": eingabe("nutzungsdauer", "Nutzungsdauer in Jahren (nur Abschreibung)", w.get("nutzungsdauer"), extra='inputmode="numeric"'),
        "notiz": eingabe("notiz", "Notiz", w.get("notiz")),
    }
    if not kurz:
        return f'<div class="reihe">{"".join(f.values())}</div>'
    auf = [k for k in f if k in u or (k not in ("leistungsdatum", "nutzungsdauer", "notiz") and w.get(k) in (None, "", "pruefen")) or
           (k == "nutzungsdauer" and w.get("kategorie") == kern.ANLAGE)]
    klar = [str(w[k]) for k in ("art", "lieferant", "kategorie") if k not in auf]
    if "brutto" not in auf:
        klar.insert(0, w["brutto"] + " €")
    if "zahlungsdatum" not in auf:
        klar.insert(0, "bezahlt am " + datum_text(w["zahlungsdatum"]))
    if "anteil_pct" not in auf:
        klar.append(f"{w['anteil_pct']} % beruflich")
    if "rc" not in auf:
        klar.append("Inland" if w["rc"] == "nein" else RC.get(w["rc"], w["rc"]))
    return (f'<p>{e(", ".join(klar))}</p><div class="reihe">{"".join(f[k] for k in auf)}</div><details><summary>Übrige Felder ändern</summary>'
            f'<div class="reihe">{"".join(v for k, v in f.items() if k not in auf)}</div></details>')


def datum_text(iso):
    """German date, or what the owner typed when it is not a date."""
    try:
        return kern.deutsch(kern.tag(iso))
    except kern.Fehler:
        return str(iso)


def zahl(titel, wert, stufe=None):
    return f'<tr><td>{titel}</td><td class="z {dict(warnung="gelb", grenze="rot").get(stufe, "")}">{kern.euro(wert)}</td></tr>'


def post_karte(p, knopf_html):
    anhang = "".join(f'<a href="/zentrale/anhang?post={e(p["schluessel"])}&nr={i}" target="_blank">{e(name)}</a> ' for i, (name, _) in enumerate(json.loads(p["anhaenge"])))
    return (f'<section><small>{kern.deutsch(p["datum"])}, {e(p["amt"])}, Postfach {e(p["konto"])}</small><b>{e(p["betreff"])}</b><p>{e(p["tun"])}</p>'
            f'<details><summary>Mail lesen</summary><small>Von: {e(p["absender"])}</small><pre>{e(p["text"]) or "(kein Text)"}</pre></details>'
            f'{f"<p>Dokumente: {anhang}</p>" if anhang else ""}{knopf_html}</section>')


def post_liste(con):
    """Mails from authorities: what needs him is open, the rest is folded away and can be ticked off in one go."""
    offen, fertig = kern.post(con), kern.post(con, fertig=True)
    gruppe = {art: [p for p in offen if p["art"] == art] for art in ("tun", "ruhig", "alt")}
    out = [f"<h2>Post von Ämtern ({len(gruppe['tun'])})</h2>"]
    out += [post_karte(p, knopf("post-fertig", "Erledigt", "ja", schluessel=p["schluessel"])) for p in gruppe["tun"]] or ["<p>Nichts offen.</p>"]
    for art, titel in (("ruhig", "Nichts zu tun"), ("alt", "Ältere Mails")):
        if g := gruppe[art]:
            out.append(f'<details><summary>{titel} ({len(g)})</summary>{knopf("post-fertig", f"Alle {len(g)} erledigt", schluessel=" ".join(p["schluessel"] for p in g))}'
                       + "".join(post_karte(p, knopf("post-fertig", "Erledigt", schluessel=p["schluessel"])) for p in g) + "</details>")
    if fertig:
        out.append(f"<details><summary>Erledigte Mails ({len(fertig)})</summary>"
                   + "".join(post_karte(p, knopf("post-doch", "Doch offen", schluessel=p["schluessel"])) for p in fertig) + "</details>")
    return "".join(out)


# ---------- pages ----------
def ueberblick(z, con, q):
    heute = date.today()
    jahr = heute.year
    s, g = kern.stand(con, jahr), z.regeln["jahr"].get(str(jahr))
    stufen = {}
    if g:
        stufen = {"gewinn": kern.stufe(s["gewinn"], kern.cent(g["svs_gewinn_warnung"]), kern.cent(g["svs_gewinn_grenze"])),
                  "umsatz": kern.stufe(s["umsatz"], kern.cent(g["umsatz_warnung"]), kern.cent(g["umsatz_grenze"]))}
        hinweis = f"Grenzen {jahr}: Gewinn {kern.euro(kern.cent(g['svs_gewinn_grenze']))}, Umsatz {kern.euro(kern.cent(g['umsatz_grenze']))}, Status: {g['status']}"
    else:
        hinweis = f"Für {jahr} stehen keine Grenzen in regeln.toml"
    grund = z.konfig()[2]
    out = [f'<section class="rot">{e(grund)}</section>' if grund else "", f'<section><h2>{jahr}</h2><table>', zahl("Umsatz", s["umsatz"], stufen.get("umsatz")), zahl("Ausgaben", s["ausgaben"]),
           zahl("Gewinn", s["gewinn"], stufen.get("gewinn")), f"</table><small>{e(hinweis)}</small></section>"]
    offen = con.execute("SELECT * FROM vorschlag WHERE status IN ('offen', 'wartet-ki') ORDER BY id").fetchall()
    out.append(f"<h2>Zu bestätigen ({len(offen)})</h2>")
    for v in offen:
        w, u, zi = (json.loads(v[k]) for k in ("werte", "unsicher", "zitate"))
        if v["status"] == "wartet-ki":
            u = {"lieferant": "wartet auf die KI, du kannst es auch von Hand ausfüllen"}
        zitat = "".join(f"<small>{e(k)}: „{e(t)}“</small>" for k, t in zi.items())
        sonst = '<p class="gelb">Sieht nicht nach Rechnung oder Zahlung aus.</p>' if w.get("beleg") == "sonstiges" else ""
        out.append(f'<form class="karte" method="post" action="/zentrale/bestaetigen"><a href="/api/documents/{v["paperless_id"]}/preview/" target="_blank">'
                   f'{e(v["titel"] or "Beleg")}</a>{sonst}<input type="hidden" name="id" value="{v["id"]}">{buchungsfelder(w, u, True)}'
                   f'<details><summary>Fundstellen im Beleg</summary>{zitat or "<small>keine</small>"}</details>'
                   f'<p><button class="ja">Bestätigen</button> <button formaction="/zentrale/ablegen">Nur ablegen, keine Buchung</button></p></form>')
    rs = con.execute("SELECT * FROM rechnung WHERE status = 'offen' ORDER BY faellig_am").fetchall()
    out.append(f"<h2>Offene Rechnungen ({len(rs)})</h2>" + "".join(
        f'<section>{e(r["nummer"])} {e(r["kunde"].splitlines()[0])}: {kern.euro(r["summe_cent"])}, '
        f'<span class="{"rot" if r["faellig_am"] < heute.isoformat() else ""}">fällig {kern.deutsch(r["faellig_am"])}</span></section>' for r in rs))
    out.append(post_liste(con))
    fr = kern.fristen(con, z.regeln, heute, z.seit)
    out.append("<h2>Nächste Fristen</h2><table>" + "".join(
        f'<tr><td class="{"rot" if f["faellig_am"] < heute.isoformat() else ""}">{kern.deutsch(f["faellig_am"])}</td><td>{e(f["name"])}'
        f'<small>{e(f["quelle"])}</small></td><td class="z">{knopf("frist", "Erledigt", schluessel=f["schluessel"])}</td></tr>' for f in fr[:12]) + "</table>")
    if grund := databox.gesperrt(con):
        out.append(f'<h2>DataBox</h2><section class="rot">Angehalten: {e(grund)} {knopf("databox-frei", "Wieder freigeben")}</section>')
    db = con.execute("SELECT * FROM databox WHERE geholt_am IS NULL ORDER BY zugestellt DESC").fetchall()
    if db:
        out.append("<h2>DataBox: noch nicht abgeholt</h2>" + "".join(
            f'<section>{kern.deutsch(d["zugestellt"])} {e(d["betreff"])} {knopf("databox-holen", "Abholen (setzt auf gelesen)", applkey=d["applkey"])}</section>' for d in db))
    return seite("Firmenzentrale", "".join(out), "", q.get("fehler", ""))


def jahre(con, z, pfad, jahr):
    return "<p>" + " ".join(f'<a href="/zentrale/{pfad}?jahr={j}"{" class=gruen" if j == jahr else ""}>{j}</a>'
                            for j in range(z.seit.year, date.today().year + 1)) + "</p>"


def wahl(q, z):
    j = q.get("jahr", "")
    return int(j) if j.isdigit() and len(j) == 4 else date.today().year


def weggelegt(con):
    """Documents without a booking: a slip of the finger must not hide a receipt for good."""
    liste = con.execute("SELECT * FROM vorschlag WHERE status = 'abgelegt' ORDER BY id DESC").fetchall()
    return f"<h2>Abgelegt ohne Buchung ({len(liste)})</h2><details><summary>Anzeigen</summary><table>" + "".join(
        f'<tr><td><a href="/api/documents/{v["paperless_id"]}/preview/" target="_blank">{e(v["titel"] or "Beleg")}</a></td>'
        f'<td class="z">{knopf("doch", "Doch buchen", id=v["id"])}</td></tr>' for v in liste) + "</table></details>"


def buchungen(z, con, q):
    jahr = wahl(q, z)
    weg = {r[0] for r in con.execute("SELECT storno_von FROM buchung WHERE storno_von IS NOT NULL")}
    zeilen = "".join(
        f'<tr><td>{b["lfd"]}</td><td>{kern.deutsch(b["zahlungsdatum"])}</td><td>{e(b["lieferant"])}<small>{e(b["kategorie"])}, {b["anteil_pct"]} %'
        f'{", " + e(b["notiz"]) if b["notiz"] else ""}</small></td><td class="z {"gruen" if b["art"] == "einnahme" else ""}">{kern.euro(b["brutto_cent"])}</td><td>'
        + (f'<a href="/api/documents/{b["paperless_id"]}/preview/" target="_blank">Beleg</a> ' if b["paperless_id"] else "")
        + ("" if b["storno_von"] or b["id"] in weg else knopf("storno", "Stornieren", id=b["id"])) + "</td></tr>"
        for b in con.execute("SELECT * FROM buchung WHERE jahr = ? ORDER BY lfd DESC", (jahr,)))
    return seite(f"Buchungen {jahr}", jahre(con, z, "buchungen", jahr) + f'<div class="breit"><table>{zeilen or "<tr><td>Noch nichts gebucht</td></tr>"}</table></div>'
                 '<h2>Ohne Beleg buchen</h2><form class="karte" method="post" action="/zentrale/manuell">'
                 f'{buchungsfelder({"rc": "nein"}, {})}<button class="ja">Buchen</button></form>' + weggelegt(con), "buchungen", q.get("fehler", ""))


def rechnungen(z, con, q):
    heute = date.today().isoformat()
    out = []
    for r in con.execute("SELECT * FROM rechnung ORDER BY id DESC"):
        t = (f'<b>{e(r["nummer"] or "Entwurf")}</b> {e(r["kunde"].splitlines()[0])}, {kern.euro(r["summe_cent"])}, <span class="'
             f'{"rot" if r["status"] == "offen" and r["faellig_am"] < heute else ""}">{r["status"]}{", fällig " + kern.deutsch(r["faellig_am"]) if r["status"] == "offen" else ""}</span><p>')
        if r["nummer"]:
            t += f'<a href="/zentrale/pdf?nummer={e(r["nummer"])}" target="_blank">PDF</a> '
        if r["status"] == "entwurf":
            t += knopf("rechnung-fest", "Nummer vergeben und PDF bauen", "ja", id=r["id"]) + " " + knopf("rechnung-weg", "Entwurf löschen", id=r["id"])
        if r["status"] == "offen":
            t += (f'<form class="klein" method="post" action="/zentrale/rechnung-bezahlt"><input type="hidden" name="id" value="{r["id"]}">'
                  f'{eingabe("datum", "Bezahlt am", heute, "date")}<button class="ja">Bezahlt</button></form> ' + knopf("rechnung-storno", "Stornieren", id=r["id"]))
        out.append(f"<section>{t}</p></section>")
    neu = ('<h2>Neue Rechnung</h2><form class="karte" method="post" action="/zentrale/rechnung-neu">'
           '<label>Kunde (Name, Straße, Ort in je einer Zeile)<textarea name="kunde" rows="4"></textarea></label>'
           + eingabe("leistung", "Leistung erbracht am oder von bis") +
           '<label>Posten, einer pro Zeile: Text | Menge | Einzelpreis<textarea name="posten" rows="4" placeholder="IT-Hilfe vor Ort | 2 | 50,00"></textarea></label>'
           '<button class="ja">Entwurf speichern</button></form>')
    return seite("Rechnungen", "".join(out) + neu, "rechnungen", q.get("fehler", ""))


def jahresabschluss(z, con, q):
    jahr = wahl(q, z)
    a = kern.abschluss(con, z.regeln, jahr)

    def tabelle(kz):
        return "<table>" + "".join(f'<tr><td class="z">KZ {n}</td><td>{e(kern.KZ_NAMEN.get(n, ""))}</td><td class="z">{kern.euro(v)}</td></tr>' for n, v in kz.items()) + "</table>"

    p, form = a["pauschal"], a["beilage_voll"]
    out = [jahre(con, z, "jahr", jahr)]
    if a["status"] != "ok":
        out.append(f'<p class="gelb">Grenzen und Kennzahlen für {jahr}: {e(a["status"])}</p>')
    offen = con.execute("SELECT count(*) FROM vorschlag WHERE status IN ('offen', 'wartet-ki')").fetchone()[0]
    if offen:
        out.append(f'<p class="gelb">{offen} Belege sind noch nicht bestätigt und fehlen in diesen Zahlen.</p>')
    out.append(f'<section><h2>Weg 1: echte Ausgaben, Beilage {form}</h2>{tabelle(a["kz"][form])}<table>{zahl("Gewinn", a["voll"]["gewinn"])}'
               f'{zahl("Grundfreibetrag (rechnerisch)", a["voll"]["freibetrag"])}</table></section>')
    if p["erlaubt"]:
        out.append(f'<section><h2>Weg 2: Pauschale, Beilage E 1a-K</h2><table><tr><td>KZ 9027</td><td>Betriebseinnahmen</td><td class="z">{kern.euro(p["kz"]["9027"])}</td></tr>'
                   f'<tr><td>KZ 9028</td><td>Pflichtversicherung</td><td class="z">{kern.euro(p["kz"]["9028"])}</td></tr>'
                   f'<tr><td>KZ 9165</td><td>50 % Öffi-Zeitkarte</td><td class="z">{kern.euro(p["kz"]["9165"])}</td></tr></table><table>'
                   f'{zahl("Pauschale (rechnet das Finanzamt)", p["pauschale"])}{zahl("Gewinn", p["gewinn"])}{zahl("Grundfreibetrag (rechnerisch)", p["freibetrag"])}</table></section>')
        besser = "Weg 1" if a["voll"]["gewinn"] < p["gewinn"] else "Weg 2" if p["gewinn"] < a["voll"]["gewinn"] else "Beide Wege gleich"
        out.append(f"<p>Niedrigerer Gewinn: {besser}. Die Entscheidung triffst du in der Erklärung.</p>")
    if jahr <= 2026:
        out.append('<p class="gelb">Nicht enthalten: Arbeitsplatzpauschale (KZ 9215 oder 9217). Sie gilt bis 2026 und senkt den Gewinn auf beiden Wegen gleich, falls sie dir zusteht.</p>')
    if a["reverse_charge"]:
        out.append('<section><h2>Auslandsrechnungen (Reverse Charge)</h2><table><tr><th>Quartal</th><th class="z">Netto</th><th class="z">Steuer, KZ 057</th></tr>' + "".join(
            f'<tr><td>{k}</td><td class="z">{kern.euro(n)}</td><td class="z">{kern.euro(t)}</td></tr>' for k, (n, t) in a["reverse_charge"].items())
            + "</table><small>Kein Vorsteuerabzug. Mit Auslandsrechnungen ist auch die Jahreserklärung U 1 nötig.</small></section>")
    out.append(f'<p><a href="/zentrale/export?jahr={jahr}">Alle Belege und Listen {jahr} herunterladen (ZIP)</a></p>')
    return seite(f"Jahresabschluss {jahr}", "".join(out), "jahr", q.get("fehler", ""))


# ---------- actions: return the page to go back to ----------
def lade_hoch(z, con):
    """Invoices that are not in Paperless yet; also called by the daily run, so a failure here heals itself."""
    for r in con.execute("SELECT * FROM rechnung WHERE nummer IS NOT NULL AND paperless_ok = 0").fetchall():
        pdf = (z.ordner / "rechnungen" / f"{r['nummer']}.pdf").read_bytes()
        z.papier.hochladen(f"rechnung-{r['nummer']}.pdf", pdf, f"Rechnung {r['nummer']}", "Ausgangsrechnung")
        con.execute("UPDATE rechnung SET paperless_ok = 1 WHERE id = ?", (r["id"],))
    databox.lade_hoch(con, z.papier, z.ordner / "databox")


def handle(z, con, aktion, f):
    def nr():
        if not f.get("id", "").isdigit():
            raise kern.Fehler("Nummer fehlt")
        return int(f["id"])

    if aktion == "bestaetigen":
        try:
            felder = kern.pruefe_felder(f, z.regeln)
        except kern.Fehler:  # keep what the owner typed
            con.execute("UPDATE vorschlag SET status = 'offen', werte = json_patch(werte, ?) WHERE id = ? AND status IN ('offen', 'wartet-ki')",
                        (json.dumps({k: f.get(k, "") for k in FELDER}, ensure_ascii=False), nr()))
            raise
        kern.bestaetige(con, nr(), felder)
        z.warne(con)
        return ""
    if aktion == "ablegen":
        con.execute("UPDATE vorschlag SET status = 'abgelegt' WHERE id = ? AND status IN ('offen', 'wartet-ki')", (nr(),))
        return ""
    if aktion == "doch":
        con.execute("UPDATE vorschlag SET status = iif(werte = '{}', 'wartet-ki', 'offen') WHERE id = ? AND status = 'abgelegt'", (nr(),))
        return ""
    if aktion == "manuell":
        kern.buche(con, kern.pruefe_felder(f, z.regeln))
        z.warne(con)
        return "buchungen"
    if aktion == "storno":
        kern.storniere(con, nr())
        return "buchungen"
    if aktion == "frist":
        con.execute("INSERT OR IGNORE INTO erledigt VALUES (?, ?)", (f.get("schluessel", ""), kern.jetzt()))
        return ""
    if aktion == "post-fertig":
        con.executemany("INSERT OR IGNORE INTO erledigt VALUES (?, ?)", [(s, kern.jetzt()) for s in f.get("schluessel", "").split()])
        return ""
    if aktion == "post-doch":
        con.execute("DELETE FROM erledigt WHERE schluessel IN (SELECT schluessel FROM post WHERE schluessel = ?)", (f.get("schluessel", ""),))
        return ""
    if aktion == "rechnung-neu":
        kern.rechnung_entwurf(con, f.get("kunde", ""), f.get("leistung", ""), kern.parse_posten(f.get("posten", "")))
        return "rechnungen"
    if aktion == "rechnung-weg":
        con.execute("DELETE FROM rechnung WHERE id = ? AND status = 'entwurf'", (nr(),))
        return "rechnungen"
    if aktion in ("rechnung-fest", "rechnung-storno"):
        pfade = (z.ordner / "firma.toml", z.ordner / "rechnungen")
        if aktion == "rechnung-fest":
            kern.rechnung_fest(con, nr(), rechnung.setzer(*pfade))
        else:
            alt = con.execute("SELECT nummer FROM rechnung WHERE id = ?", (nr(),)).fetchone()
            kern.rechnung_storno(con, nr(), rechnung.setzer(*pfade, alt and alt[0]))
        try:
            lade_hoch(z, con)
        except OSError as x:
            print(f"Rechnung noch nicht in Paperless: {type(x).__name__}", flush=True)
        return "rechnungen"
    if aktion == "rechnung-bezahlt":
        kern.rechnung_bezahlt(con, nr(), f.get("datum", ""))
        z.warne(con)
        return "rechnungen"
    if aktion == "databox-frei":
        con.execute("DELETE FROM merker WHERE name = 'databox-gesperrt'")
        return ""
    if aktion == "databox-holen":
        if z.box is None:
            raise kern.Fehler("Der DataBox-Abruf ist ausgeschaltet")
        databox.hole(con, z.box, f.get("applkey", ""), z.sende, z.ordner / "databox")
        try:
            lade_hoch(z, con)
        except OSError as x:
            print(f"Bescheid noch nicht in Paperless: {type(x).__name__}", flush=True)
        return ""
    return None


SEITEN = {"": ueberblick, "buchungen": buchungen, "rechnungen": rechnungen, "jahr": jahresabschluss}
ZURUECK = {"manuell": "buchungen", "storno": "buchungen", "rechnung-neu": "rechnungen", "rechnung-fest": "rechnungen",
           "rechnung-storno": "rechnungen", "rechnung-bezahlt": "rechnungen", "rechnung-weg": "rechnungen"}


def macher(z):
    class Anfrage(BaseHTTPRequestHandler):
        server_version, sys_version = "firma", ""

        def log_message(self, fmt, *args):  # no query strings in the journal
            print(self.command, self.path.split("?")[0], args[1] if len(args) > 1 else "", flush=True)

        def antwort(self, code, inhalt=b"", typ="text/html; charset=utf-8", **kopf):
            self.send_response(code)
            self.send_header("Content-Type", typ)
            self.send_header("Content-Length", str(len(inhalt)))
            self.send_header("Cache-Control", "no-store")
            for k, v in kopf.items():
                self.send_header(k.replace("_", "-"), v)
            self.end_headers()
            self.wfile.write(inhalt)

        def ziel(self):
            u = urllib.parse.urlsplit(self.path)
            # tailscale serve may or may not strip the mount path
            pfad = u.path.removeprefix("/zentrale").strip("/")
            return pfad, {k: v[0] for k, v in urllib.parse.parse_qs(u.query).items()}

        def drin(self):
            if z.ist_besitzer(self.headers.get("Cookie")):
                return True
            self.antwort(302, Location="/accounts/login/?next=/zentrale/")
            return False

        def do_GET(self):
            pfad, q = self.ziel()
            try:
                if not self.drin():
                    return
                con = z.con()
                try:
                    if pfad == "pdf":
                        r = con.execute("SELECT nummer FROM rechnung WHERE nummer = ?", (q.get("nummer", ""),)).fetchone()
                        if r is None:
                            return self.antwort(404, b"Nicht gefunden")
                        return self.antwort(200, (z.ordner / "rechnungen" / f"{r[0]}.pdf").read_bytes(), "application/pdf")
                    if pfad == "anhang":
                        r = con.execute("SELECT anhaenge FROM post WHERE schluessel = ?", (q.get("post", ""),)).fetchone()
                        nr, liste = q.get("nr", ""), json.loads(r[0]) if r else []
                        if not re.fullmatch(r"[0-9]{1,3}", nr) or int(nr) >= len(liste):
                            return self.antwort(404, b"Nicht gefunden")
                        datei = z.ordner / "post" / liste[int(nr)][1]
                        return self.antwort(200, datei.read_bytes(), mimetypes.guess_type(datei.name)[0] or "application/octet-stream")
                    if pfad == "export":
                        jahr = wahl(q, z)
                        with tempfile.TemporaryFile() as t:
                            export.paket(con, z.regeln, jahr, z.papier, z.ordner / "rechnungen", t)
                            t.seek(0)
                            return self.antwort(200, t.read(), "application/zip", Content_Disposition=f'attachment; filename="firma-{jahr}.zip"')
                    if pfad not in SEITEN:
                        return self.antwort(404, seite("Nicht gefunden", "").encode())
                    return self.antwort(200, SEITEN[pfad](z, con, q).encode())
                finally:
                    con.close()
            except kern.Fehler as f:
                self.antwort(400, seite("Geht so nicht", "", meldung=str(f)).encode())
            except OSError as f:
                print(f"{type(f).__name__}: {f}", flush=True)
                self.antwort(502, seite("Paperless antwortet nicht", "").encode())

        def do_POST(self):
            pfad, _ = self.ziel()
            laenge = int(self.headers.get("Content-Length") or 0)
            koerper = self.rfile.read(min(laenge, 1 << 20)).decode("utf-8", "replace")
            try:
                if self.headers.get("Origin") != z.ursprung:
                    return self.antwort(403, b"Falsche Herkunft")
                if not self.drin():
                    return
                f = {k: v[0] for k, v in urllib.parse.parse_qs(koerper).items()}
                con = z.con()
                try:
                    wohin = handle(z, con, pfad, f)
                finally:
                    con.close()
                if wohin is None:
                    return self.antwort(404, b"Nicht gefunden")
                self.antwort(303, Location=f"/zentrale/{wohin}")
            except kern.Fehler as f:
                self.antwort(303, Location=f"/zentrale/{ZURUECK.get(pfad, '')}?" + urllib.parse.urlencode({"fehler": str(f)}))
            except OSError as f:
                print(f"{type(f).__name__}: {f}", flush=True)
                self.antwort(502, seite("Paperless antwortet nicht", "").encode())

    return Anfrage


def diene(z, port):
    ThreadingHTTPServer(("127.0.0.1", port), macher(z)).serve_forever()
