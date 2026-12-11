"""Match the owner's YouTube Music likes against the beets library.

Writes <music>/_playlists/Likes.m3u (Navidrome auto-imports it) plus fehlt.tsv / fehlt.html with
legal shop search links for likes that are not in the library. No downloads of any kind.
Usage: musik_likes.py LIKES.tsv OUTDIR   |   musik_likes.py --selftest
"""
import difflib, html, os, re, subprocess, sys, unicodedata, urllib.parse
from pathlib import Path

SHOPS = [
    ("Bandcamp", "https://bandcamp.com/search?q="),
    ("Qobuz", "https://www.qobuz.com/at-de/search?q="),
    ("Beatport", "https://www.beatport.com/search?q="),
]


def fold(s):
    s = unicodedata.normalize("NFKD", s.lower().replace("đ", "dj").replace("ß", "ss"))
    return "".join(c for c in s if not unicodedata.combining(c))


def norm_title(s):
    s = fold(s)
    s = re.sub(r"[\(\[].*?[\)\]]", " ", s)  # (Remix), [Official Video], (feat. X)
    s = re.sub(r"\s(feat|ft|featuring)\.?\s.*", " ", s)
    return " ".join(re.sub(r"[^\w]+", " ", s).split())


def artists(s):
    s = re.sub(r"[\(\[].*?[\)\]]", " ", fold(s))
    parts = re.split(r"\s*(?:;|,|&|\+|\sx\s|\sand\s|\sfeat\.?\s|\sft\.?\s|\svs\.?\s)\s*", s)
    return {" ".join(re.sub(r"[^\w]+", " ", p).split()) for p in parts} - {""}


def keys(artist, title):
    """(artist set, title) variants; 'X - Y' titles carry the artist in the title."""
    out = [(artists(artist), norm_title(title))]
    if " - " in title:
        a, t = title.split(" - ", 1)
        out.append((artists(artist) | artists(a), norm_title(t)))
    return out


def similar(a, b):
    return a == b or difflib.SequenceMatcher(None, a, b).ratio() >= 0.9


def match(like, lib):
    """Best library path for one like, or None. lib: list of (artist set, title, path)."""
    for la, lt in keys(*like):
        if not lt:
            continue
        hits = [p for ba, bt, p in lib if similar(lt, bt) and any(similar(x, y) for x in la for y in ba)]
        if hits:
            return min(hits, key=lambda p: (len(p), p))  # beets dupes get ".1" suffixes: take the plain one
    return None


def library():
    out = subprocess.run(["musik-beet", "ls", "-f", "$artist\t$albumartist\t$title\t$path"],
                         check=True, capture_output=True, text=True).stdout
    lib = []
    for line in out.splitlines():
        f = line.split("\t")
        if len(f) == 4 and f[2]:
            for a, t in keys(f[0] + ";" + f[1], f[2]):
                lib.append((a, t, f[3]))
    return lib


def write_atomic(path, text):
    tmp = path.with_name(path.name + ".tmp")
    tmp.write_text(text)
    tmp.replace(path)


def main(likes_tsv, outdir):
    outdir = Path(outdir)
    outdir.mkdir(parents=True, exist_ok=True)
    rows = [l.split("\t") for l in Path(likes_tsv).read_text().splitlines()[1:]]
    songs = [(r[4], r[5]) for r in rows if len(r) >= 6 and r[2] == "Song"]
    lib = library()
    found, missing = [], []
    for artist, title in songs:
        p = match((artist, title), lib)
        (found if p else missing).append((artist, title, p))
    m3u = ["#EXTM3U", "#PLAYLIST:Likes"]
    for artist, title, p in found:
        m3u += ["#EXTINF:-1,%s - %s" % (artist, title), os.path.relpath(p, outdir)]
    write_atomic(outdir / "Likes.m3u", "\n".join(m3u) + "\n")
    write_atomic(outdir / "fehlt.tsv", "kuenstler\ttitel\n" + "".join("%s\t%s\n" % (a, t) for a, t, _ in missing))
    items = []
    for a, t, _ in missing:
        q = urllib.parse.quote_plus("%s %s" % (a.split(",")[0], norm_title(t) or t))
        links = " ".join('<a href="%s%s">%s</a>' % (u, q, n) for n, u in SHOPS)
        items.append("<li>%s – %s <span>%s</span></li>" % (html.escape(a), html.escape(t), links))
    write_atomic(outdir / "fehlt.html", """<!doctype html><meta charset="utf-8"><title>Likes, die fehlen</title>
<style>body{font:16px sans-serif;max-width:50em;margin:2em auto}li{margin:.3em 0}span a{margin-left:.6em}</style>
<h1>Likes, die noch fehlen (%d von %d)</h1><p>Zum Kaufen: Bandcamp, Qobuz, Beatport.</p><ul>
%s
</ul>
""" % (len(missing), len(songs), "\n".join(items)))
    print("likes %d, in library %d, missing %d" % (len(songs), len(found), len(missing)))


def selftest():
    lib = [(a, t, "/m/x/%d.flac" % i) for i, (ar, ti) in enumerate([
        ("Bonez MC", "Angeklagt"), ("Annix; Maksim", "Fever"), ("A.way", "Apashe - Witch (ft. Alina Pash)"),
        ("Đogani", "Nema više cile mile"), ("Other", "Fever")]) for a, t in keys(ar, ti)]
    assert match(("Bonez MC", "Angeklagt (Official Video)"), lib) == "/m/x/0.flac"
    assert match(("Maksim, Annix", "Fever (Remix)"), lib) == "/m/x/1.flac"
    assert match(("Apashe", "Witch feat. Alina Pash"), lib) == "/m/x/2.flac"
    assert match(("Dogani", "Nema vise cile mile"), lib) == "/m/x/3.flac"
    assert match(("Nobody", "Fever"), lib) is None
    assert match(("Bonez MC", "Ganz anders"), lib) is None
    print("selftest ok")


if __name__ == "__main__":
    selftest() if sys.argv[1:] == ["--selftest"] else main(*sys.argv[1:3])
