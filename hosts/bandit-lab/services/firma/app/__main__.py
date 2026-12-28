"""firma web | vorschlag | wacht | databox | post   (configuration comes from the unit, see default.nix)"""
import json
import os
import subprocess
import sys
import time
from datetime import date, datetime, timedelta
from pathlib import Path

import databox
import kern
import ki
import papier
import post
import web

ORDNER = Path(os.environ.get("FIRMA_ORDNER", "/var/lib/firma"))
EINGANG = Path(os.environ.get("FIRMA_EINGANG", "/srv/firma"))


def sende(titel, text):
    """One push. The texts hold no amounts, numbers or names. A failure is an OSError for the caller."""
    try:
        a = subprocess.run(["lab-push", "-m", "20", "-H", "Title: " + titel, "-d", text], capture_output=True, text=True, timeout=30)
    except subprocess.TimeoutExpired:
        raise OSError("lab-push: keine Antwort") from None
    if a.returncode:
        raise OSError("lab-push: " + a.stderr.strip()[:200])


def zugang(name):
    return (Path(os.environ["CREDENTIALS_DIRECTORY"]) / name).read_text().strip()


def zentrale():
    box = databox.Databox(json.loads(zugang("databox")), **({"session_url": os.environ["DATABOX_SESSION_URL"], "databox_url": os.environ["DATABOX_URL"]}
                          if "DATABOX_URL" in os.environ else {})) if os.environ.get("DATABOX") == "1" else None
    return web.Zentrale(lambda: kern.oeffne(ORDNER / "firma.sqlite"), kern.lade_regeln(kern.HIER / "regeln.toml"),
                        papier.Papier(os.environ["PAPERLESS_URL"], zugang("token")), ORDNER, os.environ["BESITZER"], os.environ["URSPRUNG"],
                        sende, box)


def wacht(z, con):
    # notes of the mail job: one deadline per mail from an authority
    for h in sorted((EINGANG / "hinweise").glob("*.json")):
        n = json.loads(h.read_text())
        kern.neue_frist(con, "amt-" + n["schluessel"], f"Neue Mail von {n['amt']}: Bescheid prüfen", date.today())
        kern.melde_neue(con, [("amt-" + n["schluessel"], f"Neue Mail von {n['amt']}", "Bitte im Postfach nachsehen, ob ein Bescheid da ist.")], sende)
        h.unlink()
    kern.melde_neue(con, z.warnungen(con), sende)
    web.lade_hoch(z, con)


def main(befehl):
    if befehl == "post":
        d, n = post.lauf(Path(os.environ["MAILDIR"]), EINGANG / "eingang" / "mail", EINGANG / "hinweise", EINGANG / "tmp",
                         Path(os.environ["STATE_DIRECTORY"]) / "erledigt", EINGANG / "mail.toml")
        print(f"{d} Dateien übernommen, {n} Hinweise")
        return
    z = zentrale()
    if befehl == "web":
        web.diene(z, int(os.environ["PORT"]))
        return
    con = z.con()
    try:
        arbeite(befehl, z, con)
        con.execute("DELETE FROM merker WHERE name = ?", ("stockt-" + befehl,))
    except (OSError, ValueError, KeyError, kern.Fehler) as f:
        # Tries again on its next run. The unit must not fail: lab-update rolls a deploy back then.
        print(f"{befehl}: {type(f).__name__}: {f}", file=sys.stderr)
        con.execute("INSERT OR IGNORE INTO merker VALUES (?, ?)", ("stockt-" + befehl, kern.jetzt()))
        seit = con.execute("SELECT wert FROM merker WHERE name = ?", ("stockt-" + befehl,)).fetchone()[0]
        if datetime.fromisoformat(seit) < datetime.now() - timedelta(days=1):
            kern.melde_neue(con, [(f"stockt-{befehl}-{date.today()}", "Firmenzentrale stockt", f"Seit einem Tag scheitert: {befehl}.")], sende)


def arbeite(befehl, z, con):
    if befehl == "vorschlag":
        print(ki.lauf(con, z.papier, os.environ["OLLAMA_URL"], sende), "Vorschläge")
    elif befehl == "wacht":
        wacht(z, con)
    elif befehl == "databox":
        print(databox.lauf(con, z.box, sende), "neue Einträge")
    else:
        sys.exit(__doc__)


if __name__ == "__main__":
    wahl = sys.argv[1] if len(sys.argv) == 2 else ""
    try:
        main(wahl)
    except OSError as f:
        if wahl == "web":
            raise
        print(f"{time.strftime('%H:%M')} {wahl}: {type(f).__name__}: {f}", file=sys.stderr)
