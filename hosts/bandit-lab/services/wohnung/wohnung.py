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
import html.parser
import imaplib
import json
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
MAX_PPM = 15  # Isa's rule: at most 15 € per m²; dearer listings are not mailed, only kept for the page
FIELDS = ("date", "url", "text", "price", "area", "rooms", "district", "img", "source", "mailed")
# Facts in a listing's mail text. Best-effort: no portal sample mails exist yet, the patterns are guessed.
N = r"(\d{1,3}(?:\.\d{3})+(?:,\d{1,2})?|\d+(?:,\d{1,2})?)"  # 1.234,50 or 680
PRICE = re.compile(rf"(?:€|EUR)\s*{N}|{N}(?:,-+)?\s*(?:€|EUR\b)", re.I)
AREA = re.compile(r"(\d+(?:[.,]\d{1,2})?)\s*(?:m²|m2|qm)(?!\w)", re.I)
ROOMS = re.compile(r"(\d(?:[.,]5)?)[\s-]*Zi(?:mmer|\.)", re.I)
DISTRICT = re.compile(r"(?<![\d.])(1(?:0[1-9]|1\d|2[0-3])0)(?![\d.,]|\s*(?:€|EUR|m²|m2|qm))")  # Vienna 1010..1230
SKIP_IMG = re.compile(r"pixel|spacer|logo|track|beacon|blank|1x1|icon", re.I)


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


def new_row(url, **kw):
    return {**dict.fromkeys(FIELDS), "url": url, **kw}


def num(s):
    return float(s.replace(".", "").replace(",", "."))  # 1.234,50 -> 1234.5


def facts(text):
    """price (€/month), area (m²), rooms, district from free text; unknown stays None."""
    t = " ".join(text.split())
    price = next((v for m in PRICE.finditer(t) if 100 <= (v := num(m[1] or m[2])) <= 10000), None)
    area = next((v for m in AREA.finditer(t) if 10 <= (v := float(m[1].replace(",", "."))) <= 500), None)
    rooms, district = ROOMS.search(t), DISTRICT.search(t)
    return {"price": price, "area": area, "rooms": float(rooms[1].replace(",", ".")) if rooms else None,
            "district": district[1] if district else None}


class Tree(html.parser.HTMLParser):
    """Element tree of a mail's HTML, tolerant of unclosed tags. Nodes: {tag, attrs, kids, up}."""
    VOID = {"area", "base", "br", "col", "hr", "img", "input", "link", "meta", "source", "wbr"}

    def __init__(self, markup):
        super().__init__()
        self.root = self.cur = {"tag": "", "attrs": {}, "kids": [], "up": None}
        self.feed(markup)
        self.close()

    def handle_starttag(self, tag, attrs):
        node = {"tag": tag, "attrs": dict(attrs), "kids": [], "up": self.cur}
        self.cur["kids"].append(node)
        if tag not in self.VOID:
            self.cur = node

    def handle_endtag(self, tag):
        n = self.cur
        while n["up"] and n["tag"] != tag:
            n = n["up"]
        if n["up"]:  # a stray end tag changes nothing
            self.cur = n["up"]

    def handle_data(self, data):
        self.cur["kids"].append(data)


def nodes(n):
    for k in n["kids"]:
        if isinstance(k, dict):
            yield k
            yield from nodes(k)


def node_text(n):
    return n if isinstance(n, str) else " ".join(node_text(k) for k in n["kids"] if isinstance(k, str) or k["tag"] not in ("style", "script"))


def first_img(block):
    for k in block:
        for d in (k, *nodes(k)) if isinstance(k, dict) else ():
            a, src = d["attrs"], d["attrs"].get("src") or ""
            if (d["tag"] == "img" and src.startswith("https://") and not SKIP_IMG.search(src)
                    and {a.get("width"), a.get("height")}.isdisjoint({"0", "1", "1px"})):  # tracking pixels
                return src
    return None


def html_listings(markup):
    """One row per listing link in an HTML mail, with facts from its block: the largest element around the
    link that holds no other listing, plus its following siblings up to the next listing (flat layouts)."""
    tree, anchors = Tree(markup), {}

    def mark(n):  # n["urls"]: listing URLs anywhere below n
        n["urls"] = set()
        for k in n["kids"]:
            if isinstance(k, dict):
                n["urls"] |= mark(k)
        if n["tag"] == "a":
            for u in listing_links(n["attrs"].get("href") or ""):
                anchors.setdefault(u, []).append(n)
                n["urls"].add(u)
        return n["urls"]
    mark(tree.root)
    rows = []
    for u, links in anchors.items():
        block = []
        for a in links:
            top = a
            while top["up"] and top["up"]["urls"] == {u}:
                top = top["up"]
            sibs = top["up"]["kids"] if top["up"] else [top]
            for k in sibs[next(i for i, k in enumerate(sibs) if k is top):]:
                if isinstance(k, dict) and k["urls"] - {u}:
                    break
                if not any(k is b for b in block):
                    block.append(k)
        title = max((" ".join(node_text(a).split()) for a in links), key=len)
        rows.append(new_row(u, text=title if len(title) >= 6 else None, img=first_img(block), source="mail",
                            **facts(" ".join(node_text(k) for k in block))))
    return rows


def merge(found, rows):
    """found: url -> row; a later row only fills fields that are still unknown."""
    for r in rows:
        old = found.setdefault(r["url"], r)
        for k, v in r.items():
            if old[k] is None:
                old[k] = v
    return found


def mail_listings(raw):
    msg = email.message_from_bytes(raw, policy=email.policy.default)
    found = {}
    for part in msg.walk():
        kind = part.get_content_type()
        if kind not in ("text/plain", "text/html"):
            continue
        try:
            content = part.get_content()
        except Exception:
            continue
        rows = []
        if kind == "text/html":
            try:
                rows = html_listings(content)
            except Exception as e:  # one odd mail must not block the others; its links still come below
                print(f"HTML nicht lesbar: {e}", file=sys.stderr)
        # links in plain text (and outside <a href>) come without facts; &amp; must not end up in a URL
        merge(found, rows + [new_row(u, source="mail") for u in listing_links(html.unescape(content))])
    return list(found.values())


def fetch_listings(user, password):
    t = time.gmtime(time.time() - DAYS * 86400)
    since = f"{t.tm_mday:02d}-{MONTHS[t.tm_mon - 1]}-{t.tm_year}"  # IMAP wants English months
    found = {}
    with imaplib.IMAP4_SSL(HOST, 993, timeout=60) as imap:
        imap.login(user, password)
        imap.select("INBOX", readonly=True)  # never changes the read state
        for sender in SENDERS:
            _, data = imap.search(None, "SINCE", since, "FROM", f'"{sender}"')
            for n in data[0].split():
                _, msg = imap.fetch(n, "(BODY.PEEK[])")
                merge(found, mail_listings(msg[0][1]))
    return list(found.values())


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


def de(x):
    return f"{x:,.2f}".rstrip("0").rstrip(".").translate(str.maketrans(",.", ".,"))  # 1234.5 -> 1.234,5


def ppm(r):
    return r["price"] / r["area"] if r.get("price") and r.get("area") else None


def too_dear(r):
    return (ppm(r) or 0) > MAX_PPM


def facts_line(r):
    """680 € · 48 m² · 14,2 €/m², with "€/m² unbekannt" when price or area is missing."""
    p = ppm(r)
    parts = [f"{de(r['price'])} €" if r.get("price") else "", f"{de(r['area'])} m²" if r.get("area") else "",
             f"{de(round(p, 1))} €/m²" if p else "€/m² unbekannt"]
    return " · ".join(x for x in parts if x)


def body(new, url=None):
    text = f"Hallo,\n\nneue Wohnungen (Wien, 2 Zimmer, bis 750 €, höchstens {MAX_PPM} € pro m²):\n\n"
    text += "\n\n".join(f"{i}) {r['text'] or label(r['url'])} – {facts_line(r)}\n   {r['url']}" for i, r in enumerate(new, 1))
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
       "h1{font-size:1.4em}.hint{background:#fff3cd;padding:.6em;border-radius:6px}[hidden]{display:none!important}"
       "form{display:grid;grid-template-columns:1fr 1fr;gap:.6em .8em;background:#fff;padding:.8em;border-radius:8px;box-shadow:0 1px 2px #0002}"
       "label{font-size:.9em;color:#444}input,select{display:block;box-sizing:border-box;width:100%;font:inherit;padding:.35em;margin-top:.2em}"
       ".check{grid-column:1/-1}.check input{display:inline;width:auto;margin:0 .5em 0 0}"
       "ul{list-style:none;padding:0}.card{background:#fff;margin:.9em 0;border-radius:8px;box-shadow:0 1px 3px #0003;overflow:hidden}"
       ".card img{display:block;width:100%;aspect-ratio:4/3;object-fit:cover;background:#ddd}.in{padding:.8em}"
       "h2{font-size:1.05em;margin:0 0 .4em;word-break:break-word}.facts{font-weight:600;margin:.2em 0}.warn{color:#a33;margin:.2em 0}"
       "small{color:#666;display:block}.btn{display:inline-block;margin-top:.6em;padding:.55em 1.1em;border-radius:6px;"
       "background:#0b57d0;color:#fff;text-decoration:none;border:0;font:inherit;cursor:pointer}"
       ".sec{font-size:1.2em;margin-top:1.5em}details{background:#fff;margin:.5em 0;padding:.6em .8em;border-radius:8px;"
       "box-shadow:0 1px 2px #0002}summary{font-weight:600;cursor:pointer}.dots{list-style:disc;padding-left:1.2em}"
       "textarea{width:100%;box-sizing:border-box;font:inherit;margin-top:.5em}"
       ".b2{font:inherit;padding:.45em .8em;margin:.5em .5em 0 0;border:1px solid #bbb;border-radius:6px;background:#fff;cursor:pointer}"
       ".card.fav{outline:3px solid #f2b705}.card.done{opacity:.55}"
       ".neu{background:#d33;color:#fff;font-size:.75em;padding:.1em .45em;border-radius:4px;margin-right:.4em;vertical-align:middle}")
# Only hides and reorders the server-rendered cards (no innerHTML), so the page also works without JS.
JS = ("(()=>{const $=i=>document.getElementById(i),rows=JSON.parse($('data').textContent),list=$('list'),"
      "cards=[...list.children],f=$('f'),v=i=>$(i).value===''?null:Number($(i).value),K='wohnung-v1',"
      "st=JSON.parse(localStorage.getItem(K)||'{}');st.fav=st.fav||{};st.done=st.done||{};st.f=st.f||{};"
      "const ids=['max','ppm','min','rooms','d','s','unk','onlyfav','hidedone'],"
      "save=()=>{ids.forEach(i=>st.f[i]=$(i).type==='checkbox'?$(i).checked:$(i).value);"
      "try{localStorage.setItem(K,JSON.stringify(st))}catch(e){}},"
      "sorts={neu:(a,b)=>(b.date||'').localeCompare(a.date||''),preis:(a,b)=>(a.price??1e9)-(b.price??1e9),"
      "qm:(a,b)=>(a.ppm??1e9)-(b.ppm??1e9)};"
      "ids.forEach(i=>{if(i in st.f){$(i).type==='checkbox'?$(i).checked=st.f[i]:$(i).value=st.f[i]}});"
      "f.hidden=false;const last=st.last||'';st.last=new Date().toISOString().slice(0,16).replace('T',' ');"
      "try{localStorage.setItem(K,JSON.stringify(st))}catch(e){}"
      "rows.forEach((r,i)=>{if(last&&(r.date||'')>last){const b=document.createElement('span');b.className='neu';"
      "b.textContent='NEU';cards[i].querySelector('h2').prepend(b)}});"
      "function mark(c,u){c.classList.toggle('fav',!!st.fav[u]);c.classList.toggle('done',!!st.done[u]);"
      "c.querySelector('.bf').textContent=st.fav[u]?'★ Gemerkt':'☆ Merken';"
      "c.querySelector('.bd').textContent=st.done[u]?'↺ Wieder offen':'✓ Erledigt'}"
      "rows.forEach((r,i)=>{const c=cards[i],u=r.url;c.querySelector('.acts').hidden=false;mark(c,u);"
      "c.querySelector('.bf').onclick=()=>{st.fav[u]?delete st.fav[u]:st.fav[u]=1;mark(c,u);save();show()};"
      "c.querySelector('.bd').onclick=()=>{st.done[u]?delete st.done[u]:st.done[u]=1;mark(c,u);save();show()}});"
      "function show(){const mx=v('max'),pm=v('ppm'),mn=v('min'),rm=v('rooms'),d=$('d').value,unk=$('unk').checked,"
      "of=$('onlyfav').checked,hd=$('hidedone').checked;let n=0;"
      "rows.map((r,i)=>[r,cards[i]]).sort((a,b)=>sorts[$('s').value](a[0],b[0])).forEach(([r,c])=>{"
      "const ok=(r.price==null?unk:mx==null||r.price<=mx)&&(r.ppm==null||pm==null||r.ppm<=pm)"
      "&&(r.area==null||mn==null||r.area>=mn)&&(r.rooms==null||rm==null||r.rooms>=rm)&&(!d||r.district===d)"
      "&&(!of||st.fav[r.url])&&(!hd||!st.done[r.url]);c.hidden=!ok;n+=ok;list.append(c)});"
      "$('count').textContent=n+' von '+rows.length+' Wohnungen';$('alldone').hidden=n>0}"
      "$('reset').onclick=()=>{st.f={};localStorage.setItem(K,JSON.stringify(st));location.reload()};"
      "f.addEventListener('input',()=>{save();show()});f.addEventListener('change',()=>{save();show()});show()})()")


# Static help for Isa below the list: calling, papers, Wohn-Ticket, scams, and a message to copy.
TEMPLATE = ("Guten Tag,\n\nich interessiere mich sehr für Ihre Wohnung und würde sie gerne so bald wie möglich "
            "besichtigen. Ich kann kurzfristig einziehen und bringe alle Unterlagen zur Besichtigung mit "
            "(Ausweis, Meldezettel, letzte 3 Lohnzettel). Wenn die Wohnung passt, sage ich beim Termin sofort zu.\n\n"
            "Wann passt Ihnen ein Termin?\n\nMit freundlichen Grüßen\n[Name]\n[Telefonnummer]")
INFO = ('<h2 class="sec">Hilfe</h2>'
        '<details><summary>Fragen am Telefon</summary><ol><li>Ist die Wohnung noch frei?</li>'
        '<li>Was ist in der Miete drin (Betriebskosten, Heizung, Strom)?</li><li>Wie hoch sind Kaution, Ablöse, Anteil?</li>'
        '<li>Ab wann kann man einziehen? Befristet?</li><li>Vergeben Sie nach Reihenfolge? Kann ich heute oder morgen '
        'besichtigen und gleich zusagen?</li></ol></details>'
        '<details><summary>Mitnehmen zur Besichtigung</summary><ul class="dots"><li>Ausweis und Meldezettel</li>'
        '<li>Letzte 3 Lohnzettel oder Kontoauszüge</li><li>Nachweis über das Geld für Kaution oder Anteil</li>'
        '<li>Kugelschreiber: wenn es passt, gleich unterschreiben</li></ul></details>'
        '<details><summary>Nachricht an Vermieter (zum Kopieren)</summary>'
        f'<textarea id="tpl" rows="11" readonly>{html.escape(TEMPLATE)}</textarea>'
        '<button type="button" class="btn" id="copy" hidden>Kopieren</button>'
        '<p><small>[Name] und [Telefonnummer] selbst ausfüllen.</small></p></details>'
        '<details><summary>Wiener Wohn-Ticket (Gemeinde- und geförderte Wohnungen)</summary><ul class="dots">'
        '<li>Ab 18, seit mindestens 2 Jahren Hauptwohnsitz in Wien, AT/EU/EWR/CH oder gleichgestellt</li>'
        '<li>Einkommensgrenze; Miete höchstens die Hälfte vom Einkommen</li>'
        '<li>Angebote nur eingeloggt auf <a href="https://www.meinwohnticket.wien/" target="_blank" rel="noopener">'
        'meinwohnticket.wien</a>, jeweils 48 Stunden online</li><li>Ohne Ticket: direkt bei Genossenschaften fragen</li>'
        '</ul></details>'
        '<details><summary>Vorsicht, Betrug</summary><ul class="dots"><li>Nie Geld vor der Besichtigung zahlen</li>'
        '<li>Kein Schlüssel per Post, kein Vermieter „im Ausland“</li>'
        '<li>Ablöse für eine Gemeindewohnung oder „Direktvergabe“ gegen Geld ist verboten</li>'
        '<li>Miete ohne Betriebskosten kann mit Betriebskosten über 750 € kommen</li></ul></details>'
        "<script>(()=>{const b=document.getElementById('copy'),t=document.getElementById('tpl');"
        "if(!navigator.clipboard)return;b.hidden=false;b.onclick=()=>navigator.clipboard.writeText(t.value)"
        ".then(()=>{b.textContent='Kopiert ✓';setTimeout(()=>b.textContent='Kopieren',2000)})})()</script>")


def card(r):
    e = html.escape
    img = (f'<img src="{e(r["img"])}" alt="" loading="lazy" referrerpolicy="no-referrer" onerror="this.remove()">'
           if r.get("img") else "")
    meta = " · ".join(x for x in (f"{de(r['rooms'])} Zimmer" if r.get("rooms") else "",
                                  f"{r['district']} Wien" if r.get("district") else "", f"gefunden {r.get('date') or '?'}") if x)
    warn = f'<p class="warn">Über {MAX_PPM} € pro m²</p>' if too_dear(r) else ""
    return (f'<li class="card">{img}<div class="in"><h2>{e(r.get("text") or label(r["url"]))}</h2>'
            f'<p class="facts">{e(facts_line(r))}</p>{warn}<small>{e(meta)}</small>'
            f'<a class="btn" href="{e(r["url"])}" target="_blank" rel="noopener">Inserat öffnen</a>'
            '<p class="acts" hidden><button type="button" class="b2 bf">☆ Merken</button>'
            '<button type="button" class="b2 bd">✓ Erledigt</button></p></div></li>')


def render_page(rows, checked):
    """rows: dicts oldest first, as in found.jsonl. The server renders every row in the default sort (newest first,
    equal dates: later row first), so the page works without JS; the script only filters and sorts."""
    e = html.escape
    rows = sorted(reversed(rows), key=lambda r: r.get("date") or "", reverse=True)
    # escaped for a <script> element: "</script>" in a listing text cannot end it
    data = json.dumps([{**r, "ppm": ppm(r)} for r in rows], ensure_ascii=False)
    data = data.replace("&", "\\u0026").replace("<", "\\u003c").replace(">", "\\u003e")
    districts = "".join(f"<option>{e(d)}</option>" for d in sorted({r["district"] for r in rows if r.get("district")}))
    form = ('<form id="f" hidden onsubmit="return false">'
            '<label>Höchstpreis (€)<input id="max" type="number" inputmode="numeric" value="750"></label>'
            f'<label>Max. € pro m²<input id="ppm" type="number" inputmode="decimal" step="0.5" value="{MAX_PPM}"></label>'
            '<label>Mindestens m²<input id="min" type="number" inputmode="numeric"></label>'
            f'<label>Bezirk<select id="d"><option value="">alle</option>{districts}</select></label>'
            '<label>Mindestens Zimmer<input id="rooms" type="number" inputmode="numeric" min="1" step="1"></label>'
            '<label>Sortieren<select id="s"><option value="neu">neueste</option><option value="preis">günstigste</option>'
            '<option value="qm">€ pro m²</option></select></label>'
            '<label class="check"><input id="unk" type="checkbox" checked>auch ohne Preisangabe zeigen</label>'
            '<label class="check"><input id="onlyfav" type="checkbox">nur gemerkte zeigen</label>'
            '<label class="check"><input id="hidedone" type="checkbox" checked>erledigte ausblenden</label>'
            '<p class="check"><small>Deine Einstellungen, Merken und Erledigt bleiben auf diesem Handy gespeichert.</small>'
            '<button type="button" class="b2" id="reset">Filter zurücksetzen</button></p>'
            '</form>')
    listing = (f'{form}<p id="count">{len(rows)} von {len(rows)} Wohnungen</p>'
               '<p class="hint" id="alldone" hidden><strong>Keine passt mehr?</strong> Kein Problem: neue Wohnungen kommen '
               'automatisch dazu (alle 15 Minuten), du bekommst dann eine Mail. Mehr Auswahl: Filter lockern '
               '(z. B. Höchstpreis oder € pro m²) oder unten „Filter zurücksetzen“. Erledigte siehst du wieder, '
               'wenn du „erledigte ausblenden“ abhakst.</p>'
               f'<ul id="list">{"".join(map(card, rows))}</ul>'
               f'<script type="application/json" id="data">{data}</script><script>{JS}</script>')
    return ('<!doctype html><html lang="de"><head><meta charset="utf-8">'
            '<meta name="viewport" content="width=device-width,initial-scale=1"><meta name="robots" content="noindex">'
            '<meta name="referrer" content="no-referrer">'
            f'<title>Wohnungen</title><style>{CSS}</style></head><body>'
            f'<h1>Wohnungen (Wien, 2 Zimmer, bis 750 €, höchstens {MAX_PPM} € pro m²)</h1>'
            '<p class="hint">Schnell anrufen, nie vor der Besichtigung zahlen.</p>'
            f'<p>Zuletzt geprüft: {e(checked)}</p>'
            + (listing if rows else "<p>Noch keine Wohnungen gefunden.</p>")
            + INFO + "</body></html>\n")


def save_found(state, rows):
    tmp = state / "found.jsonl.tmp"
    tmp.write_text("".join(json.dumps(r, ensure_ascii=False) + "\n" for r in rows))
    tmp.replace(state / "found.jsonl")


def load_found(state):
    """found.jsonl rows, oldest first. The first call moves the old found.tsv (date, url[, text]) over; the tsv stays."""
    path, old = state / "found.jsonl", state / "found.tsv"
    if path.exists():
        return [json.loads(line) for line in path.read_text().splitlines() if line.strip()]
    if not old.exists():
        return []
    rows = []
    for line in old.read_text().splitlines():
        c = line.split("\t", 2)
        if len(c) > 1:
            t = c[2] if len(c) > 2 else None  # only hand-added seed rows had a text; mailed ones had none
            rows.append(new_row(c[1], date=c[0], text=t, source="alt", mailed=t is None, **(facts(t) if t else {})))
    save_found(state, rows)
    return rows


def write_page(state, token, checked):
    web = state / "web"
    (web / token).mkdir(parents=True, exist_ok=True)
    (web / "index.html").write_text("")  # the server would list the token dir otherwise
    (web / token / "index.html").write_text(render_page(load_found(state), checked))


def write_status(now, sent, count):
    old = STATUS.read_text() if STATUS.exists() else ""
    last = sent or (re.search(r"sent=(\S+)", old) or [None, "-"])[1]
    STATUS.write_text(f"run={now} sent={last} count={count}\n")


def read_seed(seed):
    """seed.tsv rows: date url text price area district img (img may be empty); # lines are comments."""
    rows = []
    for line in seed.read_text().splitlines():
        c = line.split("\t")
        if len(c) >= 6 and c[1].startswith("https://"):
            rows.append((c + [""])[:7])
    return rows


def seed_num(v):
    """Hand-typed seed number: 750, 750,-, 560 €, 49,5, 1.050; empty is None."""
    v = v.replace("€", "").strip().removesuffix(",-")
    if re.fullmatch(r"\d{1,3}(\.\d{3})+", v):  # German thousands dot: 1.050 is 1050, not 1.05
        v = v.replace(".", "")
    return float(v.replace(",", ".")) if v else None


def apply_seed(state, seen, seed):
    """Hand-checked listings (SEED_FILE) go on the page without a mail. The seed is authoritative for its URLs:
    every run copies its fields over (so corrections reach the page); text WEG takes the row off the page."""
    seeded = {c[1]: c for c in read_seed(seed)}
    rows = [r for r in load_found(state) if seeded.get(r["url"], ("", "", ""))[2] != "WEG"]
    have = {r["url"]: r for r in rows}
    bad = []
    for date, url, t, price, area, district, img in seeded.values():
        if t == "WEG":
            continue
        try:
            price, area = seed_num(price), seed_num(area)
        except ValueError:  # one hand-typed row must not stop the mails
            bad.append(url)
            continue
        row = new_row(url, date=date, text=t, price=price, area=area, district=district or None,
                      img=img if img.startswith("https://") else None, source="seed", mailed=False)
        if url in have:
            have[url].update(row)
        else:
            rows.append(row)
    save_found(state, rows)
    if bad:
        print(f"seed.tsv: Zahl nicht lesbar, Zeile übersprungen: {' '.join(bad)}", file=sys.stderr)
        ntfy_once(state / "seed-error", f"seed.tsv: Preis/Fläche nicht lesbar: {' '.join(bad)}")
    else:
        (state / "seed-error").unlink(missing_ok=True)
    fresh = [u for u in seeded if u not in seen and u not in bad]  # a broken row must not hide a later mail
    if fresh:
        with (state / "seen.txt").open("a") as f:
            f.write("".join(u + "\n" for u in fresh))
        seen.update(fresh)


def process(state, new, mail):
    """Mail the new listings within MAX_PPM (unknown €/m² counts as within); mark all of them seen and store
    all of them, so the dear ones still show on the page when Isa loosens the filter. Returns the mailed ones."""
    ok = [r for r in new if not too_dear(r)]
    if ok:
        mail(ok)
    if new:
        with (state / "seen.txt").open("a") as f:  # only after the mail went out, so nothing is lost
            f.write("".join(r["url"] + "\n" for r in new))
        stamp = time.strftime("%Y-%m-%d %H:%M")
        save_found(state, load_found(state) + [{**r, "date": stamp, "mailed": not too_dear(r)} for r in new])
    return ok


def run(dry):
    user, password = os.environ.get("MAIL_USER"), os.environ.get("MAIL_PASS")
    to = [a.strip() for a in os.environ.get("MAIL_TO", "").split(",") if a.strip()]
    if not (user and password and to):
        raise SystemExit("Secret wohnung-env fehlt oder ist unvollständig (MAIL_USER, MAIL_PASS, MAIL_TO)")
    state, seen = STATE.parent, set(STATE.read_text().split()) if STATE.exists() else set()
    if not dry and os.environ.get("SEED_FILE"):  # first, so a seed URL in a mail is not mailed again
        apply_seed(state, seen, Path(os.environ["SEED_FILE"]))
    new = [r for r in fetch_listings(user, password) if r["url"] not in seen]
    urls = {r["url"] for r in new}
    new += [new_row(u, source="seite") for u in check_pages(state, seen, dry) if u not in urls]
    now = time.strftime("%Y-%m-%dT%H:%M")
    if dry:
        ok = [r for r in new if not too_dear(r)]
        print(f"An: {', '.join(to)}\nBetreff: {len(ok)} neue Wohnungen für dich\n\n{body(ok)}" if ok else "Nichts Neues.")
        print(f"Über {MAX_PPM} €/m², nur auf die Seite: {len(new) - len(ok)}")
        return
    token = page_token()
    ok = process(state, new, lambda rows: send(user, password, to, rows, page_url(token)))
    if new:
        ntfy(f"{len(ok)} neue Wohnungen an Isa geschickt" + (f", {len(new) - len(ok)} über {MAX_PPM} €/m² nur auf der Seite" if len(new) > len(ok) else ""))
    write_status(now, now if ok else None, len(ok))
    write_page(state, token, time.strftime("%Y-%m-%d %H:%M"))
    print(f"{len(ok)} neue Wohnungen")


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
    assert [r["url"] for r in mail_listings(raw)] == ["https://www.immobilienscout24.at/expose/abc123"], mail_listings(raw)
    # HTML mail with two listings in table rows, a tracking pixel inside one block and one outside
    raw = ("From: agent@willhaben.at\nContent-Type: text/html; charset=utf-8\n\n<html><head><style>p{x:1}</style></head><table>"
           '<tr><td><a href="https://www.willhaben.at/iad/object?adId=111&amp;utm=x"><img src="https://cache.wh.at/a.jpg" width="200"></a></td>'
           '<td><a href="https://www.willhaben.at/iad/object?adId=111">Helle 2-Zimmer-Wohnung</a><br>1120 Wien, 48,5&nbsp;m², 2 Zimmer<br>'
           "Miete &euro; 680,50</td></tr><tr><td>"
           '<img src="https://ad.example/p.gif" width="1" height="1"><img src="https://x.at/logo.png">'
           '<a href="https://www.immobilienscout24.at/expose/abc"><img src="https://pics.is24.at/b.jpg"></a>'
           " Ruhige Wohnung 1.234 € Kaution 3.000 €, 60 m2</td></tr></table>"
           '<img src="https://track.example/open.gif" width="1" height="1"></html>').encode()
    one, two = mail_listings(raw)
    assert (one["url"], one["text"], one["img"], one["price"], one["area"], one["rooms"], one["district"]) == (
        "https://www.willhaben.at/iad/object?adId=111", "Helle 2-Zimmer-Wohnung", "https://cache.wh.at/a.jpg", 680.5, 48.5, 2.0, "1120"), one
    assert (two["img"], two["price"], two["area"], two["district"], two["text"]) == ("https://pics.is24.at/b.jpg", 1234.0, 60.0, None, None), two
    assert facts("EUR 680 · 48 qm") == {"price": 680.0, "area": 48.0, "rooms": None, "district": None}
    assert facts("1100 Wien, 1.100 € 43m2")["district"] == "1100" and facts("Miete 1100 €")["district"] is None
    rows = [new_row(links[0]), new_row(links[1], text="Teuer", price=708.0, area=32.0),
            new_row("https://www.willhaben.at/iad/object?adId=7", text="Gut", price=680.0, area=48.0)]
    assert [too_dear(r) for r in rows] == [False, True, False]
    b = body([rows[0], rows[2]])
    assert b.count("\n1) 1170 Hernals: helle wohnung – €/m² unbekannt\n") == 1 and "Nie vor der Besichtigung zahlen." in b, b
    assert "\n2) Gut – 680 € · 48 m² · 14,2 €/m²\n   https://www.willhaben.at/iad/object?adId=7" in b, b
    assert "Alle Wohnungen auf einer Seite: https://x/t/" in body(rows, "https://x/t/") and "Seite" not in b
    with tempfile.TemporaryDirectory() as d:
        state = Path(d)
        mailed = []
        assert process(state, rows, mailed.extend) == [rows[0], rows[2]] and mailed == [rows[0], rows[2]]
        assert (state / "seen.txt").read_text().split() == [r["url"] for r in rows]  # the dear one is seen too
        stored = load_found(state)
        assert [r["mailed"] for r in stored] == [True, False, True] and stored[1]["price"] == 708.0
        page = render_page(stored, "x")
        assert page.count('class="card"') == 3 and "3 von 3 Wohnungen" in page and "Über 15 € pro m²" in page
        assert process(state, [], mailed.append) == [] and len(mailed) == 2  # nothing new: no mail
    with tempfile.TemporaryDirectory() as d:
        state = Path(d)
        write_page(state, "tok", "2026-12-05 10:00")
        page = (state / "web/tok/index.html").read_text()
        assert "Noch keine Wohnungen" in page and '<li class="card"' not in page and 'content="noindex"' in page
        assert (state / "web/index.html").read_text() == "" and not (state / "found.jsonl").exists()
        # migration: the old found.tsv is read once into found.jsonl and kept
        (state / "found.tsv").write_text(f"2026-12-01 09:00\t{links[0]}\n2026-12-02 09:00\thttps://x/<b>\"&\n"
                                         "2026-12-03 09:00\thttps://www.willhaben.at/iad/object?adId=9\t1120 Meidling, 49 m², 589 € gesamt\n")
        write_page(state, "tok", "2026-12-05 10:15")
        page = (state / "web/tok/index.html").read_text()
        assert "<b>" not in page and 'href="https://x/&lt;b&gt;&quot;&amp;"' in page, page
        assert page.index("2026-12-02") < page.index("2026-12-01") and "Zuletzt geprüft: 2026-12-05 10:15" in page
        assert "Noch keine" not in page and 'rel="noopener"' in page and "Schnell anrufen, nie vor der Besichtigung zahlen." in page
        assert page.count("<details>") == 5 and "Fragen am Telefon" in page and "[Telefonnummer]" in page
        assert page.count("b2 bf") == page.count("<li class=\"card\"") > 0 and "nur gemerkte zeigen" in page
        assert (state / "found.tsv").exists() and [r["url"] for r in load_found(state)][:1] == [links[0]]
        m = load_found(state)[2]
        assert (m["price"], m["area"], m["district"], m["mailed"], m["source"]) == (589.0, 49.0, "1120", False, "alt"), m
        (state / "found.tsv").write_text("")  # found.jsonl is the truth now
        assert len(load_found(state)) == 3
        # seed: authoritative for its URLs, refreshed every run; WEG takes a row off the page
        seed = state / "seed.tsv"
        seed.write_text(f"# date\turl\ttext\tprice\tarea\tdistrict\timg\n2026-12-05 05:10\t{links[1]}\t1120 Meidling <49 m²>\t589\t49\t1120\t\nkaputt\n")
        seen = {links[0]}
        apply_seed(state, seen, seed)
        apply_seed(state, seen, seed)  # second run adds nothing
        assert [r["url"] for r in load_found(state)].count(links[1]) == 1 and (state / "seen.txt").read_text().split() == [links[1]]
        seed.write_text(f"2026-12-05 05:10\t{links[1]}\t1120 Meidling <49 m²> neu\t589\t49\t1120\thttps://img.at/m.jpg\n"
                        f"2026-12-05 05:10\t{links[0]}\tWEG\t708\t32\t1110\t\n")
        apply_seed(state, seen, seed)
        stored = load_found(state)
        assert links[0] not in [r["url"] for r in stored] and links[0] in seen, stored
        r = [r for r in stored if r["url"] == links[1]][0]
        assert (r["text"], r["img"], r["price"], r["source"]) == ("1120 Meidling <49 m²> neu", "https://img.at/m.jpg", 589.0, "seed"), r
        write_page(state, "tok", "2026-12-05 10:30")
        page = (state / "web/tok/index.html").read_text()
        assert "1120 Meidling &lt;49 m²&gt; neu" in page and page.index("Meidling") < page.index("2026-12-02"), page
        assert 'src="https://img.at/m.jpg" alt="" loading="lazy" referrerpolicy="no-referrer"' in page
        assert page.count('class="card"') == len(stored) == 3 and "3 von 3 Wohnungen" in page
    # JSON in <script>: a text cannot end the element, and the data still reads back
    page = render_page([new_row("https://www.willhaben.at/iad/object?adId=5", date="d", text="</script><b>x&y")], "x")
    assert page.count("</script>") == 3  # data, filter, copy button
    data = page.split('id="data">', 1)[1].split("</script>", 1)[0]
    assert json.loads(data)[0]["text"] == "</script><b>x&y" and "<" not in data and "&" not in data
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
    # seed: hand-typed "750,-" parses, a row with a broken number is skipped alone (with a warning)
    with tempfile.TemporaryDirectory() as d:
        state, seed = Path(d), Path(d) / "seed.tsv"
        seed.write_text("2026-12-05 05:10\thttps://www.willhaben.at/iad/object?adId=5\tx\t750,-\t49,5\t1120\t\n"
                        "2026-12-05 05:10\thttps://www.willhaben.at/iad/object?adId=6\ty\tab 700\t40\t1100\t\n")
        apply_seed(state, set(), seed)
        assert [(r["url"][-1], r["price"], r["area"]) for r in load_found(state)] == [("5", 750.0, 49.5)], load_found(state)
        assert "adId=6" in (state / "seed-error").read_text()
        assert "https://www.willhaben.at/iad/object?adId=6" not in (state / "seen.txt").read_text()
    assert seed_num("1.050") == 1050.0 and seed_num("49,5") == 49.5 and seed_num("750,-") == 750.0
    print("selftest ok")


if __name__ == "__main__":
    main(sys.argv[1:])
