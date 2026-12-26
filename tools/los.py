"""los: the one way in. A terminal menu in plain German that shows the real command, explains its parts and runs it,
so the owner learns the commands while using them. No shortcuts to remember: type, arrows, Enter, Esc.
Rows: tools/los.toml (on the laptop ~/.config/los/los.toml; LOS_LISTE overrides). Needs fzf; the only state is
~/.local/state/los/stand.json (uses and right answers per command). Test: tools/los.test.sh."""
import json
import os
import random
import re
import readline  # noqa: F401  (arrow keys in every input())
import shlex
import subprocess
import sys
import tomllib

HILFE = """los – ein Menü für alles. Du sagst, was du willst, los zeigt den Befehl dazu.

  los          öffnet das Menü: tippen sucht, Enter startet, Esc geht zurück
  los WORT     öffnet das Menü und sucht gleich nach dem Wort
  los üben     fünf kurze Fragen: du tippst den Befehl selbst
  los liste    alle Befehle als Text

Punkte vor der Zeile: ○ neu, ◐ schon benutzt, ● kannst du (dreimal richtig geübt).
Beispiel: los platte"""

HIER = os.path.dirname(os.path.abspath(__file__))
HOME = os.path.expanduser("~")
STAND = os.path.join(os.environ.get("XDG_STATE_HOME") or f"{HOME}/.local/state", "los", "stand.json")
ZUERST = os.path.join(os.environ.get("XDG_CACHE_HOME") or f"{HOME}/.cache", "los", "zuerst.txt")
GEKONNT = 3  # right answers until a command counts as learned
FRAGEN = 5
PLATZ = re.compile(r"<([^<>]+)>")
FARBEN = {"fett": "1", "grau": "2", "gruen": "32", "gelb": "33", "blau": "36"}


def farbe(text, name):
    return text if os.environ.get("NO_COLOR") else f"\033[{FARBEN[name]}m{text}\033[0m"


def lade():
    pfade = [os.environ.get("LOS_LISTE"), os.path.join(HIER, "los.toml"), f"{HOME}/.config/los/los.toml"]
    for p in pfade:
        if p and os.path.exists(p):
            with open(p, "rb") as f:
                return tomllib.load(f)
    sys.exit("los: Die Liste los.toml fehlt.")


def lies_stand():
    try:
        with open(STAND, encoding="utf-8") as f:
            return json.load(f)
    except (OSError, ValueError):
        return {}


def zaehle(befehl, feld, wert=1):
    stand = lies_stand()
    eintrag = stand.setdefault(befehl, {})
    eintrag[feld] = max(0, eintrag.get(feld, 0) + wert)
    os.makedirs(os.path.dirname(STAND), exist_ok=True)
    neu = f"{STAND}.{os.getpid()}"
    with open(neu, "w", encoding="utf-8") as f:
        json.dump(stand, f, ensure_ascii=False, indent=1)
    os.replace(neu, STAND)


def punkt(b, stand):
    s = stand.get(b["befehl"], {})
    if s.get("richtig", 0) >= GEKONNT:
        return "●"
    return "◐" if s.get("benutzt") or s.get("richtig") else "○"


def erklaerung(b):
    breite = max(len(teil) for teil, _ in b["teile"])
    zeilen = [farbe(b["was"], "fett"), "", "  " + farbe(b["befehl"], "gruen"), ""]
    zeilen += [f"  {farbe(teil.ljust(breite), 'blau')}  {text}" for teil, text in b["teile"]]
    return "\n".join(zeilen)


# ── The next task of the main project, from a cache so the menu opens at once ──
def auffrischen(projekt):
    r = subprocess.run(["bm", "read", f"projects/{projekt}"], capture_output=True, text=True, timeout=30)
    offen = re.findall(r"^- \[ \] (.+)$", r.stdout, re.M)
    if r.returncode or not r.stdout.strip() or r.stdout.startswith("NOT_FOUND"):
        return
    meine = [a for a in offen if "(vino" in a]
    os.makedirs(os.path.dirname(ZUERST), exist_ok=True)
    with open(ZUERST, "w", encoding="utf-8") as f:
        f.write(meine[0] if meine else "")


def stream():
    """Stream mode (waybar-stream) is on while one of its flag files exists."""
    lauf = os.environ.get("XDG_RUNTIME_DIR")
    return bool(lauf) and any(os.path.exists(f"{lauf}/bar-stream-{art}") for art in ("auto", "manual"))


def zuerst():
    if stream():
        return ""
    try:
        subprocess.Popen([sys.executable, os.path.abspath(__file__), "--auffrischen"], start_new_session=True,
                         stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        with open(ZUERST, encoding="utf-8") as f:
            return f.read().strip()
    except OSError:
        return ""


# ── Menu ──
def zeilen(liste, stand):
    bg = max(len(b["gruppe"]) for b in liste)
    bw = max(len(b["was"]) for b in liste)
    for nr, b in enumerate(liste):
        yield (f"{nr}\t{punkt(b, stand)} {farbe(b['gruppe'].ljust(bg), 'blau')}  {b['was'].ljust(bw)}"
               f"  {farbe(b['befehl'] + '  ' + b.get('woerter', ''), 'grau')}")


def waehle(liste, wort):
    """Index of the picked row, None on Esc."""
    stand = lies_stand()
    gekonnt = sum(punkt(b, stand) == "●" for b in liste)
    kopf = f"tippen = suchen   Enter = starten   Esc = zu      gelernt: {gekonnt} von {len(liste)}, mehr mit: los üben"
    aufgabe = zuerst()
    if aufgabe:
        breite = max(30, os.get_terminal_size(sys.stderr.fileno()).columns - 14 if sys.stderr.isatty() else 80)
        kurz = aufgabe if len(aufgabe) <= breite else aufgabe[:breite - 1] + "…"
        kopf = farbe("ZUERST: ", "gelb") + kurz + "\n" + kopf
    selbst = f"{shlex.quote(sys.executable)} {shlex.quote(os.path.abspath(__file__))}"
    r = subprocess.run(
        ["fzf", "--ansi", "--exact", "-i", "--no-hscroll", "--delimiter", "\t", "--with-nth", "2..",
         "--layout", "reverse", "--height", "100%", "--prompt", "Was willst du tun? ", "--header", kopf,
         "--query", wort, "--preview", f"{selbst} --zeig {{1}}", "--preview-window", "down,11,wrap"],
        input="\n".join(zeilen(liste, stand)), stdout=subprocess.PIPE, text=True)
    return int(r.stdout.split("\t")[0]) if r.returncode == 0 and r.stdout else None


def fuelle(befehl, werte):
    return PLATZ.sub(lambda m: shlex.quote(werte[m[1]]), befehl)


def starte(b):
    """Asks for the <...> values, shows the real command and runs it. False when the owner left a value empty."""
    print("\n" + erklaerung(b) + "\n")
    werte = {}
    for name in PLATZ.findall(b["befehl"]):
        werte[name] = input(f"{name}: ").strip()
        if not werte[name]:
            return False
    befehl = fuelle(b["befehl"], werte)
    print(farbe("$ " + befehl, "gruen") + "\n", flush=True)
    p = subprocess.Popen(["bash", "-c", befehl])
    while p.returncode is None:
        try:
            p.wait()
        except KeyboardInterrupt:  # the command got the Ctrl+C too and ends in its own time (subprocess.run would kill it)
            print()
    zaehle(b["befehl"], "benutzt")
    return True


def menue(liste, wort):
    while (nr := waehle(liste, wort)) is not None:
        wort = ""
        try:
            if starte(liste[nr]):
                print("\n" + farbe("Enter = zurück zum Menü", "grau"))
                input()
        except (KeyboardInterrupt, EOFError):
            print()


# ── Practice ──
def glatt(text):
    """Same command, whatever the spaces, quotes and order of the flags: (words in order, flags sorted)."""
    try:
        teile = shlex.split(text)
    except ValueError:
        teile = text.split()
    worte = [t.removesuffix(".service") for t in teile if not t.startswith("-")]
    flags = [f for t in teile if t.startswith("-") for f in ([t] if t.startswith("--") else t[1:])]
    return worte, sorted(flags)


def richtig(b, antwort):
    probe = b.get("probe", {})
    return glatt(antwort) in [glatt(fuelle(x, probe)) for x in [b["befehl"], *b.get("auch", [])]]


def ueben(liste):
    """Used but not learned first, then the next new ones in menu order, learned ones last."""
    stand = lies_stand()
    folge = sorted(liste, key=lambda b: {"◐": 0, "○": 1, "●": 2}[punkt(b, stand)])
    fragen = folge[:FRAGEN]
    random.shuffle(fragen)
    gut = 0
    print("Tipp den Befehl. Weißt du ihn nicht, drück einfach Enter. Er wird hier nicht ausgeführt.\n")
    for nr, b in enumerate(fragen, 1):
        probe = ", ".join(f"{k}: {v}" for k, v in b.get("probe", {}).items())
        print(farbe(f"{nr}. {b['was']}", "fett") + (f"  ({probe})" if probe else ""))
        if richtig(b, input("$ ")):
            gut += 1
            zaehle(b["befehl"], "richtig")
            print(farbe("Richtig.", "gruen") + "\n")
        else:
            zaehle(b["befehl"], "richtig", -1)
            print(farbe("Merken:", "gelb") + "\n" + erklaerung(b) + "\n")
    print(f"{gut} von {len(fragen)} richtig.")


def main(argv):
    if argv[:1] in (["--hilfe"], ["hilfe"], ["-h"], ["--help"]):
        print(HILFE)
        return 0
    daten = lade()
    liste = daten["befehl"]
    if argv[:1] == ["--zeig"]:
        print(erklaerung(liste[int(argv[1])]))
    elif argv == ["--auffrischen"]:
        auffrischen(daten["zuerst"]["projekt"])
    elif argv == ["liste"]:
        for b in liste:
            print(f"{b['was']}\n    {b['befehl']}")
    elif argv in (["üben"], ["ueben"]):
        ueben(liste)
    else:
        menue(liste, " ".join(argv))
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main(sys.argv[1:]))
    except (KeyboardInterrupt, EOFError):
        print()
        sys.exit(130)
