"""Mail intake, runs as mail-archiv and only reads the Maildir.

1. Mails in a folder or Gmail label "Firma", or addressed to one of `empfaenger` in mail.toml: attachments (else the
   text) go to the Paperless inbox.
2. INBOX, headers only: a sender from an Austrian authority leaves a note for the overview, nothing is copied.
"""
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
BEHOERDEN = {"bmf.gv.at": "FinanzOnline", "svs.at": "SVS", "oesterreich.gv.at": "Mein Postkorb", "wien.gv.at": "Stadt Wien"}
TAGE = 45  # INBOX: only recent files; the folder Firma is always read in full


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
    s = teil.get_content()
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
                    if not firma and datei.stat().st_mtime < time.time() - TAGE * 86400:
                        continue
                    datei_key = f"{konto.name}/{ordner.name}/{datei.name.split(':2,')[0]}"
                    if datei_key in fertig:
                        continue
                    with open(datei, "rb") as f:
                        m = email.message_from_binary_file(f, policy=email.policy.default) if firma else \
                            email.parser.BytesHeaderParser(policy=email.policy.default).parse(f)
                    # the same mail can lie in two folders or accounts
                    mail_key = "id:" + hashlib.sha256(str(m["Message-ID"] or datei_key).strip().encode()).hexdigest()
                    nehmen = firma or empfaenger & adressen(m, "To", "Cc", "Delivered-To", "X-Original-To")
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
                    if (amt := behoerde(m)) and "amt" + mail_key not in fertig:
                        lege_ab(hinweise, hinweise, "hinweis.json", json.dumps({"amt": amt, "schluessel": mail_key[3:19]}).encode())
                        merke.write("amt" + mail_key + "\n")
                        fertig.add("amt" + mail_key)
                        notizen += 1
                    merke.write(datei_key + "\n")
                    merke.flush()
    return dateien, notizen
