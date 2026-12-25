"""A mouse and a keyboard for the cage that stay plugged in (tools/desktop-probe). Lines on stdin: "X Y" is a left click there, "X Y rechts" a right one,
"taste MODIFIERS CODE" one key with the evdev code CODE on the layout "at" (wtype brings its own codes, so it never shows a dead key).

wlrctl plugs its pointer in and out with every call; Qt then misses the click. Raw Wayland, no library needed."""
import os
import socket
import struct
import sys
import tempfile
import time

BREITE, HOEHE = 2256, 1504
VERWALTER = b"zwlr_virtual_pointer_manager_v1"
TASTEN = b"zwp_virtual_keyboard_manager_v1"
BELEGUNG = b"""xkb_keymap { xkb_keycodes { include "evdev+aliases(qwertz)" }; xkb_types { include "complete" };
xkb_compat { include "complete" }; xkb_symbols { include "pc+at+inet(evdev)" }; };\0"""
REGISTRY, MANAGER, SITZ, TMANAGER, MAUS, TASTATUR = 2, 3, 4, 5, 6, 7  # object ids, chosen by the client in this order

s = socket.socket(socket.AF_UNIX)
s.connect(os.path.join(os.environ["XDG_RUNTIME_DIR"], os.environ["WAYLAND_DISPLAY"]))
strom = s.makefile("rb")


def sende(objekt, nummer, daten=b""):
    s.sendall(struct.pack("=II", objekt, (8 + len(daten)) << 16 | nummer) + daten)


def text(b):
    b += b"\0"
    return struct.pack("=I", len(b)) + b + b"\0" * (-len(b) % 4)


sende(1, 1, struct.pack("=I", REGISTRY))  # wl_display.get_registry
gefunden = {}
while not {VERWALTER, TASTEN, b"wl_seat"} <= gefunden.keys():
    objekt, kopf = struct.unpack("=II", strom.read(8))
    daten = strom.read((kopf >> 16) - 8)
    if objekt == REGISTRY:
        name, laenge = struct.unpack_from("=II", daten)
        gefunden[daten[8:8 + laenge - 1]] = name
for art, objekt in (VERWALTER, MANAGER), (b"wl_seat", SITZ), (TASTEN, TMANAGER):
    sende(REGISTRY, 0, struct.pack("=I", gefunden[art]) + text(art) + struct.pack("=II", 1, objekt))  # bind
sende(MANAGER, 0, struct.pack("=II", 0, MAUS))  # create_virtual_pointer without a seat of its own
sende(TMANAGER, 0, struct.pack("=II", SITZ, TASTATUR))  # create_virtual_keyboard
with tempfile.TemporaryFile() as f:
    f.write(BELEGUNG)
    f.flush()
    # keymap(xkb_v1, fd, size): the fd travels beside the message
    socket.send_fds(s, [struct.pack("=IIII", TASTATUR, 16 << 16, 1, len(BELEGUNG))], [f.fileno()])
print("bereit", flush=True)


def taste(umschalter, code):
    sende(TASTATUR, 2, struct.pack("=IIII", umschalter, 0, 0, 0))  # modifiers
    for zustand in 1, 0:
        sende(TASTATUR, 1, struct.pack("=III", 0, code, zustand))
        time.sleep(0.05)
    sende(TASTATUR, 2, struct.pack("=IIII", 0, 0, 0, 0))


for zeile in sys.stdin:
    if zeile.startswith("taste "):
        taste(*map(int, zeile.split()[1:]))
        continue
    x, y, *rechts = zeile.split()
    x, y = int(x), int(y)
    sende(MAUS, 1, struct.pack("=IIIII", 0, x, y, BREITE, HOEHE))  # motion_absolute
    sende(MAUS, 4)  # frame
    time.sleep(0.1)
    for zustand in 1, 0:
        sende(MAUS, 2, struct.pack("=III", 0, 273 if rechts else 272, zustand))  # button, BTN_RIGHT or BTN_LEFT
        sende(MAUS, 4)
        time.sleep(0.05)
