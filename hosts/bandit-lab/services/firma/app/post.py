"""Mail intake, runs as mail-archiv and only reads the Maildir.

1. Mails in a folder or Gmail label "Firma", or addressed to one of `empfaenger` in mail.toml: attachments (else the
   text) go to the Paperless inbox.
2. INBOX, headers only: a recent mail from an Austrian authority goes to the overview, with its text and documents.
"""
import base64
import email
import email.policy
import email.utils
import hashlib
import html.parser
import json
import os
import re
import time
import tomllib
from pathlib import Path

ENDUNGEN = {".pdf", ".png", ".jpg", ".jpeg", ".tif", ".tiff", ".webp"}
BEHOERDEN = {"bmf.gv.at": "FinanzOnline", "svs.at": "SVS", "oesterreich.gv.at": "Mein Postkorb", "brz.gv.at": "Mein Postkorb",
             "wien.gv.at": "Stadt Wien"}
TAGE = 45  # INBOX: only recent mails; the folder Firma is always read in full
AUTOMATISCH = re.compile(r"^(automatische antwort|automatic reply|abwesenheit|out of office)", re.I)
# a copy of what the owner typed into a form, or a receipt for it
BESTAETIGUNG = re.compile(r"eingangsbestätigung|bestätigung ihrer e-mail|konto bestätigen|passwort vergessen", re.I)


class Text(html.parser.HTMLParser):
    def __init__(self):
        super().__init__()
        self.teile, self.stumm = [], 0

    def handle_starttag(self, t, _):
        self.stumm += t in ("style", "script")
        if t in ("br", "p", "tr", "div", "li"):
            self.teile.append("\n")

    def handle_endtag(self, t):
        self.stumm -= t in ("style", "script") and self.stumm > 0

    def handle_data(self, d):
        if not self.stumm:
            self.teile.append(d)


def mailtext(m):
    teil = m.get_body(("plain", "html"))
    if teil is None:
        return ""
    try:
        s = teil.get_content()
    except LookupError:  # unknown charset
        s = teil.get_payload(decode=True).decode("utf-8", "replace")
    if teil.get_content_type() == "text/html":
        p = Text()
        p.feed(s)
        s = "".join(p.teile)
    return "\n".join(filter(None, (" ".join(z.split()) for z in s.splitlines())))


def anhaenge(m):
    """[(file name, bytes)] of all PDFs and pictures; inline logos under 20 kB are skipped."""
    out = []
    for teil in m.walk():
        if teil.is_multipart():
            continue
        name = Path((teil.get_filename() or "").replace("\\", "/")).name
        endung = Path(name).suffix.lower()
        if teil.get_content_type() == "application/pdf":
            name, endung = name or "anhang.pdf", ".pdf"
        if endung not in ENDUNGEN:
            continue
        inhalt = teil.get_payload(decode=True) or b""
        if not inhalt or (endung != ".pdf" and teil.get_content_disposition() != "attachment" and len(inhalt) < 20000):
            continue
        stamm = re.sub(r"[^\w.\- ]", "_", Path(name).stem)[:80] or "anhang"
        out.append((stamm + endung, inhalt))
    return out


def adressen(m, *koepfe):
    return {a.lower() for _, a in email.utils.getaddresses([str(v) for k in koepfe for v in m.get_all(k, [])])}


def behoerde(m):
    for a in adressen(m, "From"):
        domain = a.rpartition("@")[2]
        for d, name in BEHOERDEN.items():
            if domain == d or domain.endswith("." + d):
                return name
    return None


def zeit(m, datei):
    """Seconds of the Date header. The file time is only a fallback: mbsync sets it to the day of the sync."""
    try:
        return email.utils.parsedate_to_datetime(str(m["Date"])).timestamp()
    except (TypeError, ValueError, OverflowError):
        return datei.stat().st_mtime


def einordnen(amt, m, text):
    """-> (kind, what to do). Fixed rules, no guessing: what no rule knows counts as something to do."""
    betreff, von = str(m["Subject"] or ""), str(m["From"] or "")
    if BESTAETIGUNG.search(betreff) or re.search(r"formularser(ver|vice)", von, re.I):
        return "ruhig", "Nichts zu tun: Bestätigung von etwas, das du selbst eingegeben hast."
    if amt == "Mein Postkorb":
        von_wem = re.search(r"^Absender\n(.+)$", text, re.M)
        bis = re.search(r"^Ende der Abholfrist\n(\d\d\.\d\d\.\d{4})", text, re.M)
        return "tun", ("Auf oesterreich.gv.at anmelden, „Mein Postkorb“ öffnen und das Dokument lesen."
                       + (f" Dokument von {von_wem[1]}" + (f", abholbar bis {bis[1]}." if bis else ".") if von_wem else ""))
    # Exchange marks its automatic replies like this; auto-generated alone can also be a real notification
    auto = str(m["Auto-Submitted"] or "no").lower()
    if AUTOMATISCH.search(betreff) or auto.startswith("auto-replied") or (auto != "no" and m["X-Auto-Response-Suppress"]):
        return "ruhig", "Nichts zu tun: automatische Antwort."
    if amt == "FinanzOnline":
        if "sicherheitsbenachrichtigung" in betreff.lower():
            return "tun", "Mail lesen: Warst du das selbst? Wenn nicht, die Hotline von FinanzOnline anrufen."
        return "tun", "In FinanzOnline anmelden und in der DataBox nachsehen."
    return "tun", "Mail lesen: Wird eine Antwort oder eine Unterlage verlangt, und bis wann?"


def notiz(amt, m, schluessel, konto, wann, frisch):
    text = mailtext(m)
    art, tun = einordnen(amt, m, text)
    return {"schluessel": schluessel, "amt": amt, "absender": str(m["From"] or ""), "konto": konto, "betreff": str(m["Subject"] or "(ohne Betreff)"),
            "datum": time.strftime("%Y-%m-%d", time.localtime(wann)), "art": "alt" if art == "tun" and not frisch else art, "tun": tun,
            "text": text[:50000], "anhaenge": [[name, base64.b64encode(inhalt).decode()] for name, inhalt in anhaenge(m)]}


def lege_ab(ziel, tmp, name, inhalt):
    """Complete file, readable for the group, then moved in one step so that Paperless never sees half a file."""
    fertig = f"{hashlib.sha256(inhalt).hexdigest()[:12]}-{name}"
    halb = tmp / (fertig + ".teil")
    halb.write_bytes(inhalt)
    halb.chmod(0o660)
    os.replace(halb, ziel / fertig)


def lauf(maildir, eingang, hinweise, tmp, stand, konfig):
    """-> (files stored, notes from authorities). `stand` remembers handled mails, one key per line."""
    fertig = set(stand.read_text().splitlines()) if stand.exists() else set()
    empfaenger = set()
    if konfig.exists():
        empfaenger = {a.lower() for a in tomllib.loads(konfig.read_text()).get("empfaenger", [])}
    dateien = notizen = 0
    with open(stand, "a") as merke:
        for konto in sorted(p for p in maildir.iterdir() if p.is_dir()):
            for ordner in sorted({p.parent for p in konto.rglob("cur")}):
                firma = ordner.name.lower() == "firma"
                if not firma and ordner.name != "INBOX":
                    continue
                for datei in sorted(p for d in ("cur", "new") for p in (ordner / d).glob("*")):
                    datei_key = f"{konto.name}/{ordner.name}/{datei.name.split(':2,')[0]}"
                    # "2:" = read by the version that takes over the content; every INBOX mail is looked at once more
                    gelesen = datei_key if firma else "2:" + datei_key
                    if gelesen in fertig:
                        continue
                    with open(datei, "rb") as f:
                        m = email.message_from_binary_file(f, policy=email.policy.default) if firma else \
                            email.parser.BytesHeaderParser(policy=email.policy.default).parse(f)
                    # the same mail can lie in two folders or accounts
                    kennung = str(m["Message-ID"] or datei_key).strip()
                    if not m["Message-ID"] and "amtid:" + hashlib.sha256(kennung.encode()).hexdigest() not in fertig:
                        kennung = f"{m['From']}|{m['Date']}|{m['Subject']}"
                    mail_key = "id:" + hashlib.sha256(kennung.encode()).hexdigest()
                    wann = zeit(m, datei)
                    frisch = wann > time.time() - TAGE * 86400
                    nehmen = firma or (frisch and empfaenger & adressen(m, "To", "Cc", "Delivered-To", "X-Original-To"))
                    if nehmen and mail_key not in fertig:
                        if not firma:
                            m = email.message_from_bytes(datei.read_bytes(), policy=email.policy.default)
                        stuecke = anhaenge(m)
                        if not stuecke and firma and (text := mailtext(m)):
                            kopf = f"Von: {m['From']}\nDatum: {m['Date']}\nBetreff: {m['Subject']}\n\n"
                            stuecke = [("mail.txt", (kopf + text).encode())]
                        for name, inhalt in stuecke:
                            lege_ab(eingang, tmp, name, inhalt)
                            dateien += 1
                        merke.write(mail_key + "\n")
                        fertig.add(mail_key)
                    # "amt" + key: the first version left a note without any content, also for old mails
                    if (amt := behoerde(m)) and "post" + mail_key not in fertig and (frisch or "amt" + mail_key in fertig):
                        ganz = email.message_from_bytes(datei.read_bytes(), policy=email.policy.default)
                        lege_ab(hinweise, hinweise, "hinweis.json", json.dumps(notiz(amt, ganz, mail_key[3:19], konto.name, wann, frisch)).encode())
                        merke.write("post" + mail_key + "\n")
                        fertig.add("post" + mail_key)
                        notizen += 1
                    merke.write(gelesen + "\n")
                    merke.flush()
    return dateien, notizen
