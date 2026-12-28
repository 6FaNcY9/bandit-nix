"""Writes the invoice PDF with typst; the owner's data comes from firma.toml in the state directory."""
import json
import os
import re
import shutil
import subprocess
import tempfile
import tomllib
from decimal import Decimal
from pathlib import Path

import kern

PFLICHT = ("name", "fach", "strasse", "ort", "mail", "iban")


def firma(pfad):
    if not pfad.exists():
        raise kern.Fehler("firma.toml fehlt")
    f = tomllib.loads(pfad.read_text(encoding="utf-8"))
    if fehlt := [k for k in PFLICHT if not str(f.get(k) or "").strip()]:
        raise kern.Fehler("In firma.toml fehlt: " + ", ".join(fehlt))
    iban = re.sub(r"\s", "", f["iban"]).upper()
    zahl = "".join(str(int(c, 36)) for c in iban[4:] + iban[:4]) if re.fullmatch(r"[A-Z]{2}\d{2}[A-Z0-9]{11,30}", iban) else "0"
    if int(zahl) % 97 != 1:
        raise kern.Fehler("Die IBAN in firma.toml ist falsch (Prüfziffer)")
    f["iban"] = " ".join(iban[i:i + 4] for i in range(0, len(iban), 4))
    return f


def setzer(firma_toml, ordner, storno_nummer=None):
    """-> function(row) for kern.rechnung_fest: writes <number>.pdf or raises, then the number is not used."""
    def setze(r):
        f = firma(firma_toml)
        posten = [[t, m.replace(".", ","), kern.euro(p), kern.euro(kern.runde(Decimal(m) * p))] for t, m, p in json.loads(r["posten"])]
        daten = {"firma": {k: str(f[k]) for k in PFLICHT}, "titel": "Stornorechnung" if r["storno_zu"] else "Rechnung", "nummer": r["nummer"],
                 "datum": kern.deutsch(r["datum"]), "faellig": kern.deutsch(r["faellig_am"]) if r["faellig_am"] else "",
                 "leistung": r["leistung"], "kunde": r["kunde"].splitlines(), "posten": posten, "summe": kern.euro(r["summe_cent"]),
                 "storno": storno_nummer}
        with tempfile.TemporaryDirectory() as t:
            Path(t, "daten.json").write_text(json.dumps(daten, ensure_ascii=False), encoding="utf-8")
            shutil.copyfile(kern.HIER / "rechnung.typ", Path(t, "rechnung.typ"))
            schrift = ["--ignore-system-fonts", "--font-path", os.environ["FONTS"]] if os.environ.get("FONTS") else []
            a = subprocess.run(["typst", "compile", *schrift, "rechnung.typ", "aus.pdf"], cwd=t, capture_output=True, text=True, timeout=60)
            if a.returncode:
                print(a.stderr, flush=True)
                raise kern.Fehler("Die PDF-Datei ließ sich nicht erzeugen, die Nummer wurde nicht vergeben")
            ordner.mkdir(mode=0o700, exist_ok=True)
            shutil.move(Path(t, "aus.pdf"), ordner / f"{r['nummer']}.pdf")
    return setze
