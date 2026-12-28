"""FinanzOnline DataBox web service (BMF, state 2026-10-29). Off until the owner has credentials and a Herstellerkennung.

The list is only read. Fetching an entry marks it as read in FinanzOnline, so that needs a click.
No retries: a wrong PIN locks the user. Any error stops all calls until the owner releases them on the page.
"""
import base64
import hashlib
import urllib.request
import xml.etree.ElementTree as ET
from datetime import datetime, timedelta

import kern

SESSION_NS = "https://finanzonline.bmf.gv.at/fon/ws/session"
DATABOX_NS = "https://finanzonline.bmf.gv.at/fon/ws/databox"
SESSION_URL = "https://finanzonline.bmf.gv.at/fonws/ws/session"
DATABOX_URL = "https://finanzonline.bmf.gv.at/fon/ws/databox"
SOAP = "http://schemas.xmlsoap.org/soap/envelope/"


class DataboxFehler(kern.Fehler):
    pass


def ruf(url, ns, aktion, felder):
    h = ET.Element(f"{{{SOAP}}}Envelope")
    r = ET.SubElement(ET.SubElement(h, f"{{{SOAP}}}Body"), f"{{{ns}}}{aktion}Request")
    for k, v in felder:
        ET.SubElement(r, f"{{{ns}}}{k}").text = v
    req = urllib.request.Request(url, data=ET.tostring(h, encoding="utf-8", xml_declaration=True),
                                 headers={"Content-Type": "text/xml; charset=utf-8", "SOAPAction": f'"{aktion}"'})
    with urllib.request.urlopen(req, timeout=60) as a:
        baum = ET.fromstring(a.read())
    antwort = baum.find(f".//{{{ns}}}{aktion}Response")
    if antwort is None:
        raise DataboxFehler(f"DataBox: unerwartete Antwort bei {aktion}")
    rc = (antwort.findtext(f"{{{ns}}}rc") or "").strip()
    if rc != "0":
        raise DataboxFehler(f"DataBox: Fehler {rc} bei {aktion}: {antwort.findtext(f'{{{ns}}}msg') or 'ohne Text'}")
    return antwort


class Databox:
    """zugang: tid, benid, pin, herstellerid"""

    def __init__(self, zugang, session_url=SESSION_URL, databox_url=DATABOX_URL):
        self.z, self.surl, self.durl = zugang, session_url, databox_url

    def __enter__(self):
        a = ruf(self.surl, SESSION_NS, "login", [(k, self.z[k]) for k in ("tid", "benid", "pin", "herstellerid")])
        self.id = a.findtext(f"{{{SESSION_NS}}}id")
        return self

    def __exit__(self, *_):
        try:
            ruf(self.surl, SESSION_NS, "logout", self._wer())
        except (OSError, ET.ParseError, DataboxFehler) as e:
            print(f"Logout: {type(e).__name__}", flush=True)

    def _wer(self):
        return [("tid", self.z["tid"]), ("benid", self.z["benid"]), ("id", self.id)]

    def liste(self, von, bis):
        """Read and unread entries. The service allows 7 days per call and 31 days back."""
        a = ruf(self.durl, DATABOX_NS, "getDatabox", self._wer() + [
            ("erltyp", ""), ("ts_zust_von", von.strftime("%Y-%m-%dT%H:%M:%S")), ("ts_zust_bis", bis.strftime("%Y-%m-%dT%H:%M:%S"))])
        return [{f: (e.findtext(f"{{{DATABOX_NS}}}{f}") or "").strip() for f in ("applkey", "betreff", "anbringen", "filebez", "ts_zust", "fileart")}
                for e in a.findall(f"{{{DATABOX_NS}}}result")]

    def eintrag(self, applkey):
        return base64.b64decode(ruf(self.durl, DATABOX_NS, "getDataboxEntry", self._wer() + [("applkey", applkey)])
                                .findtext(f"{{{DATABOX_NS}}}result") or "")


def gesperrt(con):
    r = con.execute("SELECT wert FROM merker WHERE name = 'databox-gesperrt'").fetchone()
    return r[0] if r else None


def _stopp(con, e, sende):
    con.execute("INSERT OR REPLACE INTO merker VALUES ('databox-gesperrt', ?)", (str(e) or type(e).__name__,))
    sende("DataBox angehalten", "Der Abruf hat einen Fehler gemeldet und pausiert. Details auf der Firmenseite.")


def lauf(con, box, sende, jetzt=None):
    """New entries -> message and deadline. Nothing is fetched, so nothing is marked as read."""
    if gesperrt(con):
        return 0
    jetzt = jetzt or datetime.now()
    alt = con.execute("SELECT wert FROM merker WHERE name = 'databox-bis'").fetchone()
    # one day of overlap; a gap after a pause is closed as far back as the service allows
    von = max(datetime.fromisoformat(alt[0]) - timedelta(days=1) if alt else jetzt - timedelta(days=7), jetzt - timedelta(days=30))
    liste = []
    try:
        with box:
            while von < jetzt:
                bis = min(von + timedelta(days=7), jetzt)
                liste += box.liste(von, bis)
                von = bis
    except (OSError, ET.ParseError, DataboxFehler) as e:
        _stopp(con, e, sende)
        return 0
    neu = 0
    for e in liste:
        titel = e["betreff"] or e["anbringen"] or e["filebez"]
        if con.execute("INSERT OR IGNORE INTO databox (applkey, betreff, zugestellt, dateiart) VALUES (?, ?, ?, ?)", (e["applkey"], titel, e["ts_zust"], e["fileart"])).rowcount:
            neu += 1
            kern.neue_frist(con, f"databox-{e['applkey']}", "Neuen Bescheid in der DataBox prüfen",
                            datetime.fromisoformat(e["ts_zust"]).date() + timedelta(days=7), "https://finanzonline.bmf.gv.at")
    con.execute("INSERT OR REPLACE INTO merker VALUES ('databox-bis', ?)", (jetzt.isoformat(timespec="seconds"),))
    if neu:
        sende("Neue Post vom Finanzamt", f"{neu} neue Einträge in der DataBox.")
    return neu


def hole(con, box, applkey, sende, ablage):
    """The owner's click: fetches one entry. It is marked as read by then, so the original goes to disk first;
    lade_hoch brings it to Paperless and tries again if that fails."""
    if grund := gesperrt(con):
        raise kern.Fehler(f"DataBox ist angehalten: {grund}")
    r = con.execute("SELECT * FROM databox WHERE applkey = ?", (applkey,)).fetchone()
    if r is None or r["geholt_am"]:
        raise kern.Fehler("Dieser Eintrag ist schon abgeholt")
    try:
        with box:
            inhalt = box.eintrag(applkey)
    except (OSError, ET.ParseError, DataboxFehler) as e:
        _stopp(con, e, sende)
        raise kern.Fehler(f"Abholen fehlgeschlagen: {e}") from None
    art = r["dateiart"].lower() if r["dateiart"].upper() in ("XML", "ZIP") else "pdf"
    name = f"databox-{r['zugestellt'][:10]}-{hashlib.sha256(applkey.encode()).hexdigest()[:8]}.{art}"
    ablage.mkdir(mode=0o700, exist_ok=True)
    (ablage / name).write_bytes(inhalt)
    # Paperless cannot read archives: those stay on disk only
    con.execute("UPDATE databox SET geholt_am = ?, datei = ?, paperless_ok = ? WHERE applkey = ?", (kern.jetzt(), name, art == "zip", applkey))


def lade_hoch(con, papier, ablage):
    for r in con.execute("SELECT * FROM databox WHERE datei IS NOT NULL AND paperless_ok = 0").fetchall():
        papier.hochladen(r["datei"], (ablage / r["datei"]).read_bytes(), r["betreff"], "Behörde", "text/plain" if r["datei"].endswith("xml") else "application/pdf")
        con.execute("UPDATE databox SET paperless_ok = 1 WHERE applkey = ?", (r["applkey"],))
