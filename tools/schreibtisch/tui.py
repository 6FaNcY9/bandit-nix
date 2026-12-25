"""A small terminal surface: full screen, colours of the active palette, keys and mouse. Standard library only.

A line is a list of (text, style) parts; a style is a dict of vg, hg (palette slot, "akzent" or "#rrggbb"), fett.
"""
import os
import re
import select
import shutil
import signal
import sys
import termios
import tty
import unicodedata

import basis

TASTEN = {
    "\x1b[A": "hoch", "\x1b[B": "runter", "\x1b[C": "rechts", "\x1b[D": "links",
    "\x1bOA": "hoch", "\x1bOB": "runter", "\x1bOC": "rechts", "\x1bOD": "links",
    "\x1b[H": "anfang", "\x1b[F": "ende", "\x1b[1~": "anfang", "\x1b[4~": "ende",
    "\x1b[5~": "seite_hoch", "\x1b[6~": "seite_runter", "\x1b[3~": "entf", "\x1b[Z": "tab_zurueck",
    "\r": "enter", "\n": "enter", "\t": "tab", "\x7f": "rueck", "\x08": "rueck", "\x1b": "esc",
    "\x03": "esc", "\x15": "leeren", "\x10": "hoch", "\x0e": "runter",
}
FOLGE = re.compile(r"\x1b(?:\[<\d+;\d+;\d+[Mm]|\[[0-9;?]*[ -/]*[@-~]|O.|(?=\x1b)|$)|[^\x1b]", re.S)


def breite(text):
    return sum(0 if unicodedata.combining(c) else 2 if unicodedata.east_asian_width(c) in "WF" else 1 for c in text)


def kurz(text, platz):
    """Cut to platz columns, with … when something is missing. Control characters of foreign titles are dropped."""
    text = "".join(c for c in text if c.isprintable())
    if breite(text) <= platz:
        return text
    aus = ""
    for c in text:
        if breite(aus + c) > platz - 1:
            break
        aus += c
    return aus + "…" if platz > 0 else ""


def voll(text, platz):
    text = kurz(text, platz)
    return text + " " * (platz - breite(text))


def tasten_lesen(roh):
    """What the terminal sent -> list of names; a printable character is itself, a click is ("klick", x, y)."""
    aus = []
    for f in FOLGE.findall(roh):
        maus = re.fullmatch(r"\x1b\[<(\d+);(\d+);(\d+)([Mm])", f)
        if maus:
            knopf, x, y, art = int(maus[1]), int(maus[2]) - 1, int(maus[3]) - 1, maus[4]
            if knopf == 0 and art == "M":
                aus.append(("klick", x, y))
            elif knopf in (64, 65):
                aus.append("hoch" if knopf == 64 else "runter")
        elif f in TASTEN:
            aus.append(TASTEN[f])
        elif len(f) == 1 and f.isprintable():
            aus.append(f)
    return aus


class Schirm:
    """with Schirm() as s: s.zeige(lines); s.taste(). Restores the terminal also after an error."""

    def __init__(self):
        self.fd = sys.stdin.fileno()
        self.wartend = []
        self.farben = basis.farben()

    def __enter__(self):
        if not os.isatty(self.fd):
            raise basis.Fehler("Die Oberfläche braucht ein Terminal.")
        self.alt = termios.tcgetattr(self.fd)
        tty.setraw(self.fd)
        self.leser, schreiber = os.pipe()
        os.set_blocking(schreiber, False)
        signal.set_wakeup_fd(schreiber)
        signal.signal(signal.SIGWINCH, lambda *_: None)
        # own screen, no cursor, clicks and wheel, no line wrap
        self.raus("\x1b[?1049h\x1b[?25l\x1b[?1000h\x1b[?1006h\x1b[?7l")
        return self

    def __exit__(self, *_):
        signal.set_wakeup_fd(-1)
        self.raus("\x1b[?7h\x1b[?1006l\x1b[?1000l\x1b[?25h\x1b[0m\x1b[?1049l")
        termios.tcsetattr(self.fd, termios.TCSADRAIN, self.alt)

    @staticmethod
    def raus(text):
        sys.stdout.write(text)
        sys.stdout.flush()

    @staticmethod
    def groesse():
        g = shutil.get_terminal_size()
        return g.columns, g.lines

    def farbe(self, name):
        h = self.farben.get(name, name).lstrip("#")
        return ";".join(str(int(h[i:i + 2], 16)) for i in (0, 2, 4))

    def stil(self, vg="base05", hg="base00", fett=False):
        return f"\x1b[0;{'1;' if fett else ''}38;2;{self.farbe(vg)};48;2;{self.farbe(hg)}m"

    def zeige(self, zeilen):
        b, h = self.groesse()
        aus = ["\x1b[?2026h\x1b[H"]  # one frame, no flicker
        for i in range(h):
            platz = b
            aus.append(f"\x1b[{i + 1};1H")
            for text, stil in zeilen[i] if i < len(zeilen) else []:
                text = kurz(text, platz)
                platz -= breite(text)
                aus.append(self.stil(**stil) + text)
            aus.append(self.stil() + " " * platz)
        aus.append("\x1b[?2026l")
        self.raus("".join(aus))

    def taste(self, frist=None):
        """The next key; None after frist seconds or when the window changed its size."""
        if self.wartend:
            return self.wartend.pop(0)
        da, _, _ = select.select([self.fd, self.leser], [], [], frist)
        if self.leser in da:
            os.read(self.leser, 1024)
            return None
        if not da:
            return None
        roh = os.read(self.fd, 4096)
        if not roh:
            return "esc"  # the terminal is gone
        # a lone Esc and the start of a sequence look the same: wait a moment for the rest, and for a cut UTF-8 character
        while roh.endswith(b"\x1b") or roh[-1] >= 0xC0 or not self._ganz(roh):
            if not select.select([self.fd], [], [], 0.03)[0]:
                break
            roh += os.read(self.fd, 4096)
        self.wartend = tasten_lesen(roh.decode(errors="ignore"))
        return self.wartend.pop(0) if self.wartend else None

    @staticmethod
    def _ganz(roh):
        try:
            text = roh.decode()
        except UnicodeDecodeError:
            return False
        return not re.search(r"\x1b(\[[0-9;<]*)?$", text)


# ── parts every surface uses ──
RAHMEN = {"vg": "akzent"}
LEISE = {"vg": "base04"}


def kopf(titel, b):
    return [("┌ ", RAHMEN), (titel, {"vg": "akzent", "fett": True}), (" " + "─" * (b - breite(titel) - 4) + "┐", RAHMEN)]


def strich(b, links="├", rechts="┤"):
    return [(links + "─" * (b - 2) + rechts, RAHMEN)]


def zeile(teile, b, hg="base00"):
    """A line inside the frame, filled to the right border."""
    aus, platz = [("│", RAHMEN)], b - 2
    for text, stil in teile:
        text = kurz(text, platz)
        platz -= breite(text)
        aus.append((text, {"hg": hg, **stil}))
    return aus + [(" " * platz, {"hg": hg}), ("│", RAHMEN)]


def tastenzeile(paare, b):
    """[("Enter", "los"), …] -> the key bold, what it does quiet; what does not fit is left out."""
    teile, platz = [(" ", {})], b - 3
    for i, (taste, was) in enumerate(paare):
        davor = " · " if i else ""
        if breite(davor + taste + " " + was) > platz:
            break
        platz -= breite(davor + taste + " " + was)
        teile += [(davor, LEISE), (taste, {"fett": True}), (" " + was, LEISE)]
    return zeile(teile, b)


def ausschnitt(anzahl, wahl, platz, oben):
    """The first visible row so that wahl stays in view."""
    if wahl < oben:
        oben = wahl
    if wahl >= oben + platz:
        oben = wahl - platz + 1
    return max(0, min(oben, anzahl - platz))
