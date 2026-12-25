"""A mouse for the cage that stays plugged in: each line "X Y" on stdin is a left click there (tools/desktop-probe).

wlrctl plugs its pointer in and out with every call; Qt then misses the click. Raw Wayland, no library needed."""
import os
import socket
import struct
import sys
import time

BREITE, HOEHE = 2256, 1504
VERWALTER = b"zwlr_virtual_pointer_manager_v1"
REGISTRY, MANAGER, MAUS = 2, 3, 4  # object ids, chosen by the client in this order

s = socket.socket(socket.AF_UNIX)
s.connect(os.path.join(os.environ["XDG_RUNTIME_DIR"], os.environ["WAYLAND_DISPLAY"]))
strom = s.makefile("rb")


def sende(objekt, nummer, daten=b""):
    s.sendall(struct.pack("=II", objekt, (8 + len(daten)) << 16 | nummer) + daten)


def text(b):
    b += b"\0"
    return struct.pack("=I", len(b)) + b + b"\0" * (-len(b) % 4)


sende(1, 1, struct.pack("=I", REGISTRY))  # wl_display.get_registry
while True:
    objekt, kopf = struct.unpack("=II", strom.read(8))
    daten = strom.read((kopf >> 16) - 8)
    if objekt == REGISTRY:
        name, laenge = struct.unpack_from("=II", daten)
        if daten[8:8 + laenge - 1] == VERWALTER:
            break
sende(REGISTRY, 0, struct.pack("=I", name) + text(VERWALTER) + struct.pack("=II", 1, MANAGER))  # bind
sende(MANAGER, 0, struct.pack("=II", 0, MAUS))  # create_virtual_pointer without a seat of its own
print("bereit", flush=True)

for zeile in sys.stdin:
    x, y = map(int, zeile.split())
    sende(MAUS, 1, struct.pack("=IIIII", 0, x, y, BREITE, HOEHE))  # motion_absolute
    sende(MAUS, 4)  # frame
    time.sleep(0.1)
    for zustand in 1, 0:
        sende(MAUS, 2, struct.pack("=III", 0, 272, zustand))  # button, BTN_LEFT
        sende(MAUS, 4)
        time.sleep(0.05)
