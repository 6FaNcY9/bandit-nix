# Steuerpult

Ein Befehl für alles: `pult`. Er geht ohne KI. Die KI nutzt dieselben Befehle.

## Jeden Tag

```bash
pult
```

Du siehst eine Seite:

- **WARTET AUF DICH**: Das musst du tun. ROT heißt zu spät.
- **AKTIV**: deine Projekte, das zuletzt bearbeitete steht oben. `du:` heißt, du bist dran. `KI:` heißt, die KI ist dran.
- **Ampel**: ROT = zu spät und wartet auf dich. GELB = alte Aufgaben offen. GRÜN = alles im Plan.

## Die Befehle

| Befehl | Was er tut |
| --- | --- |
| `pult` | Übersicht auf einer Seite |
| `pult alle` | Übersicht mit allen Projekten, auch den pausierten |
| `pult projekt NAME` | Stand und offene Aufgaben von einem Projekt |
| `pult fertig NAME "Wort"` | Hakt die eine Aufgabe ab, in der „Wort“ vorkommt. Passen mehrere, ändert es nichts |
| `pult idee "Text"` | Parkt eine Idee in der Notiz `ideen` |
| `pult mc status` | Minecraft am Lab: `status`, `an`, `aus` (wie `mc`) |
| `pult liefern` | Zeigt, was zum Ausliefern wartet. Ausführen: `liefern` |
| `pult branches` | Zeigt die Branches vom Repo, in dem du gerade bist |
| `pult hilfe` | Hilfe. Jeder Befehl kennt auch `--hilfe` |
| `wie WORT` | Findet das passende Werkzeug mit Beispiel (Liste: `tools/werkzeuge.txt`) |

## Wo dein Wissen liegt

Alles ist Text, den du lesen und ändern kannst:

- Projekte: Memory-Notiz `projects/NAME` mit `## Stand` und `## Tasks`. Im Browser: https://memory.tail7facc9.ts.net
- Übersicht: Notiz `lagebild`. Sie wird alle paar Minuten neu gebaut, nicht von Hand ändern.
- Regeln für jede KI: `AGENTS.md` (im Repo und in `~/AGENTS.md`).
- Anleitungen: der Ordner `docs/` in bandit-nix, zum Beispiel `docs/minecraft-pause.md`.

## Andere KI statt Claude

- Jede KI liest `AGENTS.md` und ruft zuerst `pult` auf.
- Memory geht ohne Claude mit `bm` (`bm read lagebild`, `bm read projects/NAME`).
- Nur Claude Code hat: die Hooks beim Start (Info zu anderen Sessions, Session-Chat), die Sperren (zum Beispiel gegen `rm -rf` oder fremde Ziele) und die Helfer-Agenten (`scout`, `worker`, `architect`).
- Eine andere KI hält sich nur an den Text in `AGENTS.md`. Darum stehen dort alle harten Grenzen.

## Wenn etwas nicht geht

- „Memory nicht erreichbar“: Das Lab ist aus oder Tailscale ist weg. Test: `bm read lagebild`.
- „lagebild hat ein neues Format“: `tools/pult.py` muss angepasst werden. Das macht die KI.
