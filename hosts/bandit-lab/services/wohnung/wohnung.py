#!/usr/bin/env python3
"""Flat alert for Isa: new Suchagent mails (willhaben, ImmobilienScout24, ...) and two public listing pages
(GESIBA, Moritz; hourly) -> one mail with the listing links.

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
from urllib.parse import urljoin, urlsplit
from email.message import EmailMessage
from pathlib import Path

HOST = "mail.infomaniak.com"
DAYS = 3
# IMAP FROM matches substrings: one distinctive part per site.
# ehl.at: sender only, their listing link pattern is unknown (not in SITES yet).
SENDERS = ["willhaben", "immobilienscout24", "immowelt", "wohnnet.at", "derstandard.at", "ohne-makler.at", "bwsg.at",
           "egw.at", "genossenschaften.immo", "sofort-wohnen.at", "3si.at", "brichard-makler.at", "ehl.at"]
STATE = Path(os.environ.get("STATE_DIRECTORY", ".")) / "seen.txt"
STATUS = STATE.with_name("status")
LAST_ERROR = STATE.with_name("last-error")
TOKEN = STATE.with_name("page-token")
# Listing link per site (patterns from ~/Documents/wohnung-quellen.md). They end before any query string,
# which drops tracking params; willhaben adId and GESIBA objektnummer are the id and stay.
SITES = [r"willhaben\.at/iad/immobilien/d/[^\s?#\"'<>]+", r"willhaben\.at/iad/object\?adId=\d+",
         r"immobilienscout24\.at/expose/[0-9a-f]+", r"immowelt\.at/expose/(?:[0-9a-f-]{36}|[0-9a-z]{7}\b)",
         r"wohnnet\.at/immobilien/[a-z0-9-]+-miete-\d+-zimmer-\d+", r"immobilien\.derstandard\.at/detail/\d+",
         r"ohne-makler\.at/immobilie/\d+/", r"bwsg\.at/objekt/[a-z0-9-]+/", r"egw\.at/suche/\d+-[a-z0-9-]+",
         r"genossenschaften\.immo/immobilien/regionen/wien/[^/\s\"'<>]+/[^/\s\"'<>]+/\d+/",
         r"sofort-wohnen\.at/wohnobjekt/\d+-[a-z0-9-]+", r"3si\.at/de/immobilien/[a-z0-9-]+-\d+/",
         r"brichard-makler\.at/immobiliensuche/[a-z0-9-]+-\d+-\d+/",
         r"gesiba\.at/immobilien/wohnungen/objekt\?objektnummer=\d+", r"moritz-immobilien\.at/objekt/\d+"]
LISTING = re.compile(r"https?://(?:www\.)?(" + "|".join(SITES) + ")")
NO_WWW = ("immobilien.derstandard.at", "genossenschaften.immo", "sofort-wohnen.at", "brichard-makler.at")
NAMES = {"willhaben.at": "willhaben-Inserat", "immobilienscout24.at": "ImmobilienScout24-Inserat",
         "immowelt.at": "immowelt-Inserat", "wohnnet.at": "wohnnet", "immobilien.derstandard.at": "DER STANDARD-Inserat",
         "ohne-makler.at": "ohne-makler-Inserat", "bwsg.at": "Genossenschaft BWSG", "egw.at": "Genossenschaft EGW",
         "genossenschaften.immo": "genossenschaften.immo-Inserat", "sofort-wohnen.at": "Genossenschaft sofort-wohnen",
         "3si.at": "Makler 3SI", "brichard-makler.at": "Makler BRICHARD",
         "gesiba.at": "GESIBA (ungefiltert)", "moritz-immobilien.at": "Makler Moritz (ungefiltert)"}
SLUGGED = ("wohnnet.at", "bwsg.at", "egw.at", "sofort-wohnen.at", "3si.at", "brichard-makler.at")  # readable last path part
# Public pages without a mail alert, fetched at most once per hour; not filtered by rooms/price.
PAGES = ["https://www.gesiba.at/immobilien/wohnungen", "https://www.moritz-immobilien.at/objektsuche"]
MONTHS = "Jan Feb Mar Apr May Jun Jul Aug Sep Oct Nov Dec".split()


def listing_links(text):
    # one form per listing (https, www. only where the site uses it) so seen.txt dedupes across sources
    return list(dict.fromkeys(f"https://{'' if u.startswith(NO_WWW) else 'www.'}{u}" for u in LISTING.findall(text)))


def label(url):
    # willhaben slug: .../wien/wien-1170-hernals/gemuetliche-helle-wohnung-...-2060015453/
    m = re.search(r"willhaben.*/wien/wien-(\d{4})-([^/]+)/(.+?)-\d+/?$", url)
    if m:
        return f"{m[1]} {m[2].replace('-', ' ').title()}: {m[3].replace('-', ' ')}"
    host = (urlsplit(url).hostname or "").removeprefix("www.")
    name = NAMES.get(host, "Inserat")
    if host in SLUGGED:  # e.g. 95845-gesiba-mietobjekt-in-danzergasse-110-1220-wien
        name += ": " + re.sub(r"^\d+-|(-\d+)+$", "", url.rstrip("/").rsplit("/", 1)[-1]).replace("-", " ")
    return name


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


def page_links(url, text):
    """Listing links in a fetched page; relative hrefs are made absolute first."""
    text = html.unescape(text)
    return listing_links(text + " " + " ".join(urljoin(url, h) for h in re.findall(r"""href=["']([^"']+)""", text)))


def http_get(url):
    req = urllib.request.Request(url, headers={"User-Agent": "wohnung-alert (privat)"})
    with urllib.request.urlopen(req, timeout=30) as r:
        return r.read().decode("utf-8", "replace")


def check_pages(state, seen, dry, get=http_get):
    """New links from PAGES, at most once per hour. One failing page is reported once and skipped."""
    stamp = state / "pages-checked"
    if not dry and stamp.exists() and time.time() - stamp.stat().st_mtime < 3600:
        return []
    if not dry:
        stamp.touch()
    new = []
    for url in PAGES:
        host = urlsplit(url).hostname.removeprefix("www.")
        try:
            links = [u for u in page_links(url, get(url)) if u not in seen]
        except Exception as e:
            short = f"Seite {host}: {str(e)[:120] or type(e).__name__}"
            print(short, file=sys.stderr)
            if not dry:
                ntfy_once(state / f"error-{host}", short)
            continue
        known = state / f"page-{host}"
        if dry:
            new += links if known.exists() else []
            continue
        (state / f"error-{host}").unlink(missing_ok=True)
        if not known.exists():
            # first fetch lists all old listings: mark them seen without mailing, so Isa gets no flood
            with (state / "seen.txt").open("a") as f:
                f.write("".join(u + "\n" for u in links))
            known.touch()
            continue
        new += links
    return new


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


def ntfy_once(path, short):
    # push an error once, not every 15 minutes while it lasts
    if not path.exists() or path.read_text() != short:
        ntfy(f"Wohnungs-Dienst Fehler: {short}")
        try:
            path.write_text(short)
        except OSError:
            pass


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
    """rows: (date, url[, text]) oldest first, as in found.tsv; the page shows newest first."""
    e = html.escape
    items = "".join(f'<li><small>{e(r[0])}</small><a href="{e(r[1])}" target="_blank" rel="noopener">{e(r[2] if len(r) > 2 else label(r[1]))}</a></li>'
                    for r in reversed(rows))
    return ('<!doctype html><html lang="de"><head><meta charset="utf-8">'
            '<meta name="viewport" content="width=device-width,initial-scale=1"><meta name="robots" content="noindex">'
            f'<title>Wohnungen</title><style>{CSS}</style></head><body><h1>Wohnungen (Wien, 2 Zimmer, bis 750 €)</h1>'
            '<p class="hint">Schnell anrufen, nie vor der Besichtigung zahlen.</p>'
            f'<p>Zuletzt geprüft: {e(checked)}</p>'
            + (f"<ul>{items}</ul>" if rows else "<p>Noch keine Wohnungen gefunden.</p>")
            + "</body></html>\n")


def write_page(state, token, checked):
    found = state / "found.tsv"
    rows = [tuple(line.split("\t", 2)) for line in found.read_text().splitlines() if "\t" in line] if found.exists() else []
    web = state / "web"
    (web / token).mkdir(parents=True, exist_ok=True)
    (web / "index.html").write_text("")  # the server would list the token dir otherwise
    (web / token / "index.html").write_text(render_page(rows, checked))


def write_status(now, sent, count):
    old = STATUS.read_text() if STATUS.exists() else ""
    last = sent or (re.search(r"sent=(\S+)", old) or [None, "-"])[1]
    STATUS.write_text(f"run={now} sent={last} count={count}\n")


def add_seed(state, seen, seed):
    """Hand-checked listings (SEED_FILE: date<TAB>url<TAB>text) go on the page once, without a mail."""
    rows = [line.split("\t") for line in seed.read_text().splitlines() if line.count("\t") == 2]
    rows = [r for r in rows if r[1] not in seen]
    if rows:
        with (state / "found.tsv").open("a") as f:
            f.write("".join("\t".join(r) + "\n" for r in rows))
        with (state / "seen.txt").open("a") as f:
            f.write("".join(r[1] + "\n" for r in rows))
        seen.update(r[1] for r in rows)


def run(dry):
    user, password = os.environ.get("MAIL_USER"), os.environ.get("MAIL_PASS")
    to = [a.strip() for a in os.environ.get("MAIL_TO", "").split(",") if a.strip()]
    if not (user and password and to):
        raise SystemExit("Secret wohnung-env fehlt oder ist unvollständig (MAIL_USER, MAIL_PASS, MAIL_TO)")
    seen = set(STATE.read_text().split()) if STATE.exists() else set()
    new = [u for u in fetch_links(user, password) if u not in seen]
    new += [u for u in check_pages(STATE.parent, seen, dry) if u not in new]
    now = time.strftime("%Y-%m-%dT%H:%M")
    if dry:
        print(f"An: {', '.join(to)}\nBetreff: {len(new)} neue Wohnungen für dich\n\n{body(new)}" if new else "Nichts Neues.")
        return
    token = page_token()
    if os.environ.get("SEED_FILE"):
        add_seed(STATE.parent, seen, Path(os.environ["SEED_FILE"]))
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
        if "--dry-run" not in args:
            ntfy_once(LAST_ERROR, short)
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
        seed = state / "seed.tsv"
        seed.write_text(f"2026-12-05 05:10\t{links[1]}\t1120 Meidling <49 m²>\nkaputt\n")
        seen = {links[0]}
        add_seed(state, seen, seed)
        add_seed(state, seen, seed)  # second run adds nothing
        assert (state / "found.tsv").read_text().count(links[1]) == 1 and links[1] in (state / "seen.txt").read_text()
        write_page(state, "tok", "2026-12-05 10:30")
        page = (state / "web/tok/index.html").read_text()
        assert "1120 Meidling &lt;49 m²&gt;" in page and page.index("Meidling") < page.index("2026-12-02"), page
    examples = ["https://www.willhaben.at/iad/object?adId=1703024041",
                "https://www.immobilienscout24.at/expose/69abfd0afb3a4598c5ff5c09",
                "https://www.immowelt.at/expose/2yxxu4s", "https://www.immowelt.at/expose/06a362e3-7417-44c0-96bd-099481c7bcaf",
                "https://www.wohnnet.at/immobilien/mietwohnung-3100-st-poelten-miete-3-zimmer-297404801",
                "https://immobilien.derstandard.at/detail/15169218", "https://www.ohne-makler.at/immobilie/441780/",
                "https://www.bwsg.at/objekt/unbefristete-2-zimmerwohnung-in-kapfenberg/",
                "https://www.egw.at/suche/11351-45-m-lager-top-1-3",
                "https://genossenschaften.immo/immobilien/regionen/wien/wien-11-simmering/wien/153760/",
                "https://sofort-wohnen.at/wohnobjekt/95845-gesiba-mietobjekt-in-danzergasse-110-1220-wien",
                "https://www.3si.at/de/immobilien/1170-wien-3-zimmer-mietwohnung-22978/",
                "https://brichard-makler.at/immobiliensuche/wohnung-in-wien-mieten-6876-1796/",
                "https://www.gesiba.at/immobilien/wohnungen/objekt?objektnummer=01000141711",
                "https://www.moritz-immobilien.at/objekt/17473213"]
    assert listing_links(" ".join(examples)) == examples, listing_links(" ".join(examples))
    # tracking params go, scheme/www are normalised, the willhaben adId stays
    assert listing_links("http://willhaben.at/iad/object?adId=17&utm=x https://www.moritz-immobilien.at/objekt/5?from=a "
                         "https://www.immowelt.at/expose/2yxxu4s?ref=m https://www.sofort-wohnen.at/wohnobjekt/1-a-b?s=1") == [
        "https://www.willhaben.at/iad/object?adId=17", "https://www.moritz-immobilien.at/objekt/5",
        "https://www.immowelt.at/expose/2yxxu4s", "https://sofort-wohnen.at/wohnobjekt/1-a-b"]
    assert [label(u) for u in examples[:3]] == ["willhaben-Inserat", "ImmobilienScout24-Inserat", "immowelt-Inserat"]
    assert label(examples[10]) == "Genossenschaft sofort-wohnen: gesiba mietobjekt in danzergasse 110 1220 wien", label(examples[10])
    assert label(examples[12]) == "Makler BRICHARD: wohnung in wien mieten", label(examples[12])
    assert label(examples[13]) == "GESIBA (ungefiltert)" and label(examples[14]) == "Makler Moritz (ungefiltert)"
    page = ('<a href="/objekt/17473213?from=list">a</a><a href=\'objekt?objektnummer=1&amp;x=2\'>b</a>'
            '<a href="https://www.moritz-immobilien.at/objekt/9">c</a>')
    assert page_links("https://www.moritz-immobilien.at/objektsuche", page) == [
        "https://www.moritz-immobilien.at/objekt/9", "https://www.moritz-immobilien.at/objekt/17473213"], page_links("https://www.moritz-immobilien.at/objektsuche", page)
    assert page_links("https://www.gesiba.at/immobilien/wohnungen/", page) == [
        "https://www.moritz-immobilien.at/objekt/9", "https://www.gesiba.at/immobilien/wohnungen/objekt?objektnummer=1"]
    with tempfile.TemporaryDirectory() as d:
        state = Path(d)
        pages = {PAGES[0]: '<a href="/immobilien/wohnungen/objekt?objektnummer=1">x</a>',
                 PAGES[1]: '<a href="/objekt/1">x</a>'}

        def get(url):
            if isinstance(pages[url], Exception):
                raise pages[url]
            return pages[url]
        assert check_pages(state, set(), False, get) == []  # first fetch: seen only, no mail
        assert (state / "seen.txt").read_text().split() == [
            "https://www.gesiba.at/immobilien/wohnungen/objekt?objektnummer=1", "https://www.moritz-immobilien.at/objekt/1"]
        assert check_pages(state, set(), False, get) == []  # within the hour
        os.utime(state / "pages-checked", (0, 0))
        pages[PAGES[0]] = OSError("weg")
        pages[PAGES[1]] += '<a href="/objekt/2">y</a>'
        seen = set((state / "seen.txt").read_text().split())
        assert check_pages(state, seen, False, get) == ["https://www.moritz-immobilien.at/objekt/2"]
        assert (state / "error-gesiba.at").read_text() == "Seite gesiba.at: weg"
    print("selftest ok")


if __name__ == "__main__":
    main(sys.argv[1:])
