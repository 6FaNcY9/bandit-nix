"""The owner's settings: a list of what can be changed, the file that keeps it, and the surface to change it.

Every change is written to einstellungen.json (only what differs from standard.json), turned into the files the programs
read (hypr.lua, hypridle.conf, kitty.conf in ~/.local/state/desktop) and told to the running programs. No rebuild.
"""
import fcntl
import json
import os
import re
import signal
import subprocess
import textwrap
from dataclasses import dataclass, field
from pathlib import Path

import basis
import tui

HILFE = """
einstellungen – ändert Fenster, Leiste, Maus, Tasten und Aussehen, sofort.

  einstellungen                   öffnet die Oberfläche
  einstellungen fenster           öffnet sie als kleines Fenster (Super+Komma)
  einstellungen liste             zeigt alle Werte
  einstellungen setze NAME WERT   ändert einen Wert
  einstellungen standard NAME     zurück zum Standard (oder: alles)

Bleibt nach dem Neustart: ~/.config/desktop/einstellungen.json
Beispiel: einstellungen setze fenster.luecke 8
"""

ANORDNUNGEN = {
    "auto": "Automatisch", "haupt": "Hauptfenster links", "mitte": "Hauptfenster Mitte", "oben": "Hauptfenster oben",
    "raster": "Raster", "spalten": "Spalten zum Schieben", "einzeln": "Eins groß",
}
FARBEN = ("gruvbox", "dracula", "catppuccin", "bernstein", "nachtblau", "papier")  # as in tools/farbe


@dataclass
class Punkt:
    """One setting. lua: a hl.config path like "general.gaps_in", or a Lua statement with {}."""
    name: str
    titel: str
    hilfe: str
    art: str = "zahl"  # zahl schalter wahl
    von: int = 0
    bis: int = 100
    schritt: int = 1
    einheit: str = ""
    wahl: dict = field(default_factory=dict)
    lua: str = ""
    teiler: int = 1  # the file has whole numbers, Lua gets wert / teiler
    ziel: str = "hypr"  # hypr leiste idle kitty bild farbe
    enter: bool = False  # slow: ←→ only chooses, Enter does it
    null: str = ""  # what 0 is called

    @property
    def bereich(self):
        return self.name.split(".")[0]

    def gueltig(self, w):
        if self.art == "schalter":
            return isinstance(w, bool)
        if self.art == "wahl":
            return isinstance(w, str) and (w in self.wahl or (self.ziel == "bild" and w.startswith("/")))
        return isinstance(w, int) and not isinstance(w, bool) and self.von <= w <= self.bis

    def lesen(self, text):
        """A word from the command line -> the value."""
        w = text
        if self.art == "schalter":
            w = {"an": True, "ja": True, "true": True, "aus": False, "nein": False, "false": False}.get(text.lower())
        elif self.art == "zahl":
            w = int(text) if re.fullmatch(r"-?\d+", text) else None
        if not self.gueltig(w):
            erlaubt = {"schalter": "an oder aus", "wahl": ", ".join(self.wahl)}.get(self.art, f"{self.von} bis {self.bis}")
            raise basis.Fehler(f"{self.name}: {text} geht nicht. Erlaubt: {erlaubt}.")
        return w

    def anzeige(self, w):
        if self.art == "schalter":
            return "an" if w else "aus"
        if self.art == "wahl":
            return self.wahl.get(w) or Path(w).name
        return self.null if self.null and w == 0 else f"{w}{' ' + self.einheit if self.einheit else ''}"

    def anders(self, w, richtung):
        """The value one step to the right (1) or left (-1)."""
        if self.art == "schalter":
            return not w
        if self.art == "wahl":
            alle = list(self.wahl)
            return alle[(alle.index(w) + richtung) % len(alle)] if w in alle else alle[0]
        return max(self.von, min(self.bis, w + richtung * self.schritt))

    def lua_zeile(self, w):
        if self.art == "schalter":
            wert = "true" if w else "false"
        elif self.art == "wahl":
            wert = basis.lua_text(w)
        else:
            wert = repr(w / self.teiler) if self.teiler != 1 else str(w)
        if "{}" in self.lua:
            return self.lua.replace("{}", wert)
        for teil in reversed(self.lua.split(".")):
            wert = f"{{ {teil} = {wert} }}"
        return f"hl.config({wert})"


def P(*a, **k):
    return Punkt(*a, **k)


PUNKTE = [
    P("fenster.anordnung", "Neue Fläche", "Anordnung für Flächen, auf denen du noch keine gewählt hast.",
      "wahl", wahl=ANORDNUNGEN, lua="kacheln.standard({})"),
    P("fenster.luecke", "Lücke innen", "Abstand zwischen zwei Fenstern.", bis=40, einheit="px", lua="general.gaps_in"),
    P("fenster.rand", "Lücke am Rand", "Abstand zum Bildschirmrand.", bis=80, einheit="px", lua="general.gaps_out"),
    P("fenster.allein", "Allein ohne Lücke", "Ein Fenster allein auf seiner Fläche füllt den ganzen Schirm.",
      "schalter", lua="kacheln.allein({})"),
    P("fenster.rahmen", "Rahmen", "Dicke vom Rahmen. Das Fenster vor dir hat die Akzentfarbe.", bis=10, einheit="px", lua="general.border_size"),
    P("fenster.ecken", "Ecken", "Rundung der Ecken. 0 ist ganz eckig.", bis=20, einheit="px", lua="decoration.rounding"),
    P("fenster.abdunkeln", "Andere abdunkeln", "Fenster ohne Fokus werden etwas dunkler.", "schalter", lua="decoration.dim_inactive"),
    P("fenster.dunkel", "Wie dunkel", "Wie stark die anderen Fenster dunkler werden.", bis=60, schritt=5, einheit="%",
      lua="decoration.dim_strength", teiler=100),
    P("fenster.hauptbreite", "Hauptfenster", "Anteil vom Schirm, bei allen Anordnungen mit Hauptfenster.",
      von=30, bis=85, schritt=5, einheit="%", lua="master.mfact", teiler=100),
    P("fenster.spaltenbreite", "Spalte", "Anteil vom Schirm in der Anordnung „Spalten zum Schieben“.",
      von=20, bis=100, schritt=5, einheit="%", lua="scrolling.column_width", teiler=100),
    P("fenster.bewegung", "Bewegung", "Fenster gleiten beim Öffnen und Wechseln, statt sofort da zu sein.", "schalter", lua="animations.enabled"),

    P("leiste.anordnung", "Anordnung", "Das Zeichen ganz links, zum Beispiel []=. Ein Klick nimmt die nächste.", "schalter", ziel="leiste"),
    P("leiste.adresse", "LAN-Adresse", "Deine Adresse im Netz. Mit VPN steht dort immer die vom VPN.", "schalter", ziel="leiste"),
    P("leiste.ports", "Offene Ports", "Was du im Terminal gestartet hast und lauscht. In Klammern: nur lokal.", "schalter", ziel="leiste"),
    P("leiste.git", "git-Stand", "Zweig und Änderungen vom Ordner im Terminal vor dir.", "schalter", ziel="leiste"),
    P("leiste.bau", "Laufender Bau", "Wie lange nix, cargo oder make schon bauen.", "schalter", ziel="leiste"),
    P("leiste.last", "CPU und RAM", "Ab 80 Prozent warnt die Leiste auch, wenn es aus ist.", "schalter", ziel="leiste"),
    P("leiste.geraete", "Ton, BT, Netz, DNS", "„Stumm“, „Netz weg“ und „DNS offen“ stehen dort auch, wenn es aus ist.", "schalter", ziel="leiste"),
    P("leiste.ki", "KI-Verbrauch", "Ab 85 Prozent warnt die Leiste auch, wenn es aus ist.", "schalter", ziel="leiste"),

    P("maus.folgt", "Fokus folgt der Maus", "Das Fenster unter der Maus bekommt den Fokus ohne Klick.", "schalter",
      lua="hl.config({ input = { follow_mouse = {} and 1 or 0 } })"),
    P("maus.tempo", "Tempo", "Wie schnell der Zeiger ist. 0 ist normal.", von=-100, bis=100, schritt=10, einheit="%", lua="input.sensitivity", teiler=100),
    P("maus.natuerlich", "Wischen wie am Handy", "Der Inhalt folgt den Fingern.", "schalter", lua="input.touchpad.natural_scroll"),
    P("maus.tippen", "Tippen klickt", "Kurz aufs Touchpad tippen ist ein Klick.", "schalter", lua="input.touchpad.tap_to_click"),
    P("maus.schreibschutz", "Ruhe beim Schreiben", "Das Touchpad ist aus, solange du tippst.", "schalter", lua="input.touchpad.disable_while_typing"),
    P("maus.rand", "Am Rand ziehen", "Fenster am Rahmen anfassen und größer ziehen.", "schalter", lua="general.resize_on_border"),

    P("tasten.tempo", "Wiederholung", "Zeichen pro Sekunde, solange eine Taste gedrückt ist.", von=10, bis=80, schritt=5, einheit="/s", lua="input.repeat_rate"),
    P("tasten.warten", "Wartezeit", "So lange dauert es, bis eine gedrückte Taste sich wiederholt.",
      von=150, bis=1000, schritt=50, einheit="ms", lua="input.repeat_delay"),
    P("tasten.ziffern", "Ziffernblock an", "Num-Lock ist nach dem Anmelden an.", "schalter", lua="input.numlock_by_default"),

    P("aussehen.farbe", "Farbe", "Farben vom ganzen Desktop. Dauert ein paar Sekunden.", "wahl",
      wahl={f: f.capitalize() for f in FARBEN}, ziel="farbe", enter=True),
    P("aussehen.hintergrund", "Hintergrund", "Gezeichnet in deinen Farben. Eigene Bilder: ~/Pictures/Hintergrund.", "wahl", ziel="bild", enter=True),
    P("aussehen.rastern", "Bilder rastern", "Eigene Bilder nur mit den 16 Farben der Palette, wie auf alten Rechnern.", "schalter", ziel="bild"),
    P("aussehen.schrift", "Terminalschrift", "Schriftgröße in kitty.", von=6, bis=32, einheit="pt", ziel="kitty"),

    P("strom.sperren", "Sperren nach", "Minuten ohne Taste und Maus, bis der Schirm sperrt.", bis=120, schritt=5, einheit="min", null="nie", ziel="idle"),
    P("strom.dunkel", "Schirm aus nach", "Minuten ohne Taste und Maus, bis der Schirm ausgeht.", bis=120, schritt=5, einheit="min", null="nie", ziel="idle"),
    P("strom.schlafen", "Schlafen nach", "Nur im Akkubetrieb.", bis=120, schritt=5, einheit="min", null="nie", ziel="idle"),
]
NAMEN = {p.name: p for p in PUNKTE}
BEREICHE = {"fenster": "Fenster", "leiste": "Leiste", "maus": "Maus", "tasten": "Tasten", "aussehen": "Aussehen", "strom": "Strom"}
FARBE_VON = {"fenster": "base0D", "leiste": "base0C", "maus": "base0B", "tasten": "base0E", "aussehen": "base09", "strom": "base0F"}


def punkt(name):
    if name not in NAMEN:
        nah = [n for n in NAMEN if name in n]
        raise basis.Fehler(f"{name} gibt es nicht. " + (f"Meinst du {', '.join(nah)}?" if nah else "Alle Namen: einstellungen liste"))
    return NAMEN[name]


class Werte:
    """Defaults and the owner's file. What does not fit (a typo by hand) counts as not set and is reported in `falsch`."""

    def __init__(self):
        import hintergrund  # the pictures are known only at run time
        NAMEN["aussehen.hintergrund"].wahl = hintergrund.auswahl()
        self.standard = basis.lade(basis.KONFIG / "standard.json", {})
        self.lesen()

    def lesen(self):
        self.eigene = basis.lade(basis.EIGENE, {})
        self.falsch = [n for n, w in self.eigene.items() if n in NAMEN and not NAMEN[n].gueltig(w)]

    def __getitem__(self, name):
        if name == "aussehen.farbe":  # kept by farbe itself
            try:
                wort = (basis.STAND.parent / "farbe/wahl").read_text().strip()
            except OSError:
                wort = ""
            return wort if wort in FARBEN else FARBEN[0]
        if name in self.eigene and name not in self.falsch:
            return self.eigene[name]
        return self.standard.get(name, {"schalter": False, "zahl": NAMEN[name].von}.get(NAMEN[name].art) if NAMEN[name].art != "wahl"
                                 else next(iter(NAMEN[name].wahl)))

    def geaendert(self, name):
        return name in self.eigene and name not in self.falsch

    def setze(self, name, wert):
        """Writes the file, the derived files and tells the running program. The message is for the owner."""
        p = NAMEN[name]
        if p.ziel == "farbe":
            # Hyprland's PATH, which the key hands down, has no ~/.local/bin
            ok, aus = basis.still(str(basis.HEIM / ".local/bin/farbe"), wert, frist=180)
            return "Farbe ist jetzt " + p.anzeige(wert) if ok else "Die Farbe ging nicht: " + (aus.strip().splitlines() or ["farbe fehlt hier"])[0]
        try:
            self.lesen()  # changed by hand or by another program meanwhile
        except basis.Fehler as e:
            return str(e)
        self.eigene.pop(name, None)
        if name in self.falsch:
            self.falsch.remove(name)
        if wert != self.standard.get(name):
            self.eigene[name] = wert
        basis.schreibe(basis.EIGENE, json.dumps(self.eigene, indent=2, ensure_ascii=False, sort_keys=True) + "\n")
        return self.anwenden(p)

    def zurueck(self, name):
        if name in self.falsch:
            self.falsch.remove(name)
            self.eigene.pop(name)
        return self.setze(name, self.standard.get(name, self[name]))

    def anwenden(self, p):
        if p.ziel == "hypr":
            self.hypr_datei()
            return "" if basis.hypr_eval(p.lua_zeile(self[p.name])) else "Gespeichert, gilt ab dem nächsten Anmelden (Hyprland antwortet nicht)"
        if p.ziel == "idle":
            self.idle_datei()
            ok, _ = basis.still("systemctl", "--user", "try-restart", "hypridle.service")
            return "" if ok else "Gespeichert, gilt ab dem nächsten Anmelden"
        if p.ziel == "kitty":
            self.kitty_datei()
            kitty_melden(self["aussehen.schrift"])
        if p.ziel == "bild":
            import hintergrund
            return hintergrund.setze(self["aussehen.hintergrund"], self["aussehen.rastern"])
        return ""

    def alles_schreiben(self):
        """The derived files anew, after a rebuild or a change by hand."""
        self.hypr_datei()
        self.idle_datei()
        self.kitty_datei()

    def hypr_datei(self):
        zeilen = [p.lua_zeile(self[p.name]) for p in PUNKTE if p.ziel == "hypr" and self.geaendert(p.name)]
        basis.schreibe(basis.STAND / "hypr.lua", "\n".join(["-- written by einstellungen, changes here are lost", *zeilen, ""]))

    def kitty_datei(self):
        n = "aussehen.schrift"
        basis.schreibe(basis.STAND / "kitty.conf", f"font_size {self[n]}\n" if self.geaendert(n) else "")

    def idle_datei(self):
        """Home Manager's hypridle.conf with the owner's minutes; without a change of his the file goes away."""
        ziel = basis.STAND / "hypridle.conf"
        if not any(self.geaendert(p.name) for p in PUNKTE if p.ziel == "idle"):
            ziel.unlink(missing_ok=True)
            return
        try:
            text = (basis.KONFIG.parent / "hypr/hypridle.conf").read_text()
        except OSError:
            return
        minuten = {"hyprlock": self["strom.sperren"], "dpms": self["strom.dunkel"], "suspend": self["strom.schlafen"]}
        basis.schreibe(ziel, idle_text(text, minuten))


def idle_text(text, minuten):
    """The minutes in the listener that names the word; 0 leaves the listener out."""
    def block(m):
        wort = next((w for w in ("suspend", "dpms", "hyprlock") if w in m[0]), None)
        if wort is None:
            return m[0]
        if minuten[wort] == 0:
            return ""
        return re.sub(r"(?m)^(\s*timeout\s*=\s*)\d+", lambda t: t[1] + str(minuten[wort] * 60), m[0])
    return re.sub(r"(?ms)^listener \{.*?^\}\n?", block, text)


def kitty_melden(groesse):
    """Every running kitty reads its config again; its socket has its pid in the name (kitty.nix, listen_on)."""
    for sockel in basis.LAUFZEIT.glob("kitty-*"):
        nr = sockel.name.removeprefix("kitty-")
        try:
            if not nr.isdecimal() or "kitty" not in Path(f"/proc/{nr}/comm").read_text():
                continue
            os.kill(int(nr), signal.SIGUSR1)
        except OSError:
            continue
        basis.still("kitten", "@", "--to", f"unix:{sockel}", "set-font-size", "--all", str(groesse), frist=3)


# ── the surface ──
class Oberflaeche:
    def __init__(self, werte):
        self.werte = werte
        self.bereiche = [b for b in BEREICHE if any(p.bereich == b for p in PUNKTE)]
        self.bereich = 0
        self.wahl = 0
        self.oben = 0
        self.suche = None  # text while searching
        self.zahl = ""  # digits typed for the chosen number
        self.vorschlag = {}  # name -> value chosen but not done (enter=True)
        self.meldung = f"Nicht lesbar, es gilt der Standard: {', '.join(werte.falsch)}" if werte.falsch else ""
        self.klickbar = {}

    def punkte(self):
        if self.suche:
            woerter = self.suche.lower().split()
            return [p for p in PUNKTE if all(w in f"{BEREICHE[p.bereich]} {p.titel} {p.hilfe} {p.name}".lower() for w in woerter)]
        return [p for p in PUNKTE if p.bereich == self.bereiche[self.bereich]]

    def aktuell(self):
        liste = self.punkte()
        self.wahl = max(0, min(self.wahl, len(liste) - 1))
        return liste[self.wahl] if liste else None

    def wert(self, p):
        return self.vorschlag.get(p.name, self.werte[p.name])

    # drawing
    def feld(self, p, gewaehlt):
        w = self.wert(p)
        text = self.zahl + "_" if gewaehlt and self.zahl else p.anzeige(w)
        punkt_ = "•" if self.werte.geaendert(p.name) else " "
        farbe = {"vg": "base0B" if w else "base04", "fett": True} if p.art == "schalter" else {"fett": True}
        if p.art == "schalter":
            return [(punkt_ + " ", {"vg": "base0E"}), (f"[{text}]", farbe)]
        pfeil = {"vg": "akzent"} if gewaehlt else tui.LEISE
        teile = [(punkt_ + " ", {"vg": "base0E"}), ("◂ ", pfeil), (text, farbe), (" ▸", pfeil)]
        if p.name in self.vorschlag:
            teile.append(("  Enter wechselt", {"vg": "base0A"}))
        return teile

    def bild(self, b, h):
        self.klickbar = {}
        schmal = b < 66
        liste, p = self.punkte(), self.aktuell()
        spalte = 0 if schmal else 14
        zeilen = [tui.kopf("EINSTELLUNGEN", b)]
        if self.suche is not None:
            zeilen.append(tui.zeile([(" / ", {"vg": "akzent", "fett": True}), (self.suche + "_", {"fett": True})], b))
        elif schmal:
            eng = sum(tui.breite(BEREICHE[n]) + 2 for n in self.bereiche) > b - 3
            teile = [] if eng else [(" ", {})]
            for i, n in enumerate(self.bereiche):
                da = i == self.bereich
                teile.append((" " if eng else "", {}))
                teile.append((BEREICHE[n] if eng else f" {BEREICHE[n]} ", {"vg": "base00", "hg": FARBE_VON[n], "fett": True} if da else {"vg": FARBE_VON[n]}))
            zeilen.append(tui.zeile(teile, b))
        if schmal or self.suche is not None:
            zeilen.append(tui.strich(b))
        text = 2 if schmal else 1  # lines for the help
        platz = h - len(zeilen) - 3 - text
        self.oben = tui.ausschnitt(len(liste), self.wahl, platz, self.oben)
        titel_breite = min(max((tui.breite(q.titel) for q in PUNKTE), default=0), b - spalte - 24)
        for i in range(platz):
            links = []
            if spalte:
                if self.suche is None and i < len(self.bereiche):
                    n = self.bereiche[i]
                    self.klickbar[(len(zeilen), 0)] = ("bereich", i)
                    links = [("▌" if i == self.bereich else " ", {"vg": FARBE_VON[n]}),
                             (tui.voll(BEREICHE[n], spalte - 2), {"vg": FARBE_VON[n], "fett": i == self.bereich})]
                elif self.suche is not None and self.oben + i < len(liste):
                    n = liste[self.oben + i].bereich
                    links = [(" " + tui.voll(BEREICHE[n], spalte - 2), {"vg": FARBE_VON[n]})]
                else:
                    links = [(" " * (spalte - 1), {})]
                links.append(("│", tui.LEISE))
            j = self.oben + i
            if j < len(liste):
                q, da = liste[j], j == self.wahl
                self.klickbar[(len(zeilen), 1)] = ("punkt", j)
                hg = {"hg": "base02"} if da else {}
                teile = [(" ", hg), (tui.voll(q.titel, titel_breite) + "  ", {**hg, "fett": da})]
                teile += [(t, {**s, **hg}) for t, s in self.feld(q, da)]
                rest = b - 2 - sum(tui.breite(t) for t, _ in links + teile)
                zeilen.append(tui.zeile(links + teile + [(" " * max(0, rest), hg)], b))
            elif not liste and i == 0:
                zeilen.append(tui.zeile(links + [(" Nichts gefunden", tui.LEISE)], b))
            else:
                zeilen.append(tui.zeile(links, b))
        zeilen.append(tui.strich(b))
        hilfe, stil = (self.meldung, {"vg": "base0A"}) if self.meldung else (p.hilfe if p else "", {})
        if p and not self.meldung and self.werte.geaendert(p.name):
            hilfe += f" Standard: {p.anzeige(self.werte.standard.get(p.name, self.werte[p.name]))}."
        umbruch = textwrap.wrap(hilfe, b - 4, max_lines=text, placeholder=" …")
        for i in range(text):
            zeilen.append(tui.zeile([(" " + umbruch[i], stil)] if i < len(umbruch) else [], b))
        if self.suche is not None:
            tasten = [("tippen", "sucht"), ("Esc", "zurück"), ("← →", "ändern")]
        else:
            tasten = [("← →", "ändern"), ("Tab", "Bereich"), ("Esc", "zu"), ("/", "suchen"), ("Entf", "Standard")]
        zeilen.append(tui.tastenzeile(tasten, b))
        zeilen.append(tui.strich(b, "└", "┘"))
        return zeilen

    # keys
    def aendern(self, p, richtung):
        neu = p.anders(self.wert(p), richtung)
        if p.enter:
            self.vorschlag[p.name] = neu
            if neu == self.werte[p.name]:
                del self.vorschlag[p.name]
            self.meldung = ""
        elif neu != self.werte[p.name]:
            self.meldung = self.werte.setze(p.name, neu)

    def taste(self, t):
        """False: close."""
        p = self.aktuell()
        if isinstance(t, tuple):
            return self.klick(t[1], t[2])
        if self.zahl and t not in ("enter", "rueck") and not t.isdecimal():
            self.zahl = ""
            if t == "esc":
                return True
        if t == "esc":
            if self.suche is None:
                return False
            self.suche, self.wahl = None, 0
        elif t in ("hoch", "runter"):
            self.wahl = (self.wahl + (1 if t == "runter" else -1)) % max(1, len(self.punkte()))
            self.meldung = ""
        elif t in ("tab", "tab_zurueck") and self.suche is None:
            self.bereich = (self.bereich + (1 if t == "tab" else -1)) % len(self.bereiche)
            self.wahl, self.meldung = 0, ""
        elif p and t in ("links", "rechts"):
            self.aendern(p, 1 if t == "rechts" else -1)
        elif p and t == "enter" and self.zahl:
            w, self.zahl = int(self.zahl), ""
            self.meldung = self.werte.setze(p.name, w) if p.gueltig(w) else f"Geht nur von {p.von} bis {p.bis}"
        elif p and t == "enter" and p.name in self.vorschlag:
            self.meldung = self.werte.setze(p.name, self.vorschlag.pop(p.name))
        elif p and t == "enter" and p.art == "schalter":
            self.aendern(p, 1)
        elif p and t == "entf" and p.ziel != "farbe":
            self.vorschlag.pop(p.name, None)
            self.meldung = self.werte.zurueck(p.name)
        elif t == "rueck" and self.zahl:
            self.zahl = self.zahl[:-1]
        elif self.suche is not None:
            if t == "rueck":
                self.suche = self.suche[:-1]
            elif len(t) == 1:
                self.suche, self.wahl = self.suche + t, 0
        elif t == "/":
            self.suche, self.wahl, self.meldung = "", 0, ""
        elif t.isdecimal() and p and p.art == "zahl" and len(self.zahl) < 4:
            self.zahl += t
            self.meldung = ""
        elif t == " " and p and p.art == "schalter":
            self.aendern(p, 1)
        elif t == "q":
            return False
        return True

    def klick(self, x, y):
        was = self.klickbar.get((y, 0)) if x < 14 else None
        was = was or self.klickbar.get((y, 1))
        if was and was[0] == "bereich":
            self.bereich, self.wahl, self.meldung = was[1], 0, ""
        elif was:
            nochmal, self.wahl = self.wahl == was[1], was[1]
            if nochmal and self.aktuell().art == "schalter":
                self.aendern(self.aktuell(), 1)
        return True

    def lauf(self):
        with tui.Schirm() as s:
            while True:
                s.farben = basis.farben()  # the palette may have changed under our feet
                s.zeige(self.bild(*s.groesse()))
                t = s.taste()
                if t is not None and not self.taste(t):
                    return


def fenster():
    """The surface in a small terminal window of its own. A second press of the key closes it."""
    da = [c["address"] for c in basis.hypr_json("clients") or [] if c["class"] == "schreibtisch"]
    for a in da:
        basis.hypr_eval(f'hl.dispatch(hl.dsp.window.close({{ window = "address:{a}" }}))')
    if da:
        return
    with open(basis.LAUFZEIT / "einstellungen.lock", "w") as schloss:
        try:
            fcntl.flock(schloss, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:  # a second press before the window was there
            return
        try:
            Werte()
            halten = []
        except basis.Fehler:
            halten = ["--hold"]  # the window shows what is wrong with the file
        subprocess.run(["foot", *halten, "--config", str(basis.KONFIG / "foot.ini"), "--app-id", "schreibtisch", "--title", "Einstellungen",
                        str(basis.HEIM / ".local/bin/einstellungen")], check=False)


def haupt(argv):
    if argv == ["fenster"]:
        fenster()
        return
    try:
        werte = Werte()
    except basis.Fehler:
        if argv == ["anwenden"]:  # an old copy could name a hyprlock that is gone; without it Home Manager's own file counts
            (basis.STAND / "hypridle.conf").unlink(missing_ok=True)
        raise
    if not argv:
        Oberflaeche(werte).lauf()
    elif argv == ["liste"]:
        b = max(map(len, NAMEN))
        for p in PUNKTE:
            print(f"{'•' if werte.geaendert(p.name) else ' '} {p.name:<{b}}  {p.anzeige(werte[p.name]):<22} {p.titel}")
    elif len(argv) == 3 and argv[0] == "setze":
        p = punkt(argv[1])
        w = p.lesen(argv[2])
        print(werte.setze(p.name, w) or f"{p.titel}: {p.anzeige(w)}")
    elif argv == ["standard", "alles"]:
        for n in list(werte.eigene):
            if n in NAMEN:
                werte.zurueck(n)
        print("Alles wieder Standard.")
    elif len(argv) == 2 and argv[0] == "standard":
        p = punkt(argv[1])
        print(werte.zurueck(p.name) or f"{p.titel}: {p.anzeige(werte[p.name])} (Standard)")
    elif argv == ["anwenden"]:  # Home Manager after every activation
        werte.alles_schreiben()
    elif argv == ["--pruefen"]:  # the build: Nix must give a fitting default for every setting
        fehlt = [n for n in NAMEN if n != "aussehen.farbe" and not NAMEN[n].gueltig(werte.standard.get(n))]
        zuviel = [n for n in werte.standard if n not in NAMEN]
        if fehlt or zuviel:
            raise basis.Fehler(f"standard.json: fehlt oder falsch {fehlt}, unbekannt {zuviel}")
    else:
        raise basis.Fehler("Das kenne ich nicht. Hilfe: einstellungen --hilfe")
