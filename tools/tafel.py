"""tafel: three small tmux menus that only show and copy (drawings and plan: vino, 2026-12-27).

  tafel git        Alt+G  the code in the folder of the active pane: changed files, branches, commits, delivery queue
  tafel einsatz    Alt+E  pentest: target, scope, VPN, own addresses, own listeners, folder
  tafel rechner    Alt+R  the laptop: ports, builds, containers, failed units, load

Enter opens or reads, y copies, / searches, Esc closes, Alt+S/A/G/E/R changes the menu (S and A are `arbeit wahl`).
Nothing here starts a scan, sends to the net, commits, stops or restarts anything.

Stream mode (flag files of waybar-stream): what belongs to ~/pentest or ~/src/sec is not in the rows, the preview or the
footer. The rows then do not even hold it: y reads the value again.

Inside: _zeilen MENU [COLUMNS], _nachladen MENU FILE, _vorschau MENU KEY, _enter MENU KEY, _lesen MENU KEY, _los MENU KEY,
_kopieren MENU KEY. A row is KEY<TAB>text<TAB>footer; the key is percent-encoded, so no file name can break fzf or a shell.
"""
import fnmatch
import ipaddress
import json
import os
import re
import shlex
import shutil
import signal
import subprocess
import sys
import tempfile
import time
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
from urllib.parse import quote, unquote

HEIM = Path(os.environ.get("HOME", "/"))
PROC = Path(os.environ.get("TAFEL_PROC", "/proc"))
SCOPE = HEIM / "src/scope.md"
SITZUNG = HEIM / "src/sec/.pentest-session"
ARBEIT = HEIM / ".local/bin/arbeit"
SELBST = shlex.quote(sys.argv[0] if "/" in sys.argv[0] else shutil.which(sys.argv[0]) or sys.argv[0])
MENUES = [("s", "Sitzungen"), ("a", "Claude"), ("g", "Git"), ("e", "Einsatz"), ("r", "Rechner")]
BUCHSTABE = {"git": "g", "einsatz": "e", "rechner": "r"}
TAKT = {"git": 3, "einsatz": 2, "rechner": 3}
VERBORGEN = "•••"
JETZT = time.time()
os.environ["GIT_OPTIONAL_LOCKS"] = "0"  # the menu asks every few seconds and must not hold up a commit


# ── helpers ──
def lauf(*befehl, ordner=None, frist=4):
    """Output of a command, None when it is missing, fails or hangs."""
    try:
        r = subprocess.run(befehl, cwd=ordner, capture_output=True, timeout=frist, stdin=subprocess.DEVNULL)
    except (OSError, subprocess.TimeoutExpired):
        return None
    return r.stdout.decode("utf-8", "surrogateescape") if r.returncode == 0 else None


def sauber(s):
    return re.sub(r"[\x00-\x1f\x7f-\x9f\ud800-\udfff]", "?", str(s))


def lese(pfad):
    try:
        return Path(pfad).read_text("utf-8", "replace")
    except OSError:
        return ""


def stream():
    d = os.environ.get("XDG_RUNTIME_DIR", "")
    return bool(d) and any(os.path.exists(f"{d}/bar-stream-{x}") for x in ("auto", "manual"))


def unter(pfad, *ordner):
    p = {os.path.normpath(pfad), os.path.realpath(pfad)}
    o = {os.path.normpath(x) for x in ordner} | {os.path.realpath(x) for x in ordner}
    return any(a == b or a.startswith(b + "/") for a in p for b in o)


def privat(pfad):
    return unter(pfad, HEIM / "pentest", HEIM / "src/sec")


def kurzpfad(p):
    p = str(p)
    return "~" + p[len(str(HEIM)):] if p == str(HEIM) or p.startswith(f"{HEIM}/") else p


def dauer(s):
    s = max(0, int(s))
    if s < 60:
        return "unter 1 min"
    if s < 3600:
        return f"{s // 60} min"
    if s < 86400:
        return f"{s // 3600} h"
    return f"{s // 86400} T"


def vor(t):
    return "gerade eben" if JETZT - t < 60 else "vor " + dauer(JETZT - t)


def links_kurz(s, n):
    return s if len(s) <= n else "…" + s[len(s) - n + 1:]


def kurz(s, n):
    return s if len(s) <= n else s[:max(0, n - 1)] + "…"


def tmux(*a):
    return (lauf("tmux", *a, frist=2) or "").rstrip("\n")


# ── colours: the options of tmux.conf, so a palette changes them too ──
STANDARD = {"akzent": "35", "flaeche": "40", "sitzung": "35", "fenster": "32", "teilen": "36", "achtung": "33", "gut": "32", "leise": "2",
            "fehler": "31", "blau": "34", "text": "39", "block": "40"}
NAMEN = ["black", "red", "green", "yellow", "blue", "magenta", "cyan", "white"]
FARBEN = {}


def farben_laden():
    FARBEN.update(STANDARD)
    for z in tmux("show-options", "-g").splitlines():
        m = re.fullmatch(r'@(\w+) "?(#[0-9a-fA-F]{6}|[a-z]+)"?', z)
        if not m or m[1] not in STANDARD:
            continue
        basis = 4 if m[1] in ("flaeche", "block") else 3
        if m[2][0] == "#":
            FARBEN[m[1]] = f"{basis}8;2;" + ";".join(str(int(m[2][i:i + 2], 16)) for i in (1, 3, 5))
        elif m[2] in NAMEN:
            FARBEN[m[1]] = f"{basis}{NAMEN.index(m[2])}"


def f(farbe, s, fett=False):
    return f"\033[{'1;' if fett else ''}{FARBEN[farbe]}m{s}\033[0m" if s else ""


def fett(s):
    return f"\033[1m{s}\033[0m"


def leise(s):
    return f("leise", s)


def sichtbar(s):
    return re.sub(r"\033\[[0-9;]*m", "", s)


def spalte(s, n, rechts=False):
    """Padded to n visible characters; longer text stays, the caller has cut it."""
    luft = " " * max(0, n - len(sichtbar(s)))
    return luft + s if rechts else s + luft


def schneide(s, n):
    """Cut to n visible characters, the colours kept."""
    if len(sichtbar(s)) <= n:
        return s
    aus, da = "", 0
    for teil in re.split(r"(\033\[[0-9;]*m)", s):
        if teil.startswith("\033"):
            aus += teil
        elif da < n:
            nimm = teil if da + len(teil) < n else teil[:n - da - 1] + "…"
            aus += nimm
            da += len(nimm)
    return aus + "\033[0m"


def passend(platz, *teile):
    """The parts with a dot between them; what does not fit goes as a whole, the last ones first."""
    teile = [x for x in teile if x]
    while len(teile) > 1 and len(sichtbar(" · ".join(teile))) > platz:
        teile.pop()
    return leise(" · ").join(teile)


def waehle(platz, *texte):
    """The first text that fits, else the last."""
    return next((x for x in texte if len(sichtbar(x)) <= platz), texte[-1])


# ── the frame ──
def kopfzeile(menue, breit, an):
    da = os.access(ARBEIT, os.X_OK)
    teile = []
    for b, name in MENUES:
        if b in "sa" and not da:
            continue
        if b == BUCHSTABE[menue]:
            teile.append(f"\033[1;{FARBEN['block']}m\033[{FARBEN['akzent']}m {b.upper()} {name} \033[0m")
        else:
            teile.append(" " + f("akzent", b.upper(), True) + (" " + leise(name) if breit >= 70 else "") + " ")
    zeile = "".join(teile)
    rechts = f"\033[1;7;{FARBEN['achtung']}m STREAM\u2800\033[0m" if an else leise("Alt+Buchstabe wechselt das Menü") if breit >= 70 else ""
    luft = breit - len(sichtbar(zeile)) - len(sichtbar(rechts))
    return zeile + (" " * luft + rechts if rechts and luft > 1 else "")


def fuss(tasten, rest="/ suchen · Esc zu", hinweis=""):
    """Footer: \\1 and \\2 around a key make it bold, \\036 is a new line (fzf strips colours from the row it hands on)."""
    def z(s):
        return " · ".join(re.sub(r"^(\S+)", "\1\\1\2", t) for t in s.split(" · ") if t)
    unten = z(rest) + (f"     {hinweis}" if hinweis else "")
    return f"{z(tasten)}\036{unten}" if tasten else f"{unten}\036 "


KNAPP = [("d alles Geänderte zeigen", "d alles"), ("alles Geänderte zeigen", "alles zeigen"), ("Zweig-Name", "Zweig"), ("neues Fenster in dem Ordner", "Fenster dort"),
         ("neues Fenster im Ordner", "Fenster dort"), ("neues Fenster dort", "Fenster dort"), ("zur Sitzung springen", "zur Sitzung"), ("Port-Nummer", "Port"), ("Programm-Nummer", "Nummer")]


class Tafel:
    def __init__(self, menue, breit):
        self.menue, self.breit, self.an = menue, breit, stream()
        self.schmal = breit < 70
        self.zeilen = []
        self.info = ""

    def zeile(self, wort, farbe, schluessel, text, tasten="", rest="/ suchen · Esc zu", hinweis=""):
        if self.schmal:
            for lang, knapp in KNAPP:
                tasten, rest = tasten.replace(lang, knapp), rest.replace(lang, knapp)
        k = quote(schluessel, safe=":", errors="surrogateescape")
        t = schneide(f(farbe, f"{wort:<8}", True) + text, self.breit)
        self.zeilen.append(f"{k}\t{t}\t{fuss(tasten, rest, '' if self.schmal else hinweis)}")

    def fertig(self):
        kopf = [kopfzeile(self.menue, self.breit, self.an), schneide(leise(self.info), self.breit)]
        return "\n".join([f"\t{k}\t" for k in kopf] + self.zeilen) + "\n"


def hier():
    """The session below the popup. Without it tmux takes the terminal used last, which can be another one."""
    nr = os.environ.get("TMUX", "").rpartition(",")[2]
    return f"${nr}" if nr.isdigit() else ""


def ordner_hier():
    """The folder of the pane below the popup."""
    o = os.environ.get("TAFEL_ORDNER") or (tmux("display-message", "-p", "-t", f"{hier()}:", "#{pane_current_path}") if hier() else "")
    return o if o and os.path.isdir(o) else os.getcwd()


# ── git ──
def git(ordner, *a, **k):
    return lauf("git", "-C", str(ordner), *a, **k)


def hauptzweig(ordner):
    for z in ("origin/main", "origin/master"):
        if git(ordner, "rev-parse", "-q", "--verify", z) is not None:
            return z
    return ""


def abstaende(ordner, basis, spitzen):
    """commit → (ahead, behind) against the main branch on the server, as fetched last. A commit counts by its content: signing it
    again for the delivery gives it another number. That takes 0.2 s each, but two commits never change: it is kept."""
    nummer = (git(ordner, "rev-parse", "-q", "--verify", basis) or "").strip() if basis else ""
    spitzen = {s for s in spitzen if s.strip("0")}
    if not nummer:
        return {}
    merk = Path(os.environ.get("XDG_RUNTIME_DIR") or tempfile.gettempdir(), f"tafel-abstand-{os.getuid()}.json")
    try:
        alt = json.loads(lese(merk) or "{}")
        aus = {s: tuple(alt[f"{nummer} {s}"]) for s in spitzen if f"{nummer} {s}" in alt}
    except (ValueError, TypeError, AttributeError):
        alt, aus = {}, {}

    def zaehle(s):
        r = git(ordner, "rev-list", "--left-right", "--cherry-pick", "--count", f"{nummer}...{s}", "--")
        return s, tuple(map(int, r.split()))[::-1] if r else (0, 0)
    fehlt = spitzen - set(aus)
    if fehlt:
        with ThreadPoolExecutor(8) as pool:
            aus.update(pool.map(zaehle, fehlt))
        alt = dict(list(alt.items())[-200:]) | {f"{nummer} {s}": aus[s] for s in fehlt}
        try:
            neu = f"{merk}.{os.getpid()}"
            Path(neu).write_text(json.dumps(alt))
            os.replace(neu, merk)
        except OSError:
            pass
    return aus


def dateien(ordner):
    """[(sign, path)] of what git status reports."""
    aus, teile = [], iter((git(ordner, "status", "--porcelain=v2", "-z") or "").split("\0"))
    for z in teile:
        if z[:1] in ("1", "2", "u"):
            n = {"1": 8, "2": 9, "u": 10}[z[0]]
            xy, pfad = z.split(" ", 2)[1], z.split(" ", n)[n]
            if z[0] == "2":
                next(teile, None)  # the old name
            zeichen = "U" if z[0] == "u" else next((x for x in xy if x != "."), "M")
            aus.append((zeichen, pfad))
        elif z[:1] == "?":
            aus.append(("??", z[2:]))
    return aus


def zahlen(ordner):
    """path → (added, removed) against the last commit."""
    aus, teile = {}, iter((git(ordner, "diff", "HEAD", "--numstat", "-z", "--no-ext-diff") or "").split("\0"))
    for z in teile:
        t = z.split("\t")
        if len(t) == 3:
            pfad = t[2]
            if not pfad:  # renamed: old and new name follow
                next(teile, None)
                pfad = next(teile, "")
            aus[pfad] = (t[0], t[1])
    return aus


def zweige(ordner):
    """[(folder, commit, branch)] of the worktrees."""
    aus = []
    for block in (git(ordner, "worktree", "list", "--porcelain", "-z") or "").split("\0\0"):
        d = dict(z.partition(" ")[::2] for z in block.strip("\0").split("\0"))
        if "worktree" in d and "bare" not in d and "prunable" not in d:
            aus.append((d["worktree"], d.get("HEAD", ""), d.get("branch", "").removeprefix("refs/heads/") or "ohne Zweig"))
    return aus


def schlange():
    d = os.environ.get("LIEFERN_DIR") or (os.environ.get("XDG_STATE_HOME") or f"{HEIM}/.local/state") + "/liefern"
    return [Path((lese(p).splitlines() or [""])[0]).name.removesuffix(".sh") for p in sorted(Path(d).glob("warten/*.eintrag"))]


def wurzel(ordner):
    return (git(ordner, "rev-parse", "--show-toplevel") or "").rstrip("\n")


def wo_verborgen(ordner):
    return "~/pentest" if unter(ordner, HEIM / "pentest") else "~/src/sec"


def tafel_git(t):
    ordner = ordner_hier()
    if t.an and privat(ordner):
        t.info = VERBORGEN
        t.zeile("GIT", "leise", "verborgen", leise(f"Im Stream verborgen (Ordner unter {wo_verborgen(ordner)})"))
        return
    oben = wurzel(ordner)
    t.info = sauber(links_kurz(kurzpfad(oben or ordner), t.breit if t.schmal else 60))
    if not t.schmal:
        t.info = waehle(t.breit, t.info + "     ↑ = fertig, aber noch nicht in main · ↓ = main ist weiter", t.info + "     ↑ = noch nicht in main", t.info)
    if not oben:
        t.zeile("GIT", "leise", "kein", f"Hier ist kein Git-Ordner: {sauber(kurzpfad(ordner))}")
        zeile_liefern(t)
        return
    with ThreadPoolExecutor(8) as pool:
        a_dateien, a_zahlen, a_zweige = (pool.submit(x, oben) for x in (dateien, zahlen, zweige))
        a_stash = pool.submit(git, oben, "stash", "list", "--format=%H")
        a_log = pool.submit(git, oben, "log", "-5", "--format=%h%x00%ct%x00%s")
        basis = hauptzweig(oben)
        liste, wieviel, baeume = a_dateien.result(), a_zahlen.result(), a_zweige.result()
        stash = len((a_stash.result() or "").split())
        log = [z.split("\0", 2) for z in (a_log.result() or "").splitlines()]

        hier = next((b for b in baeume if os.path.realpath(b[0]) == os.path.realpath(oben)), (oben, "", ""))
        if t.an:
            baeume = [b for b in baeume if not privat(b[0])]
        commits = [b[1] for b in baeume if b[1].strip("0")]
        alter = dict(z.split() for z in (git(oben, "log", "--no-walk=unsorted", "--format=%H %ct", *commits, "--") or "").splitlines()) if commits else {}
        baeume.sort(key=lambda b: (b[0] != hier[0], -int(alter.get(b[1], 0))))
        mehr_baeume, baeume = len(baeume), baeume[:5 if t.schmal else 8]
        a_weit = pool.submit(abstaende, oben, basis, [hier[1], *(b[1] for b in baeume)])
        geaendert_je = list(pool.map(lambda b: len(dateien(b[0])), baeume))
        weit = a_weit.result()

    # REPO
    gemeinsam = (git(oben, "rev-parse", "--path-format=absolute", "--git-common-dir") or "").rstrip("\n")
    projekt = Path(gemeinsam).parent.name if gemeinsam.endswith("/.git") else Path(gemeinsam or oben).name
    neu = sum(z in ("??", "A") for z, _ in liste)
    voraus, zurueck = weit.get(hier[1], (0, 0))
    gegen = f"{f('gut', f'↑{voraus}') if voraus else leise('↑0')} {f('fehler', f'↓{zurueck}') if zurueck else leise('↓0')}" if basis else ""
    menge = f("achtung", f"{len(liste) - neu} geändert") if len(liste) > neu else leise("0 geändert")
    name = f("akzent", sauber(hier[2] or "ohne Zweig"), True)
    punkt = leise(" · ")
    tasten = "Enter alles Geänderte zeigen · y Zweig-Name kopieren"
    rest = "d alles Geänderte zeigen · / suchen · Esc zu"
    if t.schmal:
        t.zeile("REPO", "sitzung", "repo", sauber(projekt) + punkt + name, tasten, rest)
        t.zeile("", "sitzung", "repo:2", punkt.join(x for x in (gegen, menge, leise(f"{neu} neu") if neu else "", leise(f"{stash} Stash") if stash else "") if x), tasten, rest)
    else:
        t.zeile("REPO", "sitzung", "repo", passend(
            t.breit - 8,
            sauber(projekt), leise("Zweig ") + name, gegen and gegen + leise(f" gegen {basis}"), menge, leise(f"{neu} neu"),
            leise(f"{stash} Stash") if stash else "", leise("letzter Commit " + vor(int(log[0][1]))) if log else leise("noch kein Commit")), tasten, rest)

    # DATEI: what changed last is on top
    def zeit(pfad):
        try:
            return os.lstat(f"{oben}/{pfad}").st_mtime
        except OSError:
            return 0
    liste = sorted(((zeit(p), z, p) for z, p in liste), key=lambda x: -x[0])
    platz = t.breit - 8 - (3 + 13 if t.schmal else 3 + 7 + 7 + 3 + 12)
    for wann, zeichen, pfad in liste[:12]:
        plus, minus = wieviel.get(pfad, ("", ""))
        if plus == "-":
            zahl = leise("binär")
        else:
            zahl = spalte(f("gut", plus and plus != "0" and f"+{plus}"), 6 if t.schmal else 7, True) + spalte(f("fehler", minus and minus != "0" and f"−{minus}"), 6 if t.schmal else 7, True)
        farbe = {"A": "gut", "D": "fehler", "U": "fehler", "??": "leise"}.get(zeichen, "achtung")
        t.zeile("DATEI", "gut", f"datei:{pfad}", spalte(f(farbe, zeichen), 3) + spalte(links_kurz(sauber(pfad), platz), platz) + zahl
                + ("" if t.schmal else "   " + leise(vor(wann) if wann else "weg")), "Enter Änderung zeigen · y Pfad kopieren", rest)
    if len(liste) > 12:
        t.zeile("DATEI", "gut", "mehr", leise(f"… und {len(liste) - 12} weitere"), "Enter alles Geänderte zeigen", rest)
    if not liste:
        t.zeile("DATEI", "gut", "nichts", leise("nichts geändert"), "", rest)

    # ZWEIG
    b1 = 15 if t.schmal else min(34, max(14, t.breit - 68), max([len(b[2]) for b in baeume] + [12]) + 2)
    b2 = max(12, min(44, t.breit - 8 - 2 - b1 - 46))
    for (pfad, commit, zweig), geaendert in zip(baeume, geaendert_je):
        voraus, zurueck = weit.get(commit, (0, 0))
        da = pfad == hier[0]
        zustand = f("achtung", f"{geaendert} geänd." if t.schmal else f"{geaendert} geändert") if geaendert else leise("sauber")
        pfeile = " ".join(x for x in (f("gut", voraus and f"↑{voraus}"), f("fehler", zurueck and f"↓{zurueck}")) if x)
        wo = kurzpfad(pfad)
        if gemeinsam.endswith("/.git") and pfad.startswith(gemeinsam[:-4]):
            wo = pfad[len(gemeinsam) - 4:]
        text = (f("gut", "●") if da else leise("○")) + " " + spalte(kurz(sauber(zweig), b1 - 1), b1)
        if not t.schmal:
            text += spalte(leise(links_kurz(sauber(wo), b2 - 2)), b2)
        text += spalte(zustand, 9 if t.schmal else 14) + (pfeile if t.schmal else spalte(pfeile, 12) + leise(vor(int(alter.get(commit, 0))) if commit in alter else "") + (leise(" · hier") if da else ""))
        t.zeile("ZWEIG", "teilen", f"zweig:{pfad}", text, "Enter neues Fenster in dem Ordner · y Zweig-Name kopieren", rest)
    if mehr_baeume > len(baeume):
        t.zeile("ZWEIG", "teilen", "zweige", leise(f"… und {mehr_baeume - len(baeume)} weitere"), "Enter alle lesen", rest)

    for nummer, wann, titel in log[:3 if t.schmal else 5]:
        b = t.breit - 8 - len(nummer) - 2 - (0 if t.schmal else 12)
        t.zeile("LOG", "blau", f"log:{nummer}", f("achtung", nummer) + "  " + spalte(kurz(sauber(titel), b - (not t.schmal)), b) + ("" if t.schmal else leise(vor(int(wann)))),
                "Enter Commit zeigen · y Nummer kopieren", rest)
    zeile_liefern(t)


def zeile_liefern(t):
    s = schlange()
    if s:
        text = f"{len(s)} {'wartet' if len(s) == 1 else 'warten'} auf dich" + ("" if t.schmal else leise(":  " + " · ".join(sauber(x) for x in s)))
    else:
        text = leise("nichts wartet")
    t.zeile("LIEFERN", "achtung", "liefern", text, "Enter lesen, was wartet (startet nichts)")


def diff(ordner, *mehr, farbe=True):
    return git(ordner, "diff", "HEAD", "--no-ext-diff", f"--color={'always' if farbe else 'never'}", *mehr) or ""


def neue_datei(ordner, pfad):
    """An untracked file as a diff: git has nothing to compare it with (and then exits 1)."""
    try:
        r = subprocess.run(["git", "-C", ordner, "diff", "--no-index", "--no-ext-diff", "--color=always", "--", "/dev/null", pfad],
                           capture_output=True, timeout=4, stdin=subprocess.DEVNULL)
    except (OSError, subprocess.TimeoutExpired):
        return ""
    return r.stdout.decode("utf-8", "replace")


def stat_deutsch(s):
    """The sum below --stat: git has no German for it."""
    def satz(m):
        return " " + " · ".join(x for x in (f"{m[1]} {'Datei' if m[1] == '1' else 'Dateien'}", m[2] and f"{m[2]} Zeilen neu", m[3] and f"{m[3]} weg") if x)
    return re.sub(r"^ (\d+) files? changed(?:, (\d+) insertions?\(\+\))?(?:, (\d+) deletions?\(-\))?$", satz, s, count=1, flags=re.M)


def text_git(schluessel, ganz):
    """What preview (short) and Enter (all of it) show."""
    ordner = ordner_hier()
    if stream() and privat(ordner):
        return "Im Stream verborgen."
    art, _, wert = schluessel.partition(":")
    oben = wurzel(ordner)
    if art == "liefern":
        return lauf(str(HEIM / ".local/bin/liefern"), "-n") or "In der Liefer-Schlange wartet nichts."
    if art == "datei":
        neu = git(oben, "ls-files", "--error-unmatch", "--", wert) is None and git(oben, "cat-file", "-e", f"HEAD:{wert}") is None
        if neu and os.path.isdir(f"{oben}/{wert}"):
            return "Neuer Ordner:\n" + "\n".join(sorted(os.listdir(f"{oben}/{wert}")))
        aus = neue_datei(oben, wert) if neu else diff(oben, "--", wert)
        if ganz or not aus:
            return aus or "Keine Änderung im Text."
        i = next((i for i, z in enumerate(aus.splitlines()) if sichtbar(z).startswith("@@")), 0)
        return "\n".join(aus.splitlines()[i:])
    if art == "zweig":
        if stream() and privat(wert):
            return "Im Stream verborgen."
        return git(wert, "-c", "color.status=always", "status", "--short", "--branch") or "Der Ordner ist nicht mehr da."
    if art == "zweige":
        return "\n".join(f"{b[2]:<40} {kurzpfad(b[0])}" for b in zweige(oben) if not (stream() and privat(b[0])))
    if art == "log":
        return stat_deutsch(git(oben, "show", "--no-ext-diff", "--color=always", *(["--stat", "--patch"] if ganz else ["--stat", "--format=%an · %s"]), wert, "--") or "")
    if art in ("repo", "alles", "mehr"):
        return (diff(oben) if ganz else stat_deutsch(diff(oben, "--stat"))) or "Nichts geändert."
    return ""


# ── einsatz ──
def pt_sitzung():
    d = {}
    for z in lese(SITZUNG).replace("\r", "").splitlines():
        k, _, v = z.partition("=")
        d[k.strip()] = v.strip()
    return d


def als_netz(s):
    try:
        return ipaddress.ip_network(s, strict=False)
    except ValueError:
        return None


def scope_suche(ziel, name):
    """What scope.md says about the target: (state, line number, line, cells). States: frei, stufe, beide, tabu, name, fehlt, keine."""
    text = lese(SCOPE)
    if not text:
        return "keine", 0, "", []
    z_netz, z_name = als_netz(ziel), ziel.lower().removeprefix("https://").removeprefix("http://").split("/")[0]

    def trifft(feld):
        for w in re.split(r"[\s,;()`„“|]+", feld):
            n = als_netz(w)
            if z_netz and n and z_netz.version == n.version and z_netz.subnet_of(n):
                return True
            if w and not z_netz and w.lower().rstrip(".") == z_name:
                return True
        return False
    abschnitt, treffer = "", {}
    for nr, z in enumerate(text.splitlines(), 1):
        if z.startswith("#"):
            abschnitt = z.lstrip("# ").lower()
            continue
        zellen = [x.strip() for x in z.strip().strip("|").split("|")] if z.startswith("|") else []
        neu = ""
        if abschnitt.startswith("freigegeben") and len(zellen) >= 3:
            if trifft(zellen[1]):
                neu = "frei"
            elif name and zellen[0].lower() == name.lower():
                neu = "name"
        elif abschnitt.startswith("automatisch") and len(zellen) >= 6 and trifft(zellen[1]):
            neu = "tabu" if "MISA" in zellen[5].upper() else "stufe"
        elif abschnitt.startswith("tabu") and zellen and not zellen[0].lower().startswith("jeder host") and trifft(zellen[0]):
            neu = "tabu"
        elif abschnitt.startswith("kritische"):
            m = re.match(r"- `([^`]+)`", z)
            if m and (fnmatch.fnmatch(z_name, m[1].lower()) or trifft(m[1])):
                neu = "sperre"
        elif abschnitt.startswith("misa") and (m := re.match(r"- (\? )?(\S+) #", z)) and trifft(m[2]) and "geklärt" not in z:
            neu = "offen" if m[1] else "tabu"
        if neu:
            treffer.setdefault(neu, (nr, z, zellen))
    if "sperre" in treffer:
        return "tabu", *treffer["sperre"]
    if "frei" in treffer and ("tabu" in treffer or "offen" in treffer):
        return "beide", *treffer["frei"]
    for zustand in ("tabu", "offen", "frei", "stufe", "name"):
        if zustand in treffer:
            return zustand, *treffer[zustand]
    return "fehlt", 0, "", []


def tunnel(name):
    return bool(re.match(r"(tun|tap|wg|ppp)", name))


def adressen():
    """[(interface, IPv4)]: tunnels first; without loopback and the bridges of containers and guests."""
    try:
        daten = json.loads(lauf("ip", "-4", "-j", "addr") or "[]")
    except ValueError:
        daten = []
    aus = [(d.get("ifname", ""), a["local"]) for d in daten for a in d.get("addr_info", []) if a.get("local")]
    aus = [x for x in aus if not re.match(r"(lo$|docker|br-|veth|virbr|podman|cni)", x[0])]
    return sorted(aus, key=lambda x: (not tunnel(x[0]), x[0].startswith("tailscale")))


def prozess(pid):
    """argv, folder, start time, parent and CPU ticks of a process; parts that may not be read stay empty."""
    d = {"pid": pid, "argv": [], "ordner": "", "start": 0.0, "eltern": 0, "takte": 0, "name": ""}
    try:
        stat = (PROC / str(pid) / "stat").read_text("utf-8", "replace")
    except OSError:
        return d
    d["name"] = stat[stat.find("(") + 1:stat.rfind(")")]
    teile = stat[stat.rfind(")") + 2:].split()
    d["eltern"], d["takte"] = int(teile[1]), int(teile[11]) + int(teile[12])
    d["start"] = boot() + int(teile[19]) / os.sysconf("SC_CLK_TCK")
    d["argv"] = [x for x in lese(PROC / str(pid) / "cmdline").split("\0") if x]
    try:
        d["ordner"] = os.readlink(PROC / str(pid) / "cwd").removesuffix(" (deleted)")
    except OSError:
        pass
    if d["argv"]:  # the name of a wrapped or renamed program is the one it was called by
        d["name"] = Path(d["argv"][0].split(" ")[0]).name or d["name"]
    d["name"] = re.sub(r"^\.(.+?)-wrap(p(ed?)?)?_*$", r"\1", d["name"])
    return d


def boot():
    m = re.search(r"^btime (\d+)", lese(PROC / "stat"), re.M)
    return int(m[1]) if m else 0


def lauscher():
    """[(port, address, process or None)] of the TCP ports that listen; one row per port and program."""
    aus = {}
    for z in (lauf("ss", "-Htlnp") or "").splitlines():
        t = z.split()
        if len(t) < 5:
            continue
        adresse, _, port = t[3].rpartition(":")
        adresse = adresse.strip("[]").split("%")[0].strip("[]")
        alle = adresse in ("*", "0.0.0.0", "::", "")
        m = re.search(r"pid=(\d+)", z)
        k = (int(port), int(m[1]) if m else 0)
        if k not in aus or alle or (":" in aus[k] and ":" not in adresse):
            aus[k] = "0.0.0.0" if alle else aus.get(k) if aus.get(k) == "0.0.0.0" else adresse
    return [(port, a, prozess(pid) if pid else None) for (port, pid), a in sorted(aus.items())]


HORCHER = re.compile(r"(nc|ncat|netcat|socat|pwncat|penelope|msfconsole|chisel|ligolo|sliver|responder|rlwrap)", re.I)


def befehl(p, n=60):
    return sauber(kurz(" ".join([p["name"], *p["argv"][1:]]), n))


def eigene_horcher():
    aus = []
    for port, _, p in lauscher():
        datei = bool(p) and "http.server" in p["argv"]
        if p and (datei or HORCHER.match(p["name"]) or (p["ordner"] and privat(p["ordner"]))):
            aus.append((datei, port, p))
    return [(port, p) for datei, port, p in sorted(aus, key=lambda x: x[:2])]  # shells before file servers


def einsatz_ordner(name):
    hier = ordner_hier()
    sec = HEIM / "src/sec"
    for basis in (HEIM / "pentest", sec / "engagements"):
        if unter(hier, basis):
            rest = os.path.relpath(os.path.realpath(hier), os.path.realpath(basis)).split("/")[0]
            if rest not in (".", ".."):
                return str(basis / rest)
    if unter(hier, sec / "live"):
        return ""
    if name and "/" not in name and name not in (".", "..") and (sec / "engagements" / name).is_dir():
        return str(sec / "engagements" / name)
    try:
        alle = [p for p in (HEIM / "pentest").iterdir() if p.is_dir() and not p.name.startswith(".")]
    except OSError:
        return ""
    return str(max(alle, key=lambda p: p.stat().st_mtime)) if alle else ""


def alter_datei(p):
    try:
        return os.stat(p).st_mtime
    except OSError:
        return 0


def einsatz_daten():
    s = pt_sitzung()
    netz = adressen()
    horcht = eigene_horcher()
    ordner = einsatz_ordner(s.get("engagement", ""))
    try:
        hosts = sorted(p.name for p in Path(ordner, "hosts").iterdir() if p.is_dir()) if ordner else []
    except OSError:
        hosts = []
    lport = next((str(port) for port, p in horcht if "http.server" not in p["argv"]), "") or s.get("lport") or "4444"
    lhost = netz[0][1] if netz else ""
    var = " ".join(["export"] + [f"{k}={shlex.quote(v)}" for k, v in (("RHOST", s.get("target", "")), ("LHOST", lhost), ("LPORT", lport)) if v])
    return {"s": s, "netz": netz, "horcht": horcht, "ordner": ordner, "hosts": hosts, "var": var}


def tunnel_seit(name):
    """Start of the VPN program: the interface itself does not say since when it is up."""
    for p in PROC.iterdir():
        if p.name.isdigit() and lese(p / "comm").strip() in ("openvpn", ".openvpn-wrapped"):
            return prozess(int(p.name))["start"] if name.startswith("tun") else 0
    return 0


TESTS = ["Scan", "Ports", "Web", "Login", "Exploit", "Payload", "Brute", "Phishing", "DoS"]
INHALT = ["discovery", "enum", "exploit", "privesc", "loot", "proofs", "belege"]
WAS = {"wl": "dein WLAN", "en": "dein Kabel", "et": "dein Kabel", "ta": "dein Tailnet"}


def tafel_einsatz(t):
    d = einsatz_daten()
    s, an, zu = d["s"], t.an, (lambda x: VERBORGEN if t.an else sauber(x))
    ziel, name = s.get("target", ""), s.get("engagement", "")
    t.info = waehle(t.breit, "Einsatz = der Test, an dem du gerade arbeitest. Hier wird nichts gestartet und nichts gesendet: nur ansehen und kopieren.",
                    "Einsatz = der Test, an dem du arbeitest. Hier nur ansehen und kopieren.", "Einsatz = der Test, an dem du arbeitest")
    voll = t.breit - 8
    rest = "/ suchen · Esc zu"

    def zeile(wort, farbe, k, text, wert="", tasten="", hinweis=""):
        if an:
            tasten = "y kopieren, ohne den Wert zu zeigen" if wert else ""
            hinweis = "Im Stream öffnet Enter nichts"
        elif wert:
            tasten = " · ".join(x for x in (tasten, f"y kopiert {sauber(kurz(wert, t.breit - 14 - (21 if t.schmal and tasten else len(tasten))))}") if x)
        t.zeile(wort, farbe, k, text, tasten, rest, hinweis)

    # ZIEL and SCOPE
    if ziel:
        wer = name if name and name != ziel else ""
        if t.schmal:
            text = " · ".join(x for x in (zu(wer) if wer else "", f("akzent", zu(ziel), True)) if x)
        else:
            gesetzt = "gesetzt " + vor(alter_datei(SITZUNG))
            text = spalte(zu(kurz(wer, 15)), 16) + spalte(f("akzent", zu(ziel), True), 18) + leise(passend(voll - 34, gesetzt, "aus ~/src/sec/.pentest-session"))
        zeile("ZIEL", "akzent", "ziel", text, ziel)
        zustand, _, _, zellen = scope_suche(ziel, name)
        grund, zeitraum, tests = (zellen + [""] * 5)[2:5]
        if zustand == "frei":
            # reason and tests are free text that may name the target or the customer: the stream gets only the known words of it
            text = f("gut", "✓ steht in scope.md" if not t.schmal else "✓") + " " + leise("erlaubt: ") + ("" if tests else "–")
            platz = t.breit - 8 - len(sichtbar(text))
            erlaubt = ", ".join(w for w in TESTS if re.search(rf"\b{w}", tests, re.I)) or "steht in scope.md" if an else tests
            if t.schmal or an:
                text += sauber(kurz(erlaubt, platz))
            else:
                erlaubt, zeitraum = kurz(erlaubt, platz // 2), kurz(zeitraum, 20)
                text += sauber(erlaubt) + leise(" · Grund: ") + sauber(kurz(grund, platz - len(erlaubt) - len(zeitraum) - 13)) + leise(f" · {sauber(zeitraum)}")
        else:
            text = {
                "stufe": lambda: f("gut", "✓ automatisch aufgenommen") + leise(f" · Stufe {sauber(zellen[5])}"),
                "beide": lambda: f("achtung", "▲ steht bei Freigegeben und bei Tabu" + ("" if t.schmal else waehle(voll - 37, ": die Zeilen lesen, bevor du etwas sendest", ": erst lesen, dann senden"))),
                "offen": lambda: f("achtung", "▲ Besitzer offen" + ("" if t.schmal else ", höchstens Stufe A (erkennen, Ports, nur lesen)")),
                "tabu": lambda: f("fehler", "✗ Tabu: nichts senden", True),
                "name": lambda: f("fehler", "✗ " + ("diese Adresse fehlt" if t.schmal else "der Name steht in scope.md, diese Adresse nicht: nichts senden"), True),
                "fehlt": lambda: f("fehler", "✗ steht nicht in scope.md: nichts senden", True),
                "keine": lambda: f("fehler", "✗ scope.md nicht gefunden: nichts senden", True),
            }[zustand]()
        zeile("SCOPE", "gut", "scope", text, tasten="Enter die Zeile lesen")
    else:
        zeile("ZIEL", "akzent", "ziel", leise("keins gesetzt" + ("" if t.schmal else " · setzen mit: pt target <Adresse> (in ~/src/sec)")))
        zeile("SCOPE", "leise", "scope", leise("erst ein Ziel setzen"), tasten="Enter scope.md lesen")

    # own side
    def schnittstelle(n):
        return n if not an or re.fullmatch(r"(tun|tap|wg|ppp|wlan|eth|tailscale)\d+|(wl|en)[a-z0-9]+", n) else VERBORGEN
    vpn = [x for x in d["netz"] if tunnel(x[0])]
    for n, a in vpn:
        seit = tunnel_seit(n)
        if t.schmal:
            text = f("gut", "●") + f" {schnittstelle(n)} {zu(a)}" + leise(f" {dauer(JETZT - seit)}" if seit else "")
        else:
            text = f("gut", "●") + " " + spalte(schnittstelle(n), 14) + spalte(zu(a), 18) + leise(f"verbunden seit {dauer(JETZT - seit)}" if seit else "verbunden")
        zeile("VPN", "teilen", f"vpn:{'' if an else n}", text, a)
    if not vpn:
        zeile("VPN", "teilen", "vpn", leise("○ kein VPN"))
    for i, (n, a) in enumerate(d["netz"]):
        was = "die Adresse, an die eine Shell vom Ziel zurückkommt" if tunnel(n) else WAS.get(n[:2], "")
        text = f"{spalte(schnittstelle(n), 11)} {zu(a)}" if t.schmal else "  " + spalte(schnittstelle(n), 14) + spalte(zu(a), 18) + leise(waehle(voll - 34, was, "für die Shell vom Ziel" if tunnel(n) else ""))
        zeile("LHOST", "blau", f"lhost:{i}", text, a)
    if an and d["horcht"]:
        n = len(d["horcht"])
        zeile("HORCHT", "achtung", "horcht", f"{n} {'Port' if n == 1 else 'Ports'} offen" + leise(", verborgen" if t.schmal else ", im Stream verborgen"))
    elif not d["horcht"]:
        zeile("HORCHT", "achtung", "horcht", leise("nichts" if t.schmal else "kein Listener und kein Datei-Server offen"))
    else:
        for port, p in d["horcht"]:
            seit = dauer(JETZT - p["start"])
            wo = sauber(kurzpfad(p["ordner"]))
            b = max(20, min(36, voll - 50))
            text = f":{port:<5} {sauber(p['name'])} " + leise(seit) if t.schmal else f"  {spalte(f':{port}', 14)}{spalte(befehl(p, b - 2), b)}" + leise(f"seit {seit} · {links_kurz(wo, max(8, voll - 16 - b - 8 - len(seit)))}")
            zeile("HORCHT", "achtung", f"horcht:{port}", text, str(port))

    # folder: numbers and names, never what is in a file
    if d["ordner"]:
        o = d["ordner"]
        hat = [x for x in ("STATE.md", "scope.md") if alter_datei(f"{o}/{x}")]
        text = zu(kurzpfad(o)) if t.schmal else spalte(zu(kurzpfad(o)), 34) + leise(" · ".join(f"{x} da" for x in hat))
        zeile("ORDNER", "sitzung", "ordner", text, o, "Enter neues Fenster dort")
        if "STATE.md" in hat:
            zeile("STATE", "sitzung", "state", leise("STATE.md geändert " + vor(alter_datei(f"{o}/STATE.md"))), tasten="Enter lesen")
        teile = [(x, sum(len(namen) for _, _, namen in os.walk(f"{o}/{x}"))) for x in INHALT if os.path.isdir(f"{o}/{x}")]
        stuecke = [leise(x + " ") + str(n) for x, n in teile]
        for i in range(0, len(stuecke), 3 if t.schmal else 7):
            text = leise(" · ").join(stuecke[i:i + (3 if t.schmal else 7)])
            zeile("INHALT" if not i else "", "sitzung", f"inhalt:{i}", text if t.schmal else waehle(voll, text + leise("     (Zahl der Dateien, kein Inhalt)"), text))
        if d["hosts"]:
            n = len(d["hosts"])
            text = leise(f"{n} Ordner") + (leise("" if t.schmal else ", Namen im Stream verborgen") if an else leise(": ") + sauber(" · ".join(d["hosts"])))
            zeile("HOSTS", "sitzung", "hosts", text, " ".join(d["hosts"]))
    zeile("VAR", "leise", "var", leise("verborgen · y kopiert " + ("trotzdem" if t.schmal else "die Zeile trotzdem, ohne sie zu zeigen")) if an else leise("export ") + sauber(d["var"][7:]), d["var"])


ERKLAERT = {
    "ziel": "ZIEL = der Rechner, den du testest. Er steht in ~/src/sec/.pentest-session, `pt target` setzt ihn.",
    "scope": "SCOPE = steht das Ziel in deiner Liste ~/src/scope.md? Nur dann darfst du etwas hinschicken.",
    "vpn": "VPN = der Tunnel ins Netz vom Ziel. Ohne ihn erreichst du ein Labor-Ziel nicht.",
    "lhost": "LHOST = deine eigene Adresse. Ein Ziel hinter dem VPN erreicht dich nur über den Tunnel, darum steht er oben.",
    "horcht": "HORCHT = deine eigenen Programme, die auf eine Verbindung warten: Listener für Shells und Datei-Server.",
    "ordner": "ORDNER = der Einsatz-Ordner: der vom aktiven Teil, sonst der vom Ziel, sonst der zuletzt geänderte unter ~/pentest.",
    "state": "STATE.md = der Stand vom Einsatz: was gefunden ist und was als Nächstes kommt.",
    "inhalt": "INHALT = wie viele Dateien in den Unterordnern liegen. Gelesen wird keine.",
    "hosts": "HOSTS = die Ordner unter hosts/, je Rechner einer. y kopiert alle Namen.",
    "var": "VAR = fertige Zeile für die Shell: RHOST ist das Ziel, LHOST bist du, LPORT ist dein Port.",
}


def text_einsatz(schluessel, ganz):
    art = schluessel.partition(":")[0]
    if stream():
        return f("achtung", "Im Stream verborgen: Ziel, alle Adressen, offene Ports, Ordner- und Host-Namen, die VAR-Zeile.") + "\n" + leise("Sichtbar bleiben nur Zahlen und ob das Ziel freigegeben ist.")
    s = pt_sitzung()
    nr, zeile = scope_suche(s["target"], s.get("engagement", ""))[1:3] if s.get("target") else (0, "")
    if ganz:
        return lese(Path(einsatz_ordner(s.get("engagement", ""))) / "STATE.md") if art == "state" else ""
    aus = leise(ERKLAERT.get(art, ""))
    if zeile:
        aus += "\n" + leise(f"── Zeile {nr} aus ~/src/scope.md ──") + "\n" + sauber(re.sub(r" {2,}", " ", zeile))
    return aus


# ── rechner ──
def container(programm):
    """None: not installed; False: does not answer; else [(name, status, ports, image, folder)]."""
    if not shutil.which(programm):
        return None
    ordner = '{{.Label "com.docker.compose.project.working_dir"}}'
    r = lauf(programm, "ps", "--format", "{{.Names}}\t{{.Status}}\t{{.Ports}}\t{{.Image}}\t" + ordner)
    return False if r is None else [(z.split("\t") + [""] * 5)[:5] for z in r.splitlines() if z.strip()]


def kaputt(wo):
    r = lauf("systemctl", *wo, "--failed", "--no-legend", "--plain")
    if r is None:
        return None
    aus = []
    for z in r.splitlines():
        if z.split():
            name = z.split()[0]
            aus.append((name, (lauf("systemctl", *wo, "show", "--value", "-p", "InactiveEnterTimestamp", "--", name) or "").strip()))
    return aus


def baue():
    """The nix builds that run, with the tmux session they were started in."""
    alle = {int(p.name): prozess(int(p.name)) for p in PROC.iterdir() if p.name.isdigit()}
    teile = {int(p): s for p, _, s in (z.partition(" ") for z in tmux("list-panes", "-a", "-F", "#{pane_pid} #{session_name}").splitlines()) if p.isdigit()}
    aus = []
    for p in alle.values():
        a = p["argv"]
        if not a or not (p["name"] in ("nixos-rebuild", "nix-build") or (p["name"] == "nix" and {"build", "flake"} & set(a[1:4]))):
            continue
        e, sitzung = p["pid"], ""
        for _ in range(40):
            if e in teile:
                sitzung = teile[e]
                break
            e = alle[e]["eltern"] if e in alle else 0
        if alle.get(p["eltern"], {}).get("name") not in ("nixos-rebuild", "nix-build"):  # its own helper is the same build
            aus.append((p, sitzung))
    return aus


def last(pause=0.25):
    """The three programs with the most CPU (now, 100 % = one core) and the most memory."""
    def alle():
        return {int(p.name): prozess(int(p.name)) for p in PROC.iterdir() if p.name.isdigit()}
    a, t0 = alle(), time.monotonic()
    time.sleep(pause)
    b, t = alle(), time.monotonic() - t0
    cpu, ram = {}, {}
    seite, takt = os.sysconf("SC_PAGE_SIZE"), os.sysconf("SC_CLK_TCK")
    for pid, p in b.items():
        if stream() and p["ordner"] and privat(p["ordner"]):
            continue
        if pid in a and pid != os.getpid():
            cpu[p["name"]] = cpu.get(p["name"], 0) + (p["takte"] - a[pid]["takte"]) / takt / t * 100
        rss = lese(PROC / str(pid) / "statm").split()
        ram[p["name"]] = ram.get(p["name"], 0) + (int(rss[1]) * seite if len(rss) > 1 else 0)

    def drei(d):
        return sorted(d.items(), key=lambda x: -x[1])[:3]
    return [(n, f"{w:.0f} %") for n, w in drei(cpu)], [(n, f"{w / 1e9:.1f} G".replace(".", ",")) for n, w in drei(ram)]


def tafel_rechner(t):
    with ThreadPoolExecutor(8) as pool:
        a = {"ports": pool.submit(lauscher), "bau": pool.submit(baue), "docker": pool.submit(container, "docker"), "podman": pool.submit(container, "podman"),
             "eigen": pool.submit(kaputt, ["--user"]), "system": pool.submit(kaputt, []), "last": pool.submit(last)}
        d = {k: v.result() for k, v in a.items()}
    t.info = waehle(t.breit, "PORT = ein Programm wartet dort auf Verbindungen · 0.0.0.0 = auf allen Adressen, nicht nur für diesen Laptop",
                    "PORT = ein Programm wartet dort · 0.0.0.0 = auf allen Adressen", "Was auf dem Laptop läuft und horcht")
    voll = t.breit - 8
    b_adresse, b_name = (22, 28) if voll >= 118 else (17, 24)
    b_wo = max(10, min(44, voll - 10 - b_adresse - b_name - (16 if voll >= 77 else 0)))
    rest = "/ suchen · Esc zu"

    def zeigbar(ordner):
        return not t.an or bool(ordner and not privat(ordner))
    von_wem = {}  # port → container
    for programm in ("docker", "podman"):
        for name, _, ports, _, ordner in d[programm] or []:
            for port in re.findall(r":(\d+)->", ports):
                von_wem[int(port)] = (name, ordner)

    versteckt = 0
    for port, adresse, p in sorted(d["ports"], key=lambda x: (x[2] is None and x[0] not in von_wem, x[0])):
        name, ordner = p["name"] if p else "", p["ordner"] if p else ""
        if port in von_wem:
            name, wo, ordner = "Container", "→ " + sauber(von_wem[port][0]), von_wem[port][1]
        elif p and any(x.startswith("--remote-debugging-port") for x in p["argv"]):
            wo = "DevTools vom Browser"
        else:
            wo = sauber(kurzpfad(ordner)) if ordner else "gehört dem System"
        if not zeigbar(ordner):
            versteckt += 1
            continue
        offen = adresse == "0.0.0.0"
        if t.schmal:
            text = f":{port:<6}{sauber(name or 'System')} " + (f("achtung", adresse) + " " if offen else "")
            text += leise(links_kurz(wo if name else "", max(8, voll - len(sichtbar(text)))))
        else:
            seit = leise(f"seit {dauer(JETZT - p['start'])}") if p and voll >= 77 else ""
            text = f"  {spalte(f':{port}', 8)}{spalte(f('achtung', adresse) if offen else leise(kurz(adresse, b_adresse - 2)), b_adresse)}" + spalte(kurz(sauber(name or "–"), b_name - 10) + leise(f" ({p['pid']})" if p else ""), b_name) + spalte(leise(links_kurz(wo, b_wo - 2)), b_wo) + seit
        t.zeile("PORT", "blau", f"port:{port}:{p['pid'] if p else 0}", text, ("Enter neues Fenster im Ordner · " if ordner and p else "") + "y Port-Nummer kopieren", rest)
    if versteckt:
        t.zeile("PORT", "blau", "versteckt", f("achtung", f"{versteckt} {'weiterer' if versteckt == 1 else 'weitere'} verborgen") + ("" if t.schmal else leise(" (Ordner unter ~/pentest oder ~/src/sec, oder unbekannt)")), "", rest)
    if not d["ports"]:
        t.zeile("PORT", "blau", "keiner", leise("nichts horcht"), "", rest)

    versteckt = 0
    b_bau = max(24, min(60, voll - 34))
    for p, sitzung in d["bau"]:
        if not zeigbar(p["ordner"]):
            versteckt += 1
            continue
        lang = dauer(JETZT - p["start"])
        if t.an:  # its words may name a target wherever it was started
            p, sitzung = {**p, "argv": p["argv"][:1]}, ""
        text = f("gut", "●") + " " + (kurz(befehl(p, 200), t.breit - 26) + leise(f" {lang}") if t.schmal else spalte(befehl(p, b_bau - 2), b_bau) + leise(passend(voll - 2 - b_bau, f"läuft {lang}", f"pid {p['pid']}", f"gestartet in {sauber(sitzung)}" if sitzung else "")))
        t.zeile("BAU", "akzent", f"bau:{p['pid']}", text, ("Enter zur Sitzung springen · " if sitzung else "") + "y Programm-Nummer kopieren", rest)
    if versteckt:
        t.zeile("BAU", "akzent", "versteckt:bau", f("achtung", f"{versteckt} verborgen"), "", rest)
    elif not d["bau"]:
        t.zeile("BAU", "akzent", "bau:0", leise("○ kein Bau läuft"), "", rest)

    for programm in ("docker", "podman"):
        liste = d[programm]
        wort = programm.upper()
        if liste is None:
            continue
        if liste is False:
            t.zeile(wort, "teilen", programm, leise("nicht erreichbar"), "", rest)
            continue
        versteckt = 0
        for name, status, ports, _, ordner in liste:
            if not zeigbar(ordner):
                versteckt += 1
                continue
            wege = " · ".join(dict.fromkeys(f"{x} → {y}" for x, y in re.findall(r"([\d.]+:\d+)->(\d+)", ports)))
            text = f("gut", "●") + " " + (sauber(name) + leise(" " + sauber(status)) if t.schmal else spalte(kurz(sauber(name), 20), 22) + spalte(leise(sauber(status)), 26) + leise(wege))
            t.zeile(wort, "teilen", f"{programm}:{name}", text, "y Namen kopieren", rest)
        if versteckt:
            t.zeile(wort, "teilen", f"versteckt:{programm}", f("achtung", f"{versteckt} verborgen") + ("" if t.schmal else leise(" (Ordner unter ~/pentest oder ~/src/sec, oder unbekannt)")), "", rest)
        elif not liste:
            t.zeile(wort, "teilen", programm, leise("○ keiner läuft" if t.schmal else "○ kein Container läuft"), "", rest)

    b_dienst = max(20, min(42, voll - 38 - (16 if voll >= 76 else 0)))
    for wo, titel in (("eigen", "deine Dienste"), ("system", "System")):
        if d[wo] is None:
            t.zeile("DIENST", "gut", f"dienst:{wo}", leise(f"{titel}: nicht erreichbar"), "", rest)
        elif not d[wo]:
            t.zeile("DIENST", "gut", f"dienst:{wo}", f("gut", "✓") + " " + (f"{titel}: 0 kaputt" if t.schmal else spalte(titel, 22) + leise("0 fehlgeschlagen")), "", rest)
        for name, seit in d[wo] or []:
            uhr = " ".join(seit.split()[1:3])[:16]
            text = f("fehler", "✗") + " " + (sauber(name) + leise(f" {uhr[11:]}") if t.schmal else spalte(kurz(sauber(name), b_dienst - 2), b_dienst) + (spalte(leise(titel), 16) if voll >= 76 else "") + f("fehler", "fehlgeschlagen") + leise(f" seit {uhr}" if uhr else ""))
            t.zeile("DIENST", "fehler", f"dienst:{wo}:{name}", text, "Enter Protokoll lesen · y Namen kopieren", rest)

    for viele in (3, 2, 1):
        cpu, ram = (" · ".join(f"{sauber(n)} {w}" for n, w in x[:viele]) for x in d["last"])
        if len(cpu) + len(ram) + 16 <= voll:
            break
    if t.schmal:
        cpu, ram = (" · ".join(f"{kurz(sauber(n), 9)} {w}" for n, w in x[:2]) for x in d["last"])
        t.zeile("LAST", "sitzung", "last", cpu, "", rest)
        t.zeile("", "sitzung", "last:ram", ram, "", rest)
    else:
        t.zeile("LAST", "sitzung", "last", leise("CPU: ") + cpu + leise("      RAM: ") + ram, "", rest, "100 % CPU = ein Kern")


def text_rechner(schluessel, ganz):
    art, _, wert = schluessel.partition(":")
    if art == "dienst" and ":" in wert:
        wo, _, name = wert.partition(":")
        wahl = ["--user"] if wo == "eigen" else []
        kopf = "" if ganz else leise(f"── journalctl {' '.join(wahl + ['-u', sauber(name)])}, die letzten Zeilen ──") + "\n"
        return kopf + (lauf("journalctl", *wahl, "-u", name, "-n", "60" if ganz else "8", "--no-pager", "-q") or "Kein Protokoll lesbar.")
    if art in ("port", "bau") and wert.split(":")[-1].isdigit():
        p = prozess(int(wert.split(":")[-1]))
        if not p["argv"]:
            return leise("Das Programm gehört dem System oder ist schon zu Ende.") if wert != "0" else ""
        if stream() and (not p["ordner"] or privat(p["ordner"])):
            return "Im Stream verborgen."
        zeile = sauber(p["name"]) + leise(" · die ganze Zeile ist im Stream verborgen") if stream() else sauber(" ".join(p["argv"]))
        if not ganz:  # the preview is small: without the long folder in the store
            zeile = re.sub(r"/nix/store/[^/ ]+/(?:s?bin/)?", "", zeile)
        return zeile + "\n" + leise(f"Ordner {sauber(kurzpfad(p['ordner'])) or '–'} · pid {p['pid']}")
    if art in ("docker", "podman") and wert:
        for name, status, ports, bild, ordner in container(art) or []:
            if name == wert and not (stream() and (not ordner or privat(ordner))):
                return f"Abbild {sauber(bild)}\n" + leise(f"{sauber(status)} · {sauber(ports) or 'kein Port nach außen'}")
    return ""


# ── what the keys do ──
def wert_von(menue, schluessel):
    """What y copies."""
    art, _, wert = schluessel.partition(":")
    if menue == "einsatz":
        d = einsatz_daten()
        if art == "vpn":
            return next((a for n, a in d["netz"] if tunnel(n) and wert in ("", n)), "")
        if art == "lhost":
            return d["netz"][int(wert)][1] if wert.isdigit() and int(wert) < len(d["netz"]) else ""
        return {"ziel": d["s"].get("target", ""), "horcht": wert, "ordner": d["ordner"], "hosts": " ".join(d["hosts"]), "var": d["var"]}.get(art, "")
    if menue == "git":
        oben = wurzel(ordner_hier())
        if art == "datei":
            return f"{oben}/{wert}"
        if art == "zweig":
            return next((b[2] for b in zweige(oben) if b[0] == wert), "")
        return {"repo": (git(oben, "branch", "--show-current") or "").strip(), "log": wert}.get(art, "") if oben else ""
    return {"port": wert.split(":")[0], "bau": wert if wert != "0" else "", "docker": wert, "podman": wert, "dienst": wert.partition(":")[2]}.get(art, "")


def kopieren(menue, schluessel):
    wert = wert_von(menue, schluessel)
    if not wert:
        return "Hier gibt es nichts zu kopieren."
    # tmux hands it to the terminal (OSC 52): also right over SSH, where wl-copy would have no desktop. wl-copy stays in the
    # background and must not hold the pipe of fzf.
    befehl_ = ["tmux", "load-buffer", "-w", "-"] if os.environ.get("TMUX") else ["wl-copy"]
    try:
        r = subprocess.run(befehl_, input=wert.encode(errors="surrogateescape"), stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL).returncode
    except OSError:
        r = 1
    if r:
        return "Kopieren ging nicht."
    zeigen = not stream() or (menue == "git" and not privat(ordner_hier()))
    return "\1Kopiert\2" + (f": {sauber(kurz(wert, 100))}" if zeigen else ", ohne den Wert zu zeigen")


def enter(menue, schluessel):
    """The fzf action for Enter on this row: read in the pager and come back, or go somewhere and close."""
    art, _, wert = schluessel.partition(":")
    lesen, los = f"execute({SELBST} _lesen {menue} {{1}})", f"become({SELBST} _los {menue} {{1}})"
    if menue == "git":
        return los if art == "zweig" else lesen if art in ("repo", "datei", "mehr", "zweige", "log", "liefern") else ""
    if menue == "einsatz":
        if stream():
            return ""
        return los if art == "ordner" else lesen if art in ("scope", "state") else ""
    if art == "dienst" and ":" in wert:
        return lesen
    if art == "bau" and wert != "0":
        return los
    return los if art == "port" and prozess(int(wert.split(":")[1]))["ordner"] else ""


def blaettern(*mehr, **k):
    """The pager with its keys in words, as in arbeit."""
    unten = "q zurück · Leertaste weiter" + ("" if breite() < 60 else " · b zurückblättern · / suchen")
    subprocess.run(["less", "-R", f"-Ps{unten}", *mehr], env={**os.environ, "LESS": ""}, **k)


def lesen(menue, schluessel):
    if menue == "einsatz" and schluessel == "scope" and not stream():
        s = pt_sitzung()
        nr = scope_suche(s.get("target", ""), s.get("engagement", ""))[1] if s.get("target") else 0
        blaettern("-S", f"+{nr or 1}", str(SCOPE))
        return
    text = {"git": text_git, "einsatz": text_einsatz, "rechner": text_rechner}[menue](schluessel, True)
    blaettern(input=(text or "Hier steht nichts.").encode(errors="surrogateescape"))


def los(menue, schluessel):
    art, _, wert = schluessel.partition(":")
    if menue == "rechner" and art == "bau":
        sitzung = next((s for p, s in baue() if str(p["pid"]) == wert), "")
        if sitzung:
            schirme = tmux("list-clients", "-t", hier(), "-F", "#{client_activity} #{client_name}").splitlines() if hier() else []
            tmux("switch-client", *(["-c", max(schirme).partition(" ")[2]] if schirme else []), "-t", f"={sitzung}")
        return
    if menue == "einsatz":
        ziel = einsatz_ordner(pt_sitzung().get("engagement", ""))
    else:
        ziel = wert if menue == "git" else prozess(int(wert.split(":")[1]))["ordner"]
    if ziel and os.path.isdir(ziel):
        if os.environ.get("TMUX"):
            tmux("new-window", "-t", f"{hier()}:", "-c", ziel.replace("#", "##"))  # -c is a tmux format
        else:  # started from `los`: a shell there, in this window
            os.chdir(ziel)
            os.execvp(os.environ.get("SHELL") or "sh", [os.environ.get("SHELL") or "sh"])


def zeilen(menue, breit):
    t = Tafel(menue, breit)
    {"git": tafel_git, "einsatz": tafel_einsatz, "rechner": tafel_rechner}[menue](t)
    return t.fertig().encode(errors="replace").decode()


def breite():
    if os.environ.get("FZF_COLUMNS", "").isdigit():
        return int(os.environ["FZF_COLUMNS"]) - 1
    for i in (0, 1, 2):
        try:
            return os.get_terminal_size(i).columns - 1
        except OSError:
            pass
    return 97


def nachladen(menue, datei):
    """Every few seconds: an fzf action when the rows have changed, else nothing, so the menu stands still."""
    if not os.path.exists(datei):
        return ""
    # not under the search, unless a stream has started: then the values go at once
    if os.environ.get("FZF_INPUT_STATE", "hidden") != "hidden" and not (stream() and " STREAM" not in lese(datei)):
        return ""
    neu = zeilen(menue, breite())
    if neu == lese(datei):
        return ""
    with open(f"{datei}.neu", "w", encoding="utf-8") as h:
        h.write(neu)
    os.replace(f"{datei}.neu", datei)
    return f"reload-sync(cat {shlex.quote(datei)})+refresh-preview"


def oeffnen(menue):
    signal.signal(signal.SIGHUP, lambda *_: sys.exit(1))  # the terminal closes: take the list file along
    farben = []
    for teil, option in (("fg+", "akzent"), ("bg+", "flaeche"), ("header", "leise"), ("footer", "leise"), ("pointer", "akzent"), ("prompt", "akzent"), ("hl", "akzent"), ("hl+", "akzent")):
        w = tmux("show-options", "-gqv", f"@{option}")
        if re.fullmatch(r"#[0-9a-fA-F]{6}|[a-z]+", w):
            farben += ["--color", f"{teil}:{w}"]
    fuss_farbe = r"sed 's/\x01/\x1b[1;" + FARBEN["text"] + r"m/g; s/\x02/\x1b[0m/g; s/\x1e/\n/g'"
    breit = breite()
    hoch = next((os.get_terminal_size(i).lines for i in (0, 1, 2) if os.isatty(i)), 30)
    zeilen_unten = 3 if breit < 70 else 4 if hoch < 22 else 7
    griff, handle = tempfile.mkstemp(prefix="tafel.", dir=os.environ.get("XDG_RUNTIME_DIR") or None)[::-1]
    tasten = "/,y" + (",d" if menue == "git" else "")
    zeige = f"transform-footer:if [ \"$FZF_INPUT_STATE\" = hidden ]; then printf %s \"$FZF_CURRENT_ITEM\" | cut -f3 | {fuss_farbe}; else echo 'Enter öffnen · Esc zurück zur Liste'; fi"
    bind = [
        f"enter:transform:{SELBST} _enter {menue} {{1}}", "double-click:trigger(enter)",
        f"y:transform-footer:{SELBST} _kopieren {menue} {{1}} | {fuss_farbe}",
        f"every({TAKT[menue]}):bg-transform({SELBST} _nachladen {menue} {shlex.quote(griff)})",
        f"/:unbind({tasten})+show-input+clear-query",
        f"esc:transform:if [ \"$FZF_INPUT_STATE\" = hidden ]; then echo abort; else echo 'hide-input+clear-query+rebind({tasten})+search:'; fi",
        f"focus,result:{zeige}",
        "click-footer:transform:case $FZF_CLICK_FOOTER_WORD in Enter) echo 'trigger(enter)' ;; Esc | zu) echo abort ;; / | suchen) echo 'trigger(/)' ;; y | kopieren | kopiert) echo 'trigger(y)' ;; d) echo 'trigger(d)' ;; esac",
        "click-header:transform:case $FZF_CLICK_HEADER_WORD in "
        + " ".join(f"{b.upper()} | {n}) echo 'trigger(alt-{b})' ;;" for b, n in MENUES) + " esac",
    ] + [f"alt-{b}:become(echo +{b})" for b, _ in MENUES if b != BUCHSTABE[menue] and (b not in "sa" or os.access(ARBEIT, os.X_OK))]
    if menue == "git":
        bind.append(f"d:execute({SELBST} _lesen git alles)")
    try:
        with os.fdopen(handle, "w", encoding="utf-8") as h:
            h.write(zeilen(menue, breit))
        with open(griff, encoding="utf-8") as h:
            r = subprocess.run(["fzf", "--ansi", "--pointer", "▌", "--marker", "", "--gutter", " ", "--no-scrollbar", "--ellipsis", "…", "--with-shell", "sh -c", "--no-input", "--prompt", "Suche> ", "--info", "hidden", "--exact", "--no-sort", "--reverse",
                                "--delimiter", "\t", "--with-nth", "2", "--header-lines", "2", "--highlight-line", "--track", "--id-nth", "1", "--footer", " ", *farben, *(x for b in bind for x in ("--bind", b)),
                                "--preview", f"{SELBST} _vorschau {menue} {{1}}", "--preview-window", f"down,{zeilen_unten},border-top,noinfo,{'nowrap' if menue == 'git' else 'wrap-word'}{'' if hoch >= 16 else ',hidden'}"],
                               stdin=h, stdout=subprocess.PIPE)
    finally:
        for p in (griff, f"{griff}.neu"):
            if os.path.exists(p):
                os.unlink(p)
    wahl = r.stdout.decode().strip()
    if wahl in ("+s", "+a"):
        os.execv(ARBEIT, [str(ARBEIT), "wahl"] + (["--claude"] if wahl == "+a" else []))
    for name, b in BUCHSTABE.items():
        if wahl == f"+{b}":
            os.execvp(sys.argv[0], [sys.argv[0], name])


HILFE = """tafel – die kleinen Menüs in tmux: Git, Einsatz und Rechner.

  tafel git       was du im Projekt geändert hast, Zweige, letzte Commits (Alt+G)
  tafel einsatz   dein aktueller Test: Ziel, Freigabe, VPN, Ordner (Alt+E)
  tafel rechner   offene Ports, Container, laufender Bau, kaputte Dienste, Last (Alt+R)

Beispiel: tafel git"""


def main(a):
    sys.stdout.reconfigure(errors="surrogateescape")  # a diff may hold any bytes
    if len(a) == 1 and a[0] in BUCHSTABE:
        farben_laden()
        oeffnen(a[0])
        return 0
    if len(a) >= 2 and a[0].startswith("_") and a[1] in BUCHSTABE:
        farben_laden()
        menue, schluessel = a[1], unquote(a[2], errors="surrogateescape") if len(a) > 2 else ""
        if a[0] == "_zeilen":
            sys.stdout.write(zeilen(menue, int(a[2]) if len(a) > 2 else breite()))
        elif a[0] == "_nachladen":
            print(nachladen(menue, a[2]))
        elif a[0] == "_vorschau":
            # a preview has a few lines; the pager shows the rest
            print("\n".join(" " + z for z in {"git": text_git, "einsatz": text_einsatz, "rechner": text_rechner}[menue](schluessel, False).splitlines()[:40]))
        elif a[0] == "_enter":
            print(enter(menue, schluessel))
        elif a[0] == "_lesen":
            lesen(menue, schluessel)
        elif a[0] == "_los":
            los(menue, schluessel)
        elif a[0] == "_kopieren":
            print(kopieren(menue, schluessel))
        else:
            return 2
        return 0
    print(HILFE, file=sys.stderr if a and a[0] not in ("-h", "--help", "--hilfe") else sys.stdout)
    return 0 if not a or a[0] in ("-h", "--help", "--hilfe") else 2


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
