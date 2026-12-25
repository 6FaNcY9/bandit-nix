"""Test of tools/schreibtisch with an invented home and stand-ins for hyprctl, systemctl, farbe, resvg and magick.

Run: python3 tools/schreibtisch.test.py
"""
import json
import os
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

HIER = Path(__file__).resolve().parent
T = Path(tempfile.mkdtemp())
os.environ.update(HOME=str(T), XDG_CONFIG_HOME=str(T / "config"), XDG_STATE_HOME=str(T / "state"), XDG_RUNTIME_DIR=str(T / "run"),
                  PATH=f"{T / 'bin'}:{os.environ['PATH']}")
sys.path.insert(0, str(HIER / "schreibtisch"))
sys.dont_write_bytecode = True
import basis  # noqa: E402
import einstellungen as e  # noqa: E402
import hintergrund as h  # noqa: E402
import tui  # noqa: E402

STANDARD = {
    p.name: {"schalter": False, "wahl": next(iter(p.wahl), "netz")}.get(p.art, max(p.von, min(p.bis, 10))) for p in e.PUNKTE if p.name != "aussehen.farbe"
}
IDLE = """general {
  lock_cmd=/x/hyprlock
}

listener {
  on-timeout=/x/hyprlock
  timeout=600
}

listener {
  on-resume=hyprctl dispatch 'hl.dsp.dpms({ action = "enable" })'
  timeout=900
}

listener {
  on-timeout=grep -q Discharging && systemctl suspend
  timeout=900
}
"""


def attrappe(name, text):
    # farbe is only in ~/.local/bin, which is not on the PATH of a key
    datei = T / (".local/bin" if name == "farbe" else "bin") / name
    datei.parent.mkdir(parents=True, exist_ok=True)
    datei.write_text(f"#!/usr/bin/env bash\necho \"{name} $*\" >>{T}/log\n{text}\n")
    datei.chmod(0o755)


class Fall(unittest.TestCase):
    def setUp(self):
        subprocess.run(["rm", "-rf", str(T / "config"), str(T / "state"), str(T / "run"), str(T / "log"), str(T / "Pictures")], check=True)
        (T / "run").mkdir()
        basis.schreibe(basis.KONFIG / "standard.json", json.dumps(STANDARD))
        basis.schreibe(basis.KONFIG.parent / "hypr/hypridle.conf", IDLE)
        attrappe("hyprctl", 'case $1 in eval) echo ok ;; hyprpaper) echo ok ;; monitors) echo \'[{"width":320,"height":200}]\' ;; *) echo "[]" ;; esac')
        attrappe("systemctl", "")
        attrappe("farbe", '[[ $1 != papier ]] || { echo "papier ging nicht"; exit 1; }')
        attrappe("resvg", 'cat >/dev/null; echo png >"$2"')
        attrappe("magick", 'echo png >"${@: -1}"')

    def log(self):
        return (T / "log").read_text() if (T / "log").exists() else ""

    def ruf(self, tool, *args):
        return subprocess.run([sys.executable, "-B", str(HIER / "schreibtisch/einstieg.py"), tool, *args], capture_output=True, text=True, check=False)


class Einstellungen(Fall):
    def test_nur_was_anders_ist(self):
        w = e.Werte()
        self.assertEqual(w.setze("fenster.luecke", 7), "")
        self.assertEqual(json.loads(basis.EIGENE.read_text()), {"fenster.luecke": 7})
        self.assertIn("hyprctl eval hl.config({ general = { gaps_in = 7 } })", self.log())
        self.assertIn("gaps_in = 7", (basis.STAND / "hypr.lua").read_text())
        w.setze("fenster.luecke", STANDARD["fenster.luecke"])
        self.assertEqual(json.loads(basis.EIGENE.read_text()), {})
        self.assertNotIn("gaps_in", (basis.STAND / "hypr.lua").read_text())

    def test_zurueck_sagt_hyprland_den_standard(self):
        w = e.Werte()
        w.setze("fenster.dunkel", 40)
        w.zurueck("fenster.dunkel")
        self.assertIn("dim_strength = 0.1 ", self.log())

    def test_jeder_punkt_hat_gueltiges_lua(self):
        for p in e.PUNKTE:
            if p.ziel == "hypr":
                lua = p.lua_zeile(STANDARD[p.name])
                self.assertEqual(lua.count("("), lua.count(")"), lua)
                self.assertEqual(lua.count("{"), lua.count("}"), lua)
                self.assertNotIn("{}", lua)

    def test_tippfehler_in_der_datei_kostet_nur_den_einen_wert(self):
        basis.schreibe(basis.EIGENE, '{"fenster.luecke": "viel", "fenster.rand": 20, "von.morgen": 1}')
        w = e.Werte()
        self.assertEqual((w["fenster.luecke"], w["fenster.rand"], w.falsch), (10, 20, ["fenster.luecke"]))
        w.setze("fenster.rahmen", 3)
        self.assertEqual(json.loads(basis.EIGENE.read_text())["von.morgen"], 1)

    def test_kaputte_datei_wird_gemeldet_und_nicht_ueberschrieben(self):
        basis.schreibe(basis.EIGENE, "{kaputt")
        r = self.ruf("einstellungen", "setze", "fenster.luecke", "3")
        self.assertEqual(r.returncode, 1)
        self.assertIn("einstellungen.json ist nicht lesbar", r.stderr)
        self.assertEqual(basis.EIGENE.read_text(), "{kaputt")

    def test_fehler_ohne_python_text(self):
        for args, wort in ((("setze", "fenster.rand", "9"), "lässt sich nicht schreiben"), ((), "braucht ein Terminal")):
            if args:
                basis.KONFIG.chmod(0o500)
            try:
                r = subprocess.run([sys.executable, "-B", str(HIER / "schreibtisch/einstieg.py"), "einstellungen", *args],
                                   stdin=subprocess.DEVNULL, capture_output=True, text=True, check=False)
            finally:
                basis.KONFIG.chmod(0o700)
            self.assertEqual(r.returncode, 1)
            self.assertIn(wort, r.stderr)
            self.assertNotIn("Traceback", r.stderr)

    def test_falsche_worte(self):
        self.assertIn("Erlaubt: 0 bis 40", self.ruf("einstellungen", "setze", "fenster.luecke", "99").stderr)
        self.assertIn("Erlaubt: an oder aus", self.ruf("einstellungen", "setze", "maus.folgt", "5").stderr)
        self.assertIn("Meinst du", self.ruf("einstellungen", "setze", "luecke", "5").stderr)
        self.assertFalse(basis.EIGENE.exists())

    def test_sperrzeiten(self):
        w = e.Werte()
        w.setze("strom.sperren", 5)
        w.setze("strom.schlafen", 0)
        text = (basis.STAND / "hypridle.conf").read_text()
        self.assertIn("on-timeout=/x/hyprlock\n  timeout=300", text)
        self.assertIn("lock_cmd=/x/hyprlock", text)
        self.assertNotIn("suspend", text)
        self.assertIn("systemctl --user try-restart hypridle.service", self.log())
        w.zurueck("strom.sperren")
        w.zurueck("strom.schlafen")
        self.assertFalse((basis.STAND / "hypridle.conf").exists())

    def test_kaputte_datei_laesst_kein_altes_hypridle_stehen(self):
        e.Werte().setze("strom.sperren", 5)
        self.assertTrue((basis.STAND / "hypridle.conf").exists())
        basis.schreibe(basis.EIGENE, '{"strom.sperren": 5,}')
        r = self.ruf("einstellungen", "anwenden")
        self.assertEqual(r.returncode, 1)
        self.assertFalse((basis.STAND / "hypridle.conf").exists())
        self.assertEqual(basis.EIGENE.read_text(), '{"strom.sperren": 5,}')

    def test_offenes_fenster_behaelt_was_andere_schreiben(self):
        w = e.Werte()
        basis.schreibe(basis.EIGENE, '{"tasten.tempo": 40}')
        w.setze("fenster.rand", 3)
        self.assertEqual(json.loads(basis.EIGENE.read_text()), {"tasten.tempo": 40, "fenster.rand": 3})
        basis.schreibe(basis.EIGENE, "{kaputt")
        self.assertIn("nicht lesbar", w.setze("fenster.rand", 4))
        self.assertEqual(basis.EIGENE.read_text(), "{kaputt")

    def test_fenster_zeigt_den_fehler_der_datei(self):
        attrappe("foot", "")
        self.ruf("einstellungen", "fenster")
        self.assertNotIn("--hold", self.log())
        basis.schreibe(basis.EIGENE, "{kaputt")
        self.ruf("einstellungen", "fenster")
        self.assertIn("foot --hold", self.log())

    def test_ohne_hyprland_gespeichert(self):
        attrappe("hyprctl", "exit 1")
        w = e.Werte()
        self.assertIn("nächsten Anmelden", w.setze("fenster.rand", 3))
        self.assertEqual(w["fenster.rand"], 3)

    def test_nix_und_python_kennen_dieselben_punkte(self):
        self.assertEqual(self.ruf("einstellungen", "--pruefen").returncode, 0)
        basis.schreibe(basis.KONFIG / "standard.json", json.dumps({**STANDARD, "zu.viel": 1, "fenster.luecke": None}))
        r = self.ruf("einstellungen", "--pruefen")
        self.assertEqual(r.returncode, 1)
        self.assertIn("zu.viel", r.stderr)
        self.assertIn("fenster.luecke", r.stderr)


class Oberflaeche(Fall):
    def tippe(self, o, *tasten):
        for t in tasten:
            offen = o.taste(t)
        return offen

    def text(self, o, b, hoch):
        zeilen = o.bild(b, hoch)
        self.assertEqual(len(zeilen), hoch)
        aus = ["".join(t for t, _ in z) for z in zeilen]
        for z in aus:
            self.assertEqual(tui.breite(z), b, repr(z))
        return "\n".join(aus)

    def test_passt_in_jede_breite(self):
        o = e.Oberflaeche(e.Werte())
        for b, hoch in ((40, 14), (50, 20), (66, 18), (84, 26), (200, 60)):
            for bereich in range(len(o.bereiche)):
                o.bereich, o.wahl = bereich, 0
                self.text(o, b, hoch)

    def test_am_handy_ist_nichts_abgeschnitten(self):
        o = e.Oberflaeche(e.Werte())
        for o.bereich in range(len(o.bereiche)):
            for o.wahl in range(len(o.punkte())):
                self.assertNotIn("…", self.text(o, 44, 26))

    def test_am_handy_steht_titel_und_wert_da(self):
        text = self.text(e.Oberflaeche(e.Werte()), 44, 20)
        self.assertIn("Rahmen", text)
        self.assertIn("◂ 10 px ▸", text)

    def test_aendern_zahl_tippen_standard(self):
        o = e.Oberflaeche(e.Werte())
        self.tippe(o, "runter", "rechts", "rechts")
        self.assertEqual(o.werte["fenster.luecke"], 12)
        self.tippe(o, "3", "0", "enter")
        self.assertEqual(o.werte["fenster.luecke"], 30)
        self.tippe(o, "9", "9", "enter")
        self.assertEqual((o.werte["fenster.luecke"], o.meldung), (30, "Geht nur von 0 bis 40"))
        self.assertIn("Standard: 10 px.", self.text(o, 84, 26) if not o.taste("runter") or o.taste("hoch") else "")
        self.tippe(o, "entf")
        self.assertEqual(o.werte["fenster.luecke"], 10)

    def test_hochgestellte_ziffer_ist_keine_zahl(self):
        o = e.Oberflaeche(e.Werte())
        self.tippe(o, "runter", "3", "²", "enter")
        self.tippe(o, "²", "enter")

    def test_suche_und_esc(self):
        o = e.Oberflaeche(e.Werte())
        self.tippe(o, "/", *"sperr")
        self.assertEqual([p.name for p in o.punkte()], ["strom.sperren"])
        self.assertTrue(o.taste("esc"))
        self.assertFalse(o.taste("esc"))

    def test_farbe_erst_mit_enter(self):
        o = e.Oberflaeche(e.Werte())
        o.bereich = o.bereiche.index("aussehen")
        self.tippe(o, "rechts")
        self.assertNotIn("farbe", self.log())
        self.assertIn("Enter wechselt", self.text(o, 84, 26))
        self.tippe(o, "enter")
        self.assertIn("farbe dracula", self.log())

    def test_klick(self):
        o = e.Oberflaeche(e.Werte())
        self.text(o, 84, 26)
        o.taste(("klick", 3, 3))
        self.assertEqual(o.bereiche[o.bereich], "maus")
        self.text(o, 84, 26)
        o.taste(("klick", 40, 1))
        self.assertTrue(o.werte["maus.folgt"])


class Terminal(unittest.TestCase):
    def test_tasten(self):
        self.assertEqual(tui.tasten_lesen("\x1b[A\x1b[Bä\r\x1b[<0;5;3M\x1b[<0;5;3m\x1b[<65;1;1M\x1b"),
                         ["hoch", "runter", "ä", "enter", ("klick", 4, 2), "runter", "esc"])

    def test_unbekannte_folge_tippt_nichts(self):
        self.assertEqual(tui.tasten_lesen("\x1b[200~x\x1b[15;5~"), ["x"])

    def test_kurz(self):
        self.assertEqual(tui.kurz("Höhenlinien", 6), "Höhen…")
        self.assertEqual(tui.breite(tui.kurz("日本語日本語", 5)), 5)
        self.assertEqual(tui.kurz("a\x1b[31mb", 20), "a[31mb")


class Hintergrund(Fall):
    def test_alle_muster_sind_svg_in_den_farben(self):
        from xml.etree import ElementTree
        f = {**basis.NOTFARBEN, "base00": "#010203"}
        for m in h.MUSTER:
            text = h.svg(m, f, 320, 200, 0)
            ElementTree.fromstring(text)
            self.assertIn('fill="#010203"', text)
            self.assertNotIn("Gradient", text)
            self.assertNotIn("url(", text)

    def test_wuerfeln_aendert_das_muster_palette_nicht(self):
        a = h.svg("labyrinth", basis.NOTFARBEN, 320, 200, 0)
        self.assertEqual(a, h.svg("labyrinth", basis.NOTFARBEN, 320, 200, 0))
        self.assertNotEqual(a, h.svg("labyrinth", basis.NOTFARBEN, 320, 200, 1))

    def test_waehlen_merkt_es_sich(self):
        r = self.ruf("hintergrund", "platine")
        self.assertEqual((r.returncode, r.stdout), (0, "Hintergrund: Platine\n"))
        self.assertEqual(json.loads(basis.EIGENE.read_text()), {"aussehen.hintergrund": "platine"})
        bild = (basis.STAND / "hyprpaper.conf").read_text().split("path=")[1].split("\n")[0]
        self.assertTrue(Path(bild).exists())
        self.assertIn(f"hyprctl hyprpaper wallpaper ,{bild}", self.log())

    def test_neue_palette_neues_bild_alte_bleibt_liegen(self):
        eins = h.bild("platine", True, 0)
        basis.schreibe(basis.KONFIG / "farben.json", '{"base00": "#ffffff"}')
        zwei = h.bild("platine", True, 0)
        self.assertNotEqual(eins, zwei)
        self.assertTrue(eins.exists())

    def test_eigenes_bild(self):
        bild = T / "Pictures/Hintergrund/zug.jpg"
        bild.parent.mkdir(parents=True)
        bild.write_text("jpg")
        self.assertIn("zug.jpg", self.ruf("hintergrund", "zug.jpg").stdout)
        self.assertNotIn("-remap", self.log())  # the default here is not dithered
        self.assertEqual(self.ruf("einstellungen", "setze", "aussehen.rastern", "an").returncode, 0)
        self.assertIn("-remap", self.log())
        bild.unlink()
        self.assertIn("ist weg", self.ruf("hintergrund", "neu").stderr)

    def test_unbekannt(self):
        self.assertIn("gibt es nicht", self.ruf("hintergrund", "quatsch").stderr)

    def test_vorbereiten_ruft_hyprpaper_nicht(self):
        self.assertEqual(self.ruf("hintergrund", "vorbereiten").returncode, 0)
        self.assertNotIn("hyprpaper", self.log())
        self.assertTrue((basis.STAND / "hyprpaper.conf").exists())


if __name__ == "__main__":
    unittest.main()
