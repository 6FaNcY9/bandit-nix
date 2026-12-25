"""WCAG 2 contrast check for a base16/base24 palette: kontrast.py themes/x.yaml FOCUS-SLOT. Exit 1 when a rule fails.
On the ground (base00) and on the surface (base01): text >= 7:1; quiet text, focus, ok, warn, error and every other
accent >= 4.5:1. Text on a selection (base02) and the ground on a focus-coloured fill >= 4.5:1. The bright terminal
colours (base12-17), when the file has them, >= 4.5:1 on the ground."""
import re
import sys


def lum(h):
    r, g, b = (int(h[i:i + 2], 16) / 255 for i in (0, 2, 4))
    return sum(w * (c / 12.92 if c <= 0.03928 else ((c + 0.055) / 1.055) ** 2.4)
               for w, c in ((0.2126, r), (0.7152, g), (0.0722, b)))


def ratio(a, b):
    x, y = sorted((lum(a), lum(b)), reverse=True)
    return (x + 0.05) / (y + 0.05)


def regeln(p, focus):
    """(name, foreground, background, minimum) of every rule."""
    for grund, bg in (("Grund", "base00"), ("Fläche", "base01")):
        yield f"Text auf {grund}", "base05", bg, 7
        for slot in ("base03", "base04", *(f"base0{c}" for c in "89ABCDEF")):
            yield f"{slot} auf {grund}", slot, bg, 4.5
    yield "Text auf Auswahl", "base05", "base02", 4.5
    yield "Grund auf Akzent", "base00", focus, 4.5
    for slot in sorted(k for k in p if "base12" <= k <= "base17"):
        yield f"{slot} auf Grund", slot, "base00", 4.5


def main(path, focus):
    with open(path, encoding="utf-8") as f:
        p = {k: v.lower() for k, v in re.findall(r'^\s*(base[01][0-9A-F]):\s*"?#?([0-9a-fA-F]{6})\b', f.read(), re.M)}
    missing = [f"base0{c}" for c in "0123456789ABCDEF" if f"base0{c}" not in p]
    if missing or focus not in p:
        print(f"{path}: es fehlt {' '.join(missing) or focus}")
        return 1
    werte = [(ratio(p[a], p[b]), name, mindestens) for name, a, b, mindestens in regeln(p, focus)]
    schlecht = [w for w in werte if w[0] < w[2]]
    for v, name, mindestens in schlecht:
        print(f"{path}: {name} {v:.2f}, nötig {mindestens}")
    print(f"{path}: {len(werte)} Werte, kleinster {min(werte)[0]:.2f} ({min(werte)[1]}), {len(schlecht)} zu klein")
    return 1 if schlecht else 0


if __name__ == "__main__":
    sys.exit(main(*sys.argv[1:]))
