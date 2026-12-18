"""wie: find the owner's tool for a word, without an LLM. Reads tools/werkzeuge.txt
(on the laptop ~/.config/wie/werkzeuge.txt; WIE_LISTE overrides, WIE_AUSNAHMEN the exceptions file).
`wie --pruefen` runs nothing: it checks PATH and ~/.local/bin against the list. Test: tools/wie.test.sh."""
import difflib
import fnmatch
import os
import shutil
import sys

HILFE = """wie – findet das passende Werkzeug zu einem Wort.

  wie WORT        zeigt die besten Werkzeuge mit Beispiel
  wie WORT WORT   alle Wörter müssen passen
  wie             zeigt alle Werkzeuge, eins pro Zeile
  wie --pruefen   prüft, ob jedes Werkzeug da ist und eine Zeile hat

Beispiel: wie minecraft
Liste: tools/werkzeuge.txt in bandit-nix."""

LISTE = os.environ.get("WIE_LISTE") or os.path.expanduser("~/.config/wie/werkzeuge.txt")
AUSNAHMEN = os.environ.get("WIE_AUSNAHMEN") or os.path.join(os.path.dirname(LISTE), "werkzeuge.ausnahmen")
FELDER = ("name", "was", "woerter", "beispiel", "quelle", "hilfe")


def zeilen(pfad):
    with open(pfad, encoding="utf-8") as f:
        for nr, z in enumerate(f, 1):
            z = z.strip()
            if z and not z.startswith("#"):
                yield nr, z


def lade(pfad=LISTE):
    """Registry lines as dicts, plus one German message per broken line (the tool still works)."""
    tools, fehler = [], []
    for nr, z in zeilen(pfad):
        f = [x.strip() for x in z.split("|")]
        if len(f) != 6:
            fehler.append(f"Zeile {nr}: {len(f)} Felder statt 6: {z}")
            continue
        t = dict(zip(FELDER, f))
        if not (t["name"] and t["was"] and t["beispiel"]):
            fehler.append(f"Zeile {nr}: name, was oder beispiel ist leer")
        elif t["hilfe"] not in ("ok", "offen"):
            fehler.append(f"Zeile {nr}: hilfe muss ok oder offen sein")
        elif t["quelle"] not in ("hm", "paket") and not t["quelle"].startswith("extern:"):
            fehler.append(f"Zeile {nr}: quelle muss hm, paket oder extern:REPO sein")
        else:
            tools.append(t)
    return tools, fehler


def punkte(t, woerter):
    """name 3 > woerter 2 > was 1 per word; 0 when one word matches nowhere."""
    summe = 0
    for w in woerter:
        p = 3 if w in t["name"].lower() else 2 if w in t["woerter"].lower() else 1 if w in t["was"].lower() else 0
        if not p:
            return 0
        summe += p
    return summe


def suche(tools, woerter):
    woerter = [w.lower() for w in woerter]
    treffer = sorted(((punkte(t, woerter), t["name"], t) for t in tools), key=lambda x: (-x[0], x[1]))
    treffer = [t for p, _, t in treffer if p]
    if not treffer:
        alle = {t["name"] for t in tools} | {w.lower() for t in tools for w in t["woerter"].split()}
        nah = [n for w in woerter for n in difflib.get_close_matches(w, alle, n=3)]
        print("Nichts gefunden." + (f" Meintest du: {', '.join(dict.fromkeys(nah))}?" if nah else " Alle zeigen: wie"))
        return 1
    for t in treffer[:5]:
        print(f"{t['name']} – {t['was']}")
        print(f"  Beispiel: {t['beispiel']}")
        print(f"  Mehr: {t['name']} --hilfe" if t["hilfe"] == "ok" else "  Mehr: noch keine --hilfe")
    if len(treffer) > 5:
        print(f"… und {len(treffer) - 5} mehr. Noch ein Wort dazu macht die Liste kürzer.")
    return 0


def ausnahmen(pfad=AUSNAHMEN):
    if not os.path.exists(pfad):
        return []
    return [z.split()[0] for _, z in zeilen(pfad)]


def pruefen(tools, fehler):
    """Executes nothing: PATH lookups and a directory listing only."""
    probleme = list(fehler)
    for t in tools:
        if t["quelle"] in ("hm", "paket") and not shutil.which(t["name"]):
            probleme.append(f"{t['name']}: nicht auf dem PATH (quelle {t['quelle']})")
    namen = {t["name"] for t in tools}
    muster = ausnahmen()
    bin_dir = os.path.expanduser("~/.local/bin")
    for n in sorted(os.listdir(bin_dir)) if os.path.isdir(bin_dir) else []:
        p = os.path.join(bin_dir, n)
        if n.startswith(".") or ".bak" in n or ".hm-backup" in n or n == "__pycache__":
            continue  # hidden files and backup junk
        if os.path.islink(p) and os.readlink(p).startswith("/nix/store/"):
            continue
        if n in namen or any(fnmatch.fnmatchcase(n, m) for m in muster):
            continue
        probleme.append(f"{n}: liegt lose in ~/.local/bin, keine Zeile in werkzeuge.txt")
    for p in probleme:
        print("PROBLEM: " + p)
    print(f"{len(probleme)} Probleme." if probleme else "Alles gut: jedes Werkzeug ist da und hat eine Zeile.")
    return 1 if probleme else 0


def main(argv):
    if argv[:1] in (["--hilfe"], ["hilfe"], ["-h"], ["--help"]):
        print(HILFE)
        return 0
    try:
        tools, fehler = lade()
    except OSError as e:
        print(f"wie: Liste fehlt ({e}).", file=sys.stderr)
        return 2
    if argv == ["--pruefen"]:
        return pruefen(tools, fehler)
    for f in fehler:
        print("wie: " + f, file=sys.stderr)
    if not argv:
        breite = max((len(t["name"]) for t in tools), default=0)
        for t in sorted(tools, key=lambda t: t["name"]):
            print(f"{t['name']:<{breite}}  {t['was']}")
        return 0
    return suche(tools, argv)


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
