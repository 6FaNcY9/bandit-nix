#!/usr/bin/env python3
"""Flat alert for Isa: new willhaben / ImmobilienScout24 Suchagent mails -> one mail with the listing links.

No AI, stdlib only. Runs from a systemd timer on bandit-lab (default.nix).
  wohnung.py            read IMAP, send new links by SMTP, mark them seen, ntfy the owner
  wohnung.py --dry-run  print what would be sent; send nothing, mark nothing
  wohnung.py selftest
Env: MAIL_USER, MAIL_PASS, MAIL_TO (comma-separated; from the sops secret wohnung-env),
NTFY_URL, NTFY_TOPIC, NTFY_TOKEN (lab publisher), STATE_DIRECTORY (systemd),
PAGE_BASE (public base URL of the list page; the page lives at web/<page-token>/index.html).
"""
import email
import email.policy
import html
import imaplib
import os
import re
import secrets
import smtplib
import sys
import tempfile
import time
import urllib.request
from email.message import EmailMessage
from pathlib import Path

HOST = "mail.infomaniak.com"
DAYS = 3
SENDERS = ["willhaben", "immobilienscout24"]
STATE = Path(os.environ.get("STATE_DIRECTORY", ".")) / "seen.txt"
STATUS = STATE.with_name("status")
LAST_ERROR = STATE.with_name("last-error")
TOKEN = STATE.with_name("page-token")
LISTING = re.compile(r"https://www\.willhaben\.at/iad/immobilien/d/[^\s?#\"'<>]+|https://www\.immobilienscout24\.at/expose/[0-9a-f]+")
MONTHS = "Jan Feb Mar Apr May Jun Jul Aug Sep Oct Nov Dec".split()


def listing_links(text):
    return list(dict.fromkeys(LISTING.findall(text)))


def label(url):
    # willhaben slug: .../wien/wien-1170-hernals/gemuetliche-helle-wohnung-...-2060015453/
    m = re.search(r"/wien/wien-(\d{4})-([^/]+)/(.+?)-\d+/?$", url)
    if not m:
        return "ImmobilienScout24-Inserat" if "immobilienscout24" in url else "Inserat"
    return f"{m[1]} {m[2].replace('-', ' ').title()}: {m[3].replace('-', ' ')}"


def mail_links(raw):
    msg = email.message_from_bytes(raw, policy=email.policy.default)
    text = ""
    for part in msg.walk():
        if part.get_content_type() in ("text/plain", "text/html"):
            try:
                text += html.unescape(part.get_content()) + "\n"  # &amp; must not end up in a URL
            except Exception:
                continue
    return listing_links(text)


def fetch_links(user, password):
    t = time.gmtime(time.time() - DAYS * 86400)
    since = f"{t.tm_mday:02d}-{MONTHS[t.tm_mon - 1]}-{t.tm_year}"  # IMAP wants English months
    found = []
    with imaplib.IMAP4_SSL(HOST, 993, timeout=60) as imap:
        imap.login(user, password)
        imap.select("INBOX", readonly=True)  # never changes the read state
        for sender in SENDERS:
            _, data = imap.search(None, "SINCE", since, "FROM", f'"{sender}"')
            for num in data[0].split():
                _, msg = imap.fetch(num, "(BODY.PEEK[])")
                found += mail_links(msg[0][1])
    return list(dict.fromkeys(found))


def body(new, url=None):
    text = "Hallo,\n\nneue Wohnungen (Wien, 2 Zimmer, bis 750 €):\n\n"
    text += "\n\n".join(f"{i}) {label(u)}\n   {u}" for i, u in enumerate(new, 1))
    if url:
        text += f"\n\nAlle Wohnungen auf einer Seite: {url}"
    text += ("\n\nSchnell anrufen und fragen: \"Vergeben Sie nach Reihenfolge? Wenn sie mir gefällt, "
             "sage ich beim Termin sofort zu.\"\nNie vor der Besichtigung zahlen.\n\nViel Glück!\n")
    return text


def send(user, password, to, new, url):
    msg = EmailMessage()
    msg["From"], msg["To"], msg["Subject"] = user, ", ".join(to), f"{len(new)} neue Wohnungen für dich"
    msg.set_content(body(new, url))
    with smtplib.SMTP_SSL(HOST, 465, timeout=60) as smtp:
        smtp.login(user, password)
        smtp.send_message(msg)


def ntfy(text):
    url, topic, token = (os.environ.get(k) for k in ("NTFY_URL", "NTFY_TOPIC", "NTFY_TOKEN"))
    if not (url and topic and token):
        print(f"kein ntfy konfiguriert: {text}", file=sys.stderr)
        return
    req = urllib.request.Request(f"{url}/{topic}", data=text.encode(), method="POST",
                                 headers={"Authorization": f"Bearer {token}", "Title": "Wohnung"})
    try:
        urllib.request.urlopen(req, timeout=20).close()
    except Exception as e:  # a lost push must not resend the mail
        print(f"ntfy fehlgeschlagen: {e}", file=sys.stderr)


def page_url(token):
    base = os.environ.get("PAGE_BASE")
    return f"{base.rstrip('/')}/{token}/" if base else None


def page_token():
    if TOKEN.exists():
        return TOKEN.read_text().strip()
    token = secrets.token_urlsafe(16)
    TOKEN.touch(mode=0o600, exist_ok=False)
    TOKEN.write_text(token)
    ntfy(f"Wohnungs-Seite: {page_url(token) or token}")
    return token


CSS = ("body{font:17px/1.4 system-ui,sans-serif;margin:0 auto;max-width:40em;padding:1em;color:#222;background:#fafafa}"
       "h1{font-size:1.4em}.hint{background:#fff3cd;padding:.6em;border-radius:6px}"
       "ul{list-style:none;padding:0}li{background:#fff;margin:.5em 0;padding:.7em;border-radius:6px;box-shadow:0 1px 2px #0002}"
       "a{color:#0b57d0;font-size:1.05em;word-break:break-word}small{color:#666;display:block}")


def render_page(rows, checked):
    """rows: (date, url) oldest first, as in found.tsv; the page shows newest first."""
    e = html.escape
    items = "".join(f'<li><small>{e(d)}</small><a href="{e(u)}" target="_blank" rel="noopener">{e(label(u))}</a></li>'
                    for d, u in reversed(rows))
    return ('<!doctype html><html lang="de"><head><meta charset="utf-8">'
            '<meta name="viewport" content="width=device-width,initial-scale=1"><meta name="robots" content="noindex">'
            f'<title>Wohnungen</title><style>{CSS}</style></head><body><h1>Wohnungen (Wien, 2 Zimmer, bis 750 €)</h1>'
            '<p class="hint">Schnell anrufen, nie vor der Besichtigung zahlen.</p>'
            f'<p>Zuletzt geprüft: {e(checked)}</p>'
            + (f"<ul>{items}</ul>" if rows else "<p>Noch keine Wohnungen gefunden.</p>")
            + "</body></html>\n")


def write_page(state, token, checked):
    found = state / "found.tsv"
    rows = [tuple(line.split("\t", 1)) for line in found.read_text().splitlines() if "\t" in line] if found.exists() else []
    web = state / "web"
    (web / token).mkdir(parents=True, exist_ok=True)
    (web / "index.html").write_text("")  # the server would list the token dir otherwise
    (web / token / "index.html").write_text(render_page(rows, checked))


def write_status(now, sent, count):
    old = STATUS.read_text() if STATUS.exists() else ""
    last = sent or (re.search(r"sent=(\S+)", old) or [None, "-"])[1]
    STATUS.write_text(f"run={now} sent={last} count={count}\n")


def run(dry):
    user, password = os.environ.get("MAIL_USER"), os.environ.get("MAIL_PASS")
    to = [a.strip() for a in os.environ.get("MAIL_TO", "").split(",") if a.strip()]
    if not (user and password and to):
        raise SystemExit("Secret wohnung-env fehlt oder ist unvollständig (MAIL_USER, MAIL_PASS, MAIL_TO)")
    seen = set(STATE.read_text().split()) if STATE.exists() else set()
    new = [u for u in fetch_links(user, password) if u not in seen]
    now = time.strftime("%Y-%m-%dT%H:%M")
    if dry:
        print(f"An: {', '.join(to)}\nBetreff: {len(new)} neue Wohnungen für dich\n\n{body(new)}" if new else "Nichts Neues.")
        return
    token = page_token()
    if new:
        send(user, password, to, new, page_url(token))
        with STATE.open("a") as f:  # only after the mail went out, so nothing is lost
            f.write("".join(u + "\n" for u in new))
        with STATE.with_name("found.tsv").open("a") as f:
            f.write("".join(f"{time.strftime('%Y-%m-%d %H:%M')}\t{u}\n" for u in new))
        ntfy(f"{len(new)} neue Wohnungen an Isa geschickt")
    write_status(now, now if new else None, len(new))
    write_page(STATE.parent, token, time.strftime("%Y-%m-%d %H:%M"))
    print(f"{len(new)} neue Wohnungen")


def main(args):
    if args == ["selftest"]:
        return selftest()
    try:
        run(args == ["--dry-run"])
        LAST_ERROR.unlink(missing_ok=True)
    except BaseException as e:
        short = str(e)[:150] or type(e).__name__
        print(f"Fehler: {short}", file=sys.stderr)
        # push an error once, not every 15 minutes while it lasts
        if "--dry-run" not in args and (not LAST_ERROR.exists() or LAST_ERROR.read_text() != short):
            ntfy(f"Wohnungs-Dienst Fehler: {short}")
            try:
                LAST_ERROR.write_text(short)
            except OSError:
                pass
        # timer runs exit 0: the error is on ntfy, and a failed unit would make lab-update roll the whole deploy back
        sys.exit(1 if "--dry-run" in args else 0)


def selftest():
    t = ('x https://www.willhaben.at/iad/immobilien/d/mietwohnungen/wien/wien-1170-hernals/helle-wohnung-2060015453/?utm=1 '
         '<a href="https://www.immobilienscout24.at/expose/6b12bb0d43d7e5bc1a6739df">x</a> https://www.willhaben.at/iad/immobilien/')
    links = listing_links(t)
    assert links == ["https://www.willhaben.at/iad/immobilien/d/mietwohnungen/wien/wien-1170-hernals/helle-wohnung-2060015453/",
                     "https://www.immobilienscout24.at/expose/6b12bb0d43d7e5bc1a6739df"], links
    assert label(links[0]) == "1170 Hernals: helle wohnung", label(links[0])
    assert label(links[1]) == "ImmobilienScout24-Inserat"
    raw = ("From: agent@willhaben.at\nContent-Type: text/html; charset=utf-8\n\n"
           '<a href="https://www.immobilienscout24.at/expose/abc123&amp;x=1">a</a>').encode()
    assert mail_links(raw) == ["https://www.immobilienscout24.at/expose/abc123"], mail_links(raw)
    b = body(links)
    assert b.count("\n1) 1170 Hernals") == 1 and "\n2) ImmobilienScout24-Inserat" in b and "Nie vor der Besichtigung zahlen." in b
    assert "Alle Wohnungen auf einer Seite: https://x/t/" in body(links, "https://x/t/") and "Seite" not in b
    with tempfile.TemporaryDirectory() as d:
        state = Path(d)
        write_page(state, "tok", "2026-12-05 10:00")
        page = (state / "web/tok/index.html").read_text()
        assert "Noch keine Wohnungen" in page and "<li>" not in page and 'content="noindex"' in page
        assert (state / "web/index.html").read_text() == ""
        (state / "found.tsv").write_text(f"2026-12-01 09:00\t{links[0]}\n2026-12-02 09:00\thttps://x/<b>\"&\n")
        write_page(state, "tok", "2026-12-05 10:15")
        page = (state / "web/tok/index.html").read_text()
        assert "<b>" not in page and 'href="https://x/&lt;b&gt;&quot;&amp;"' in page, page
        assert page.index("2026-12-02") < page.index("2026-12-01") and "Zuletzt geprüft: 2026-12-05 10:15" in page
        assert "Noch keine" not in page and 'rel="noopener"' in page
    print("selftest ok")


if __name__ == "__main__":
    main(sys.argv[1:])
