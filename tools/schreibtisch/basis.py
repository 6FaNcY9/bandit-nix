"""What the desktop tools share: folders, palette, JSON files and the calls to Hyprland.

~/.config/desktop/einstellungen.json   the owner's settings, only what differs from the defaults
~/.config/desktop/standard.json        the defaults, written by Nix
~/.config/desktop/farben.json          the active palette, written by Nix and changed by `farbe`
~/.local/state/desktop/                derived files (hypr.lua, hypridle.conf, kitty.conf, pictures)
"""
import json
import os
import subprocess
import sys
import tempfile
from pathlib import Path

HEIM = Path.home()
KONFIG = Path(os.environ.get("XDG_CONFIG_HOME") or HEIM / ".config") / "desktop"
STAND = Path(os.environ.get("XDG_STATE_HOME") or HEIM / ".local/state") / "desktop"
LAUFZEIT = Path(os.environ.get("XDG_RUNTIME_DIR") or "/tmp")
EIGENE = KONFIG / "einstellungen.json"

# Gruvbox Material, for a terminal without the file (ssh, another device)
NOTFARBEN = {
    "name": "Gruvbox", "hell": False, "akzent": "#e78a4e",
    "base00": "#202020", "base01": "#2a2827", "base02": "#3c3836", "base03": "#a89984", "base04": "#a89984",
    "base05": "#ddc7a1", "base06": "#ebdbb2", "base07": "#fbf1c7", "base08": "#ea6962", "base09": "#e78a4e",
    "base0A": "#d8a657", "base0B": "#a9b665", "base0C": "#89b482", "base0D": "#7daea3", "base0E": "#d3869b",
    "base0F": "#c9804f",
}


class Fehler(Exception):
    """A message for the owner, in German; the program ends with it."""


def lade(pfad, sonst):
    """The JSON object in pfad; missing: sonst. A broken file is an error with a sentence, never silently empty."""
    try:
        wert = json.loads(Path(pfad).read_text())
    except FileNotFoundError:
        return sonst
    except (OSError, ValueError) as e:
        raise Fehler(f"{pfad} ist nicht lesbar: {e}") from e
    if not isinstance(wert, type(sonst)):
        raise Fehler(f"{pfad} hat nicht die richtige Form")
    return wert


def schreibe(pfad, text):
    """Whole or not at all: a full disk or a crash keeps the old file."""
    pfad = Path(pfad)
    try:
        pfad.parent.mkdir(parents=True, exist_ok=True)
        fd, neu = tempfile.mkstemp(dir=pfad.parent, prefix=f".{pfad.name}.")
    except OSError as e:
        raise Fehler(f"{pfad} lässt sich nicht schreiben: {e.strerror}") from e
    try:
        with os.fdopen(fd, "w") as f:
            f.write(text)
        os.chmod(neu, 0o644)
        os.replace(neu, pfad)
    except BaseException:
        os.unlink(neu)
        raise


def farben():
    try:
        return {**NOTFARBEN, **lade(KONFIG / "farben.json", {})}
    except Fehler:
        return NOTFARBEN


def still(*befehl, eingabe=None, frist=10):
    """Runs a command; (ok, stdout). Never raises: a missing or hanging program is just not ok."""
    try:
        r = subprocess.run(befehl, input=eingabe, capture_output=True, text=True, timeout=frist, check=False)
    except (OSError, subprocess.TimeoutExpired):
        return False, ""
    return r.returncode == 0, r.stdout


def hypr_eval(lua):
    """Lua in the running Hyprland. hyprctl answers "ok" or "error: …" and always ends with 0."""
    ok, aus = still("hyprctl", "eval", lua)
    return ok and aus.strip() == "ok"


def hypr_json(was):
    ok, aus = still("hyprctl", was, "-j")
    try:
        return json.loads(aus) if ok else None
    except ValueError:
        return None


def lua_text(s):
    """A Python string as a Lua literal."""
    return '"' + "".join(
        f"\\{ord(c):03d}" if ord(c) < 32 or ord(c) == 127 else "\\" + c if c in '"\\' else c for c in s
    ) + '"'


def starte(befehl):
    """Starts a shell command as a child of Hyprland, so it outlives the menu; without Hyprland on its own."""
    if hypr_eval(f"hl.exec_cmd({lua_text(befehl)})"):
        return
    subprocess.Popen(["sh", "-c", befehl], start_new_session=True,
                     stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)


def lauf(haupt, hilfe):
    """main() of every tool: --hilfe, and an error as one German line instead of a traceback."""
    if sys.argv[1:] in (["--hilfe"], ["hilfe"], ["-h"], ["--help"]):
        print(hilfe.strip())
        return 0
    try:
        return haupt(sys.argv[1:]) or 0
    except Fehler as e:
        print(e, file=sys.stderr)
        return 1
    except KeyboardInterrupt:
        return 130
