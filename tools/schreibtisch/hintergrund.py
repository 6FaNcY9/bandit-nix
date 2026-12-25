"""Wallpapers in the colours of the active palette: drawn patterns, or the owner's pictures, dithered to the 16 colours.

Every picture is kept by what it was made from (pattern, palette, size, dice), so going back to a palette is instant.
"""
import hashlib
import json
import math
import random
import re
import sys
from pathlib import Path

import basis

HILFE = """
hintergrund – wechselt das Hintergrundbild, in deinen Farben.

  hintergrund               zeigt alle Bilder
  hintergrund labyrinth     nimmt dieses Bild
  hintergrund BILD.jpg      nimmt dein eigenes Bild
  hintergrund weiter        nimmt das nächste
  hintergrund wuerfeln      zeichnet das Muster neu

Eigene Bilder liegen in ~/Pictures/Hintergrund.
Beispiel: hintergrund regel110
"""

MUSTER = {
    "netz": "Netz", "hoehen": "Höhenlinien", "platine": "Platine", "regel110": "Regel 110", "labyrinth": "Labyrinth", "glatt": "Einfarbig",
}
BUNT = ("base0D", "base0C", "base0B", "base0E", "base09")  # never red or yellow: those mean error and attention
ORDNER = basis.STAND / "hintergrund"
EIGENE_BILDER = basis.HEIM / "Pictures/Hintergrund"
NETZ_SVG = next(p for p in (Path(__file__).with_name("free-net.svg"), Path(__file__).parents[2] / "themes/free-net.svg") if p.exists())


def auswahl():
    try:
        eigene = sorted(p for p in EIGENE_BILDER.iterdir() if p.suffix.lower() in (".png", ".jpg", ".jpeg", ".webp"))
    except OSError:
        eigene = []
    return {**MUSTER, **{str(p): p.name for p in eigene}}


def misch(a, b, anteil):
    """b over a, 0 to 1."""
    x, y = ([int(c.lstrip("#")[i:i + 2], 16) for i in (0, 2, 4)] for c in (a, b))
    return "#" + "".join(f"{round(p + (q - p) * anteil):02x}" for p, q in zip(x, y))


def ton(f, slot, kraft):
    return misch(f["base00"], f[slot], kraft)


# ── the patterns: (palette, width, height, dice) -> SVG without its frame ──
def m_glatt(_f, _b, _h, _w):
    return ""


def m_netz(f, b, h, _w):
    svg = NETZ_SVG.read_text()
    innen = svg[svg.index("</defs>") + 7:svg.rindex("</svg>")]
    innen = re.sub(r'<rect width="2256" height="1504" fill="url\(#(bg|glow)\)"/>\n?', "", innen)
    for alt, neu in {"#23262d": f["base02"], "#383c45": ton(f, "base04", 0.45), "#525762": ton(f, "base04", 0.7), "#14161b": f["base00"],
                     "#009ddc": f["base0D"], "#61bb46": f["base0B"], "#bc61bc": f["base0E"], "#ed4749": f["base09"], "#f5821f": f["base09"],
                     "#fdb827": f["base0C"], "url(#route)": f["akzent"]}.items():
        innen = innen.replace(alt, neu)
    mass = max(b / 2256, h / 1504)
    return f'<g transform="translate({(b - 2256 * mass) / 2:.1f} {(h - 1504 * mass) / 2:.1f}) scale({mass:.4f})">{innen}</g>'


def m_hoehen(f, b, h, w):
    """Contour lines of a few hills (marching squares); every fifth one is thicker, as on a hiking map."""
    huegel = [(w.uniform(-0.1, 1.1) * b, w.uniform(-0.1, 1.1) * h, w.uniform(0.12, 0.34) * b, w.uniform(0.4, 1.0) * w.choice((1, 1, -0.7)))
              for _ in range(11)]
    p = 24
    nx, ny = b // p + 2, h // p + 2
    feld = [[sum(k * math.exp(-((x * p - hx) ** 2 + (y * p - hy) ** 2) / (2 * r * r)) for hx, hy, r, k in huegel) for x in range(nx)] for y in range(ny)]
    unten, oben = min(map(min, feld)), max(map(max, feld))
    stufen, aus = 26, []
    for s in range(1, stufen):
        wert, teile = unten + (oben - unten) * s / stufen, []
        for y in range(ny - 1):
            for x in range(nx - 1):
                a, c, d, e = feld[y][x], feld[y][x + 1], feld[y + 1][x + 1], feld[y + 1][x]
                if (a > wert) == (c > wert) == (d > wert) == (e > wert):
                    continue
                schnitt = []
                for u, v, (x1, y1), (x2, y2) in ((a, c, (0, 0), (1, 0)), (c, d, (1, 0), (1, 1)), (d, e, (1, 1), (0, 1)), (e, a, (0, 1), (0, 0))):
                    if (u > wert) != (v > wert):
                        t = (wert - u) / (v - u)
                        schnitt.append(((x + x1 + (x2 - x1) * t) * p, (y + y1 + (y2 - y1) * t) * p))
                for (x1, y1), (x2, y2) in zip(schnitt[::2], schnitt[1::2]):
                    teile.append(f"M{x1:.0f} {y1:.0f}L{x2:.0f} {y2:.0f}")
        dick = s % 5 == 0
        farbe = ton(f, BUNT[s * len(BUNT) // stufen], 0.75 if dick else 0.38)
        aus.append(f'<path d="{"".join(teile)}" stroke="{farbe}" stroke-width="{3 if dick else 1.5}" stroke-linecap="round" fill="none"/>')
    return "".join(aus)


def m_platine(f, b, h, w):
    """Tracks on a grid that turn by 45 degrees, never cross, and end in a pad."""
    p = 32
    nx, ny = b // p + 1, h // p + 1
    belegt, aus = set(), []
    richtungen = [(1, 0), (1, 1), (0, 1), (-1, 1), (-1, 0), (-1, -1), (0, -1), (1, -1)]
    for _ in range(nx * ny // 4):
        x, y = w.randrange(nx), w.randrange(ny)
        if (x, y) in belegt:
            continue
        weg, r = [(x, y)], w.randrange(0, 8, 2)
        for _ in range(w.randint(4, 26)):
            for d in w.choice(((0, 1, -1), (0, 0, -1, 1))):
                dx, dy = richtungen[(r + d) % 8]
                n = (x + dx, y + dy)
                # a diagonal must not cut through another one
                quer = dx and dy and (x + dx, y) in belegt and (x, y + dy) in belegt
                if n not in belegt and n not in weg and not quer and -1 <= n[0] <= nx and -1 <= n[1] <= ny:
                    r, (x, y) = (r + d) % 8, n
                    weg.append(n)
                    break
            else:
                break
        if len(weg) < 4:
            continue
        belegt.update(weg)
        farbe = ton(f, w.choice(BUNT), w.choice((0.3, 0.3, 0.45, 0.8)))
        punkte = " ".join(f"{i * p},{j * p}" for i, j in weg)
        aus.append(f'<polyline points="{punkte}" stroke="{farbe}" stroke-width="5" stroke-linejoin="round" fill="none"/>')
        for i, j in (weg[0], weg[-1]):
            aus.append(f'<circle cx="{i * p}" cy="{j * p}" r="9" fill="{f["base00"]}" stroke="{farbe}" stroke-width="5"/>')
    return "".join(aus)


def m_regel110(f, b, h, w):
    """Wolfram's rule 110. Its calm ground repeats every 14 cells and stays quiet; what wanders through it is coloured."""
    p = 16
    nx, ny = b // p + 1, h // p + 1
    n = nx + 200  # a ring, wider than the screen
    reihe, pfade = [w.random() < 0.5 for _ in range(n)], {}
    for y in range(-900, ny):  # let it settle first
        reihe = [bool(110 >> (reihe[i - 1] * 4 + reihe[i] * 2 + reihe[(i + 1) % n]) & 1) for i in range(n)]
        if y < 0:
            continue
        fremd = [reihe[i] != reihe[(i + 14) % n] for i in range(n)]
        for x in range(nx):
            if reihe[x]:
                nah = sum(fremd[x - 5:x + 6]) if x >= 5 else sum(fremd[:x + 6])
                pfade.setdefault(min(nah, 6), []).append(f"M{x * p} {y * p}h{p - 3}v{p - 3}h-{p - 3}z")
    kraft = {0: ("base04", 0.14), 1: ("base0D", 0.35), 2: ("base0D", 0.6), 3: ("base0C", 0.7), 4: ("base0B", 0.75), 5: ("base0E", 0.8), 6: ("base09", 0.85)}
    return "".join(f'<path d="{"".join(d)}" fill="{ton(f, *kraft[k])}"/>' for k, d in sorted(pfade.items()))


def m_labyrinth(f, b, h, w):
    """10 PRINT CHR$(205.5+RND(1)); : GOTO 10 on the C64; every connected wall has one colour."""
    p = 47
    nx, ny = b // p + 1, h // p + 1
    eltern = {}

    def wurzel(k):
        while eltern.setdefault(k, k) != k:
            eltern[k] = eltern[eltern[k]]
            k = eltern[k]
        return k
    striche = []
    for y in range(ny):
        for x in range(nx):
            a, c = ((x, y), (x + 1, y + 1)) if w.random() < 0.5 else ((x + 1, y), (x, y + 1))
            eltern[wurzel(a)] = wurzel(c)
            striche.append((a, c))
    waende = {}
    for a, c in striche:
        waende.setdefault(wurzel(a), []).append(f"M{a[0] * p} {a[1] * p}L{c[0] * p} {c[1] * p}")
    aus = []
    for d in waende.values():
        farbe = ton(f, w.choice(BUNT), 0.75 if len(d) > 24 else 0.28)
        aus.append(f'<path d="{"".join(d)}" stroke="{farbe}" stroke-width="9" stroke-linecap="round" fill="none"/>')
    return "".join(aus)


def svg(muster, f, b, h, wurf):
    innen = globals()[f"m_{muster}"](f, b, h, random.Random(f"{muster} {wurf}"))
    return (f'<svg xmlns="http://www.w3.org/2000/svg" width="{b}" height="{h}" viewBox="0 0 {b} {h}">'
            f'<rect width="{b}" height="{h}" fill="{f["base00"]}"/>{innen}</svg>')


# ── making and showing ──
def groesse():
    """Of the biggest screen."""
    m = [(m["width"], m["height"]) for m in basis.hypr_json("monitors") or [] if not m.get("disabled")]
    return max(m, key=lambda g: g[0] * g[1], default=(2256, 1504))


def bild(was, rastern, wurf):
    """The finished picture for the setting, made when it is not there yet."""
    f, (b, h) = basis.farben(), groesse()
    stoff = [was, sorted(f.items()), b, h, wurf, Path(__file__).stat().st_size]
    if was not in MUSTER:
        try:
            stoff += [rastern, Path(was).stat().st_mtime]
        except OSError as e:
            raise basis.Fehler(f"Das Bild {was} ist weg.") from e
    ziel = ORDNER / (hashlib.sha256(json.dumps(stoff).encode()).hexdigest()[:16] + ".png")
    if ziel.exists():
        ziel.touch()  # the newest ones stay, see below
        return ziel
    ORDNER.mkdir(parents=True, exist_ok=True)
    neu = ziel.with_suffix(".neu.png")
    if was in MUSTER:
        ok, _ = basis.still("resvg", "-", str(neu), eingabe=svg(was, f, b, h, wurf), frist=60)
    else:
        feld = ["-auto-orient", "-resize", f"{b}x{h}^", "-gravity", "center", "-extent", f"{b}x{h}"]
        if rastern:  # three screen pixels are one of the picture
            palette = "P3 16 1 255 " + " ".join(str(int(f[f"base0{i:X}"][j:j + 2], 16)) for i in range(16) for j in (1, 3, 5))
            basis.schreibe(ORDNER / "palette.ppm", palette)
            feld += ["-resize", f"{b // 3}x{h // 3}!", "-dither", "FloydSteinberg", "-remap", str(ORDNER / "palette.ppm"),
                     "-filter", "point", "-resize", f"{b}x{h}!"]
        ok, _ = basis.still("magick", was, *feld, str(neu), frist=60)
    if not ok or not neu.exists():
        neu.unlink(missing_ok=True)
        raise basis.Fehler("Das Bild ließ sich nicht zeichnen.")
    neu.rename(ziel)
    alle = sorted(ORDNER.glob("*.png"), key=lambda p: p.stat().st_mtime, reverse=True)
    for alt in alle[24:]:
        alt.unlink()
    return ziel


def wurf():
    w = basis.lade(basis.EIGENE, {}).get("aussehen.wurf", 0)
    return w if isinstance(w, int) else 0


def vorbereiten(was, rastern):
    """Makes the picture and names it in the file hyprpaper starts with."""
    datei = bild(was, rastern, wurf())
    basis.schreibe(basis.STAND / "hyprpaper.conf", f"splash=false\nwallpaper {{\n  monitor=\n  path={datei}\n}}\n")
    return datei


def setze(was, rastern):
    """Makes it, keeps it for the next login and shows it; the message is for the owner."""
    try:
        datei = vorbereiten(was, rastern)
    except basis.Fehler as e:
        return str(e)
    ok, aus = basis.still("hyprctl", "hyprpaper", "wallpaper", f",{datei}")
    if ok and "rror" not in aus and "ouldn't" not in aus:
        return ""
    ok, _ = basis.still("systemctl", "--user", "try-restart", "hyprpaper.service")
    return "" if ok else "Gespeichert, gilt ab dem nächsten Anmelden"


def haupt(argv):
    import einstellungen
    werte = einstellungen.Werte()
    jetzt, rastern = werte["aussehen.hintergrund"], werte["aussehen.rastern"]
    alle = auswahl()
    if not argv:
        for n, titel in alle.items():
            print(f"{'●' if n == jetzt else '○'} {n if n in MUSTER else titel:<12} {titel if n in MUSTER else 'dein Bild'}")
        return 0
    if len(argv) != 1:
        raise basis.Fehler("Zu viele Wörter. Hilfe: hintergrund --hilfe")
    was = argv[0]
    if was == "vorbereiten":  # before hyprpaper starts (schreibtisch.nix)
        vorbereiten(jetzt, rastern)
        return 0
    if was in ("neu", "wuerfeln"):  # neu: farbe calls it after a new palette
        if was == "wuerfeln":
            werte.eigene["aussehen.wurf"] = wurf() + 1
            basis.schreibe(basis.EIGENE, json.dumps(werte.eigene, indent=2, ensure_ascii=False, sort_keys=True) + "\n")
        meldung = setze(jetzt, rastern)
    else:
        if was == "weiter":
            namen = list(alle)
            was = namen[(namen.index(jetzt) + 1) % len(namen)] if jetzt in namen else namen[0]
        elif was not in alle:
            pfad = next((p for p in (Path(was).expanduser(), EIGENE_BILDER / was) if p.is_file()), None)
            if pfad is None:
                raise basis.Fehler(f"{was} gibt es nicht. Alle Bilder: hintergrund")
            was = str(pfad.resolve())
        meldung = werte.setze("aussehen.hintergrund", was)
        meldung = meldung or f"Hintergrund: {einstellungen.NAMEN['aussehen.hintergrund'].anzeige(was)}"
    if meldung:
        print(meldung, file=sys.stderr if argv[0] == "neu" else sys.stdout)
    return 0
