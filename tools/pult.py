"""pult: the owner's control desk. One screen from the memory note lagebild, plus thin wrappers around the tools
that already exist (bm, idee, mc, liefern -n, wt). Same commands for the owner and for any LLM; no Claude needed.
Reads lagebild through `bm`; the only write is `pult fertig` (one checkbox, through bm). Test: tools/pult.test.sh.
NO_COLOR or a pipe: no colours (every line also carries a word, so colour is never the only signal)."""
import json
import os
import re
import subprocess
import sys

COLOR = sys.stdout.isatty() and not os.environ.get("NO_COLOR")
FARBE = {"rot": "31", "gelb": "33", "gruen": "32", "fett": "1", "grau": "2"}
SHOW = 12  # active projects on the first screen; the rest with `pult alle`

HILFE = {
    "": """pult – dein Steuerpult. Zeigt auf einer Seite, was los ist.

  pult                     Übersicht: was wartet auf dich, welche Projekte laufen
  pult alle                Übersicht mit allen Projekten, auch pausierte
  pult projekt NAME        Stand und offene Aufgaben von einem Projekt
  pult fertig NAME "Wort"  Hakt die eine Aufgabe ab, in der "Wort" vorkommt
  pult idee "Text"         Parkt eine Idee in der Notiz ideen
  pult mc status|an|aus    Minecraft am Lab (wie: mc)
  pult liefern             Zeigt, was zum Ausliefern wartet (ausführen: liefern)
  pult branches            Zeigt die Branches vom Repo, in dem du gerade bist
  pult hilfe               Dieser Text. Jeder Befehl kennt auch --hilfe.
  wie WORT                 findet das passende Werkzeug

Ampel: ROT = zu spät, GELB = alte Aufgaben offen, GRÜN = alles im Plan.
Beispiel: pult projekt bandit-nix""",
    "projekt": "pult projekt NAME\n  Zeigt Stand und offene Aufgaben.\n  Beispiel: pult projekt bandit-nix",
    "fertig": 'pult fertig NAME "Wort"\n  Hakt die offene Aufgabe ab, in der "Wort" vorkommt.\n'
              '  Passt keine oder mehr als eine, ändert es nichts und zeigt die Liste.\n  Beispiel: pult fertig steuerpult "Plan"',
    "idee": 'pult idee "Text"\n  Parkt eine Idee in der Notiz ideen.\n  Beispiel: pult idee "Handy als Fernbedienung"',
    "mc": "pult mc status|an|aus|pruefen\n  Minecraft am Lab. Genau wie der Befehl mc.\n  Beispiel: pult mc status",
    "liefern": "pult liefern\n  Zeigt, was zum Ausliefern wartet. Es liefert NIE selbst.\n  Ausführen tust du mit: liefern",
    "branches": "pult branches\n  Zeigt alle Branches vom Repo, in dem du gerade bist (wt list).\n  Beispiel: cd ~/src/bandit-nix && pult branches",
    "alle": "pult alle\n  Wie pult, aber mit allen Projekten, auch pausierte.",
}


def farbe(text, name):
    return f"\033[{FARBE[name]}m{text}\033[0m" if COLOR else text


def fail(text):
    print(farbe("FEHLER: " + text, "rot"), file=sys.stderr)
    sys.exit(1)


def bm(*args):
    try:
        r = subprocess.run(["bm", *args], capture_output=True, text=True, timeout=60)
    except (OSError, subprocess.TimeoutExpired) as e:
        fail(f"Memory nicht erreichbar ({e}). Ist das Lab an? Test: bm read lagebild")
    if r.stdout.startswith("NOT_FOUND"):
        return None
    if r.returncode != 0 or not r.stdout.strip():
        fail("Memory nicht erreichbar: " + (r.stderr.strip() or "leere Antwort")[:200])
    return r.stdout


def lagebild():
    """(waiting lines, project rows as dicts). Parses by header name, so a renamed column fails loudly."""
    text = bm("read", "lagebild") or fail("Die Notiz lagebild fehlt in der Memory.")
    lines = text.splitlines()
    wait, rows, header = [], [], None
    in_wait = False
    for ln in lines:
        if ln.startswith("## "):
            in_wait = ln.strip() == "## Waiting for a human"
        elif in_wait and re.match(r"\d+\. ", ln):
            wait.append(ln.split(". ", 1)[1])
        elif ln.startswith("| project |"):
            header = [c.strip() for c in ln.strip().strip("|").split("|")]
        elif header and ln.startswith("| ") and not ln.startswith("|---"):
            cells = [c.strip() for c in ln.strip().strip("|").split("|")]
            if len(cells) == len(header):
                rows.append(dict(zip(header, cells)))
    need = {"project", "status", "late", "human next", "claude next", "changed"}
    if not header or not need <= set(header):
        fehlt = ", ".join(sorted(need - set(header or [])))
        fail(f"lagebild hat ein neues Format (Spalten fehlen: {fehlt}). pult muss angepasst werden: tools/pult.py")
    return wait, rows


def zahl(s):
    return int(s) if s.isdigit() else 0


def uebersicht(alle):
    wait, rows = lagebild()
    print(farbe("STEUERPULT", "fett") + "   (mehr: pult hilfe)\n")
    print(farbe(f"WARTET AUF DICH ({len(wait)})", "fett"))
    spaet = set()  # projects whose waiting step is late: red below too
    for i, w in enumerate(wait):
        # index.sh: "proj (store): step… (who) LATE 2026-12-04" or "… 2026-12-19" or without who/date
        m = re.match(r"(\S+) \(\w+\): (.*?)(?: \([^()]*\))?(?: (LATE )?(\d{4})-(\d\d)-(\d\d))?$", w)
        if m and m.group(3):
            spaet.add(m.group(1))
        if i >= 5 and not alle:
            continue
        if not m:
            print(" GELB  " + w)
            continue
        wann = f" – ZU SPÄT seit {m[6]}.{m[5]}." if m[3] else f" – bis {m[6]}.{m[5]}." if m[4] else ""
        print(" " + farbe("ROT " if m[3] else "GELB", "rot" if m[3] else "gelb") + f"  {m[1]}: {m[2]}{wann}")
    if len(wait) > 5 and not alle:
        print(farbe(f"      +{len(wait) - 5} weitere: pult alle", "grau"))
    if not wait:
        print(" " + farbe("GRÜN", "gruen") + "  Nichts wartet auf dich.")
    aktiv = sorted((r for r in rows if r["status"] == "active"), key=lambda r: r["changed"], reverse=True)
    rest = [r for r in rows if r["status"] != "active"]
    print("\n" + farbe(f"AKTIV ({len(aktiv)}), zuletzt bearbeitet oben", "fett"))
    for r in aktiv if alle else aktiv[:SHOW]:
        late = zahl(r["late"])
        du = r["human next"] not in ("-", "")
        ampel = ("ROT ", "rot") if r["project"] in spaet else ("GELB", "gelb") if late else ("GRÜN", "gruen")
        nxt = ("du: " + r["human next"]) if du else ("KI: " + r["claude next"]) if r["claude next"] != "-" else "-"
        print(f" {farbe(ampel[0], ampel[1])}  {r['project'][:22]:<22} {nxt[:70]}")
    if not alle and len(aktiv) > SHOW:
        print(farbe(f"      +{len(aktiv) - SHOW} weitere: pult alle", "grau"))
    if alle:
        print("\n" + farbe(f"PAUSIERT ({len(rest)})", "fett"))
        for r in rest:
            print(f"       {r['project'][:22]:<22} {r['status']}")
    else:
        print(f"\nPausiert: {len(rest)} Projekte (pult alle)")
    werkbank()
    print("Als Nächstes: pult projekt NAME")


def still(*cmd):
    """stdout of a helper, or None when it is missing, slow or fails (pult never breaks on it)."""
    try:
        r = subprocess.run(cmd, capture_output=True, text=True, timeout=10)
    except (OSError, subprocess.TimeoutExpired):
        return None
    return r.stdout if r.returncode == 0 else None


def werkbank():
    """The named Claude sessions (arbeit) and the home inbox line (aufraeumen)."""
    sitz = still("arbeit", "liste", "--kurz")
    if sitz is not None:
        lines = [x for x in sitz.splitlines() if x.strip()]
        print("\n" + farbe(f"SITZUNGEN ({len(lines)})", "fett") + "   Alt+s wählt, arbeit liste zeigt alle")
        for x in lines[:8]:
            print("       " + x)
    z = still("aufraeumen", "--zahl")
    if z and z.strip():
        print("\n" + z.strip())


def note(name):
    """(store, text) of projects/NAME: the private store first, then the company store (aiia lives there)."""
    for store in ("main", "firma"):
        text = bm("--store", store, "read", f"projects/{name}")
        if text:
            return store, text
    fail(f"Projekt {name} gibt es nicht. Alle Namen zeigt: pult alle")


def offene(text):
    """Open task lines of the ## Tasks section."""
    m = re.search(r"^## Tasks\s*$(.*?)(?=^## |\Z)", text, re.M | re.S)
    return [ln for ln in (m.group(1) if m else "").splitlines() if ln.startswith("- [ ] ")]


def projekt(name):
    _, text = note(name)
    status = re.search(r"^status:\s*(\S+)", text, re.M)
    print(farbe(name, "fett") + f"   status: {status.group(1) if status else '?'}\n")
    m = re.search(r"^## Stand\s*$(.*?)(?=^## |\Z)", text, re.M | re.S)
    print(farbe("STAND", "fett") + (m.group(1).rstrip() if m else "\n(kein ## Stand)"))
    tasks = offene(text)
    print("\n" + farbe(f"OFFEN ({len(tasks)})", "fett"))
    for t in tasks:
        print(" - " + t[6:])
    if not tasks:
        print(" nichts offen")


def fertig(name, wort):
    store, text = note(name)
    treffer = [t for t in offene(text) if wort.lower() in t.lower()]
    if len(treffer) != 1:
        print(f'{len(treffer)} offene Aufgaben passen zu "{wort}". Ich ändere nichts.' + (" Genauer sagen:" if treffer else ""))
        for t in treffer:
            print(" - " + t[6:])
        sys.exit(1)
    args = {"identifier": f"projects/{name}", "command": "find_replace", "find_text": treffer[0],
            "content": "- [x] " + treffer[0][6:], "project": "main"}
    bm("--store", store, "call", "bm_edit", json.dumps(args))
    print("Abgehakt: " + treffer[0][6:])


def run(*cmd):
    try:
        sys.exit(subprocess.run(cmd).returncode)
    except OSError:
        fail(f"Befehl {cmd[0]} nicht gefunden.")


def main(argv):
    cmd, args = (argv[0] if argv else ""), argv[1:]
    if cmd in ("hilfe", "--hilfe", "-h", "--help"):
        cmd, args = "", ["--hilfe"]
    if any(a in ("--hilfe", "-h", "--help") for a in args) or cmd not in HILFE:
        print(HILFE.get(cmd, HILFE[""]))
        sys.exit(0 if cmd in HILFE else 2)
    if cmd in ("", "alle"):
        uebersicht(cmd == "alle")
    elif cmd == "projekt" and len(args) == 1:
        projekt(args[0])
    elif cmd == "fertig" and len(args) == 2 and args[1].strip():
        fertig(*args)
    elif cmd == "idee" and args:
        run("idee", " ".join(args))
    elif cmd == "mc":
        run("mc", *(args or ["status"]))
    elif cmd == "liefern":
        subprocess.run(["liefern", "-n"])
        print("\nAusführen tust du selbst: liefern")
    elif cmd == "branches":
        run("wt", "list")
    else:
        print(HILFE[cmd])
        sys.exit(2)


if __name__ == "__main__":
    main(sys.argv[1:])
