"""einstieg.py TOOL [ARGS]: the one entry of einstellungen and hintergrund (tools/default.nix wraps it)."""
import importlib
import sys

import basis

if __name__ == "__main__":
    modul = importlib.import_module(sys.argv.pop(1))
    sys.exit(basis.lauf(modul.haupt, modul.HILFE))
